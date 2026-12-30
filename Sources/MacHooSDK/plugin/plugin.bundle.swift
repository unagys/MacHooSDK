import CryptoKit
import Foundation

/// Serializable manifest stored at `<Bundle>.machooext/extension.json` for out-of-process
/// extension packaging, validation, and zero-restart installation/hot-updates.
public struct ExtensionBundleManifest: Sendable, Hashable, Codable {

    /// Schema version of the `.machooext` bundle format.
    public static let currentFormatVersion = 1

    public let formatVersion: Int
    public let plugin: PluginManifest
    public let executable: String
    public let arguments: [String]
    public let executableSHA256: String
    public let backupSchema: PluginBackupSchema
    public let idleTimeoutSeconds: Int
    public let maxMemoryMB: Int
    public let licenseFile: String?
    public let readmeFile: String?

    public init(
        formatVersion: Int = ExtensionBundleManifest.currentFormatVersion,
        plugin: PluginManifest,
        executable: String,
        arguments: [String] = [],
        executableSHA256: String,
        backupSchema: PluginBackupSchema = .empty,
        idleTimeoutSeconds: Int = 300,
        maxMemoryMB: Int = 64,
        licenseFile: String? = "LICENSE.txt",
        readmeFile: String? = "README.md"
    ) {

        self.formatVersion      = formatVersion
        self.plugin             = plugin
        self.executable         = executable
        self.arguments          = arguments
        self.executableSHA256   = executableSHA256.lowercased()
        self.backupSchema       = backupSchema
        self.idleTimeoutSeconds = max(0, min(86_400, idleTimeoutSeconds))
        self.maxMemoryMB        = max(8, min(512, maxMemoryMB))
        self.licenseFile        = licenseFile
        self.readmeFile         = readmeFile

    }

    private enum CodingKeys: String, CodingKey {

        case formatVersion, plugin, executable, arguments, executableSHA256
        case backupSchema, idleTimeoutSeconds, maxMemoryMB, licenseFile, readmeFile

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.formatVersion      = try c.decode(Int.self, forKey: .formatVersion)
        self.plugin             = try c.decode(PluginManifest.self, forKey: .plugin)
        self.executable         = try c.decode(String.self, forKey: .executable)
        self.arguments          = try c.decodeIfPresent([String].self, forKey: .arguments) ?? []
        self.executableSHA256   = try c.decode(String.self, forKey: .executableSHA256).lowercased()
        self.backupSchema       = try c.decodeIfPresent(PluginBackupSchema.self, forKey: .backupSchema) ?? .empty
        self.idleTimeoutSeconds = max(0, min(86_400, try c.decodeIfPresent(Int.self, forKey: .idleTimeoutSeconds) ?? 300))
        self.maxMemoryMB        = max(8, min(512, try c.decodeIfPresent(Int.self, forKey: .maxMemoryMB) ?? 64))
        self.licenseFile        = try c.decodeIfPresent(String.self, forKey: .licenseFile)
        self.readmeFile         = try c.decodeIfPresent(String.self, forKey: .readmeFile)

    }

    public func validate() throws(MacHooError) {

        guard formatVersion == Self.currentFormatVersion else {

            throw .invalidManifest(
                reason: "Unsupported extension bundle formatVersion \(formatVersion); expected \(Self.currentFormatVersion)."
            )

        }

        try plugin.validate()

        guard !executable.isEmpty,
              !executable.contains("/"),
              !executable.contains(".."),
              executable != "."
        else {

            throw .invalidManifest(reason: "Executable name '\(executable)' must be a plain filename.")

        }

        if arguments.contains(where: { $0.contains("\0") || $0.contains("\n") }) {

            throw .invalidManifest(reason: "Executable arguments must not contain NUL or newline characters.")

        }

        guard executableSHA256.count == 64,
              executableSHA256.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102)
              })
        else {

            throw .invalidManifest(reason: "executableSHA256 must be a 64-character lowercase SHA-256 hex digest.")

        }

    }

}

/// Validates and packs `.machooext` extension bundles safely (rejects symlinks, traversal, and hash mismatches).
public enum ExtensionBundleTool {

    public static let manifestFileName = "extension.json"

    /// Computes lowercase SHA-256 hex digest for the regular file at `url`.
    public static func sha256Hex(of fileURL: URL) throws -> String {

        try ensureRegularNonSymlink(fileURL)
        let data   = try Data(contentsOf: fileURL)
        let digest = SHA256.hash(data: data)

        return digest.map { String(format: "%02x", $0) }.joined()

    }

    /// Creates a self-contained `.machooext` directory containing `extension.json`, the executable,
    /// and optional `LICENSE.txt` and `README.md`.
    public static func pack(
        plugin: PluginManifest,
        executableURL: URL,
        arguments: [String] = [],
        destinationBundleURL: URL,
        backupSchema: PluginBackupSchema = .empty,
        licenseURL: URL? = nil,
        readmeURL: URL? = nil,
        idleTimeoutSeconds: Int = 300,
        maxMemoryMB: Int = 64
    ) throws -> ExtensionBundleManifest {

        try plugin.validate()
        try ensureRegularNonSymlink(executableURL)

        let digest     = try sha256Hex(of: executableURL)
        let execName   = executableURL.lastPathComponent
        let fm         = FileManager.default
        let binDir     = destinationBundleURL.appending(path: "bin", directoryHint: .isDirectory)

        if fm.fileExists(atPath: destinationBundleURL.path) {

            try fm.removeItem(at: destinationBundleURL)

        }

        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        let destExec = binDir.appending(path: execName)
        try fm.copyItem(at: executableURL, to: destExec)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destExec.path)

        var licenseName: String?
        if let licenseURL, fm.fileExists(atPath: licenseURL.path) {

            try ensureRegularNonSymlink(licenseURL)
            let name = licenseURL.lastPathComponent
            try fm.copyItem(at: licenseURL, to: destinationBundleURL.appending(path: name))
            licenseName = name

        }

        var readmeName: String?
        if let readmeURL, fm.fileExists(atPath: readmeURL.path) {

            try ensureRegularNonSymlink(readmeURL)
            let name = readmeURL.lastPathComponent
            try fm.copyItem(at: readmeURL, to: destinationBundleURL.appending(path: name))
            readmeName = name

        }

        let manifest = ExtensionBundleManifest(
            plugin: plugin,
            executable: execName,
            arguments: arguments,
            executableSHA256: digest,
            backupSchema: backupSchema,
            idleTimeoutSeconds: idleTimeoutSeconds,
            maxMemoryMB: maxMemoryMB,
            licenseFile: licenseName,
            readmeFile: readmeName
        )
        try manifest.validate()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: destinationBundleURL.appending(path: manifestFileName), options: .atomic)

        return manifest

    }

    /// Validates an existing `.machooext` bundle on disk (manifest schema, non-symlink structure,
    /// executable presence, and SHA-256 integrity).
    public static func validateBundle(at bundleURL: URL) throws -> ExtensionBundleManifest {

        let fm = FileManager.default
        var isDir: ObjCBool = false

        guard fm.fileExists(atPath: bundleURL.path, isDirectory: &isDir), isDir.boolValue else {

            throw MacHooError.invalidManifest(reason: "Bundle directory does not exist at \(bundleURL.path).")

        }

        try ensureDirectoryNonSymlink(bundleURL)

        let manifestURL = bundleURL.appending(path: manifestFileName)
        try ensureRegularNonSymlink(manifestURL)

        let data = try Data(contentsOf: manifestURL)
        let manifest: ExtensionBundleManifest

        do {

            manifest = try JSONDecoder().decode(ExtensionBundleManifest.self, from: data)

        } catch {

            throw MacHooError.invalidManifest(reason: "Failed to decode \(manifestFileName): \(error.localizedDescription)")

        }

        try manifest.validate()

        let binDir   = bundleURL.appending(path: "bin", directoryHint: .isDirectory)
        let execURL  = binDir.appending(path: manifest.executable)
        try ensureDirectoryNonSymlink(binDir)
        try ensureRegularNonSymlink(execURL)

        guard fm.isExecutableFile(atPath: execURL.path) else {

            throw MacHooError.invalidManifest(reason: "Bundle binary '\(manifest.executable)' is not executable.")

        }

        let actualDigest = try sha256Hex(of: execURL)
        guard actualDigest == manifest.executableSHA256 else {

            throw MacHooError.invalidManifest(
                reason: "Executable SHA-256 mismatch: expected \(manifest.executableSHA256), got \(actualDigest)."
            )

        }

        return manifest

    }

    private static func ensureRegularNonSymlink(_ url: URL) throws {

        var info = stat()
        guard lstat(url.path, &info) == 0 else {

            throw MacHooError.invalidManifest(reason: "Missing file at \(url.path).")

        }

        guard (info.st_mode & S_IFMT) == S_IFREG else {

            throw MacHooError.invalidManifest(reason: "Refusing non-regular or symlinked file at \(url.path).")

        }

    }

    private static func ensureDirectoryNonSymlink(_ url: URL) throws {

        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {

            throw MacHooError.invalidManifest(reason: "Refusing non-directory or symlinked directory at \(url.path).")

        }

    }

}
