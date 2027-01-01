import CryptoKit
import Darwin
import Foundation

// MARK: - Extension Bundle Manifest

/// Describes the serializable manifest stored at `<Bundle>.machooext/extension.json`.
///
/// Hosts use this manifest for out-of-process extension packaging, integrity verification,
/// and zero-restart installation or hot updates.
public struct ExtensionBundleManifest: Sendable, Hashable, Codable {

    // MARK: - Format Version

    /// Identifies the current schema version of the `.machooext` bundle format.
    public static let currentFormatVersion = 1

    // MARK: - Properties

    /// Specifies the `.machooext` schema version declared by this bundle.
    public let formatVersion: Int

    /// Contains the static plugin metadata manifest embedded in the bundle.
    public let plugin: PluginManifest

    /// Names the plain executable filename located inside the bundle's `bin/` directory.
    public let executable: String

    /// Lists static command-line arguments passed to the extension executable on launch.
    public let arguments: [String]

    /// Holds the 64-character lowercase SHA-256 hex digest of the bundle executable.
    public let executableSHA256: String

    /// Declares portable preference keys owned by the extension for host backup and restore.
    public let backupSchema: PluginBackupSchema

    /// Requests installation-scoped storage. A missing field preserves the legacy host policy.
    public let persistentData: Bool?

    /// Specifies the idle shutdown timeout in seconds, clamped to `0...86_400`.
    public let idleTimeoutSeconds: Int

    /// Specifies the maximum memory budget in megabytes, clamped to `8...512`.
    public let maxMemoryMB: Int

    /// Names the optional license file bundled at the root of the `.machooext` directory.
    public let licenseFile: String?

    /// Names the optional README file bundled at the root of the `.machooext` directory.
    public let readmeFile: String?

    // MARK: - Initialization

    /// Creates an extension bundle manifest with normalized digest casing and clamped resource limits.
    ///
    /// - Parameters:
    ///   - formatVersion: Bundle format schema version.
    ///   - plugin: Static plugin metadata manifest.
    ///   - executable: Plain filename of the binary stored under `bin/`.
    ///   - arguments: Static launch arguments passed to the executable.
    ///   - executableSHA256: SHA-256 hex digest of the executable; normalized to lowercase.
    ///   - backupSchema: Portable preference keys owned by the extension.
    ///   - idleTimeoutSeconds: Idle shutdown timeout in seconds, clamped to `0...86_400`.
    ///   - maxMemoryMB: Memory ceiling in megabytes, clamped to `8...512`.
    ///   - licenseFile: Optional license filename bundled at the root.
    ///   - readmeFile: Optional README filename bundled at the root.
    ///   - persistentData: Opt in to storage that survives process and host restarts.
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
        readmeFile: String? = "README.md",
        persistentData: Bool? = nil
    ) {

        self.formatVersion      = formatVersion
        self.plugin             = plugin
        self.executable         = executable
        self.arguments          = arguments
        self.executableSHA256   = executableSHA256.lowercased()
        self.backupSchema       = backupSchema
        self.persistentData     = persistentData
        // Clamp resource limits here AND in init(from:) so no extension can request a 64 GB
        // heap cap or a negative timeout that wedges the supervisor watchdog.
        self.idleTimeoutSeconds = max(0, min(86_400, idleTimeoutSeconds))
        self.maxMemoryMB        = max(8, min(512, maxMemoryMB))
        self.licenseFile        = licenseFile
        self.readmeFile         = readmeFile

    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {

        case formatVersion, plugin, executable, arguments, executableSHA256
        case backupSchema, idleTimeoutSeconds, maxMemoryMB, licenseFile, readmeFile, persistentData

    }

    /// Decodes a bundle manifest while applying default values, lowercase digest normalization, and resource clamping.
    ///
    /// - Parameter decoder: Decoder supplying the serialized JSON manifest.
    /// - Throws: `DecodingError` if required fields are missing or malformed.
    public init(from decoder: any Decoder) throws {

        // WARNING: Swift's synthesized Decodable skips the designated init, which would let a
        // hand-edited extension.json smuggle uppercase hashes or out-of-range limits past clamping.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.formatVersion      = try c.decode(Int.self, forKey: .formatVersion)
        self.plugin             = try c.decode(PluginManifest.self, forKey: .plugin)
        self.executable         = try c.decode(String.self, forKey: .executable)
        self.arguments          = try c.decodeIfPresent([String].self, forKey: .arguments) ?? []
        self.executableSHA256   = try c.decode(String.self, forKey: .executableSHA256).lowercased()
        self.backupSchema       = try c.decodeIfPresent(PluginBackupSchema.self, forKey: .backupSchema) ?? .empty
        self.persistentData     = try c.decodeIfPresent(Bool.self, forKey: .persistentData)
        self.idleTimeoutSeconds = max(0, min(86_400, try c.decodeIfPresent(Int.self, forKey: .idleTimeoutSeconds) ?? 300))
        self.maxMemoryMB        = max(8, min(512, try c.decodeIfPresent(Int.self, forKey: .maxMemoryMB) ?? 64))
        self.licenseFile        = try c.decodeIfPresent(String.self, forKey: .licenseFile)
        self.readmeFile         = try c.decodeIfPresent(String.self, forKey: .readmeFile)

    }

    // MARK: - Validation

    /// Validates the bundle format version, nested plugin manifest, executable filename, arguments, and digest syntax.
    ///
    /// - Throws: `MacHooError.invalidManifest` when any bundle invariant fails.
    public func validate() throws(MacHooError) {

        guard formatVersion == Self.currentFormatVersion else {

            throw .invalidManifest(
                reason: "Unsupported extension bundle formatVersion \(formatVersion); expected \(Self.currentFormatVersion)."
            )

        }

        try plugin.validate()

        // SAFETY: Forcing a plain single-component filename closes ../ path traversal out of bin/
        // before URL.appending(path:) ever constructs a filesystem path.
        guard !executable.isEmpty,
              !executable.contains("\0"),
              !executable.contains("/"),
              !executable.contains(".."),
              executable != "."
        else {

            throw .invalidManifest(reason: "Executable name '\(executable)' must be a plain filename.")

        }

        for name in [licenseFile, readmeFile].compactMap({ $0 }) {

            guard !name.isEmpty, !name.contains("/"), !name.contains("\0"), !name.contains(".."), name != ".",
                name != "bin", name != ExtensionBundleTool.manifestFileName
            else { throw .invalidManifest(reason: "Document names must be plain filenames.") }

        }

        // NUL bytes silently truncate C argv strings inside posix_spawn; raw newlines wreck line-oriented logs.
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

// MARK: - Extension Bundle Tool

/// Validates and packages `.machooext` extension bundles while rejecting symlinks, traversal, and hash mismatches.
public enum ExtensionBundleTool {

    // MARK: - Constants

    /// Defines the manifest filename expected at the root of every `.machooext` bundle.
    public static let manifestFileName = "extension.json"

    // MARK: - Hashing

    /// Computes the lowercase SHA-256 hex digest for a regular, non-symlinked file.
    ///
    /// - Parameter fileURL: File URL of the regular file to hash.
    /// - Returns: A 64-character lowercase hexadecimal SHA-256 digest.
    /// - Throws: `MacHooError.invalidManifest` if the file is missing or symlinked, or an I/O error if reading fails.
    public static func sha256Hex(of fileURL: URL) throws -> String {

        // SAFETY: Verify lstat before reading so a symlink aimed at /dev/zero or a host secret
        // cannot hang the hash pass or forge a digest for another file.
        try ensureRegularNonSymlink(fileURL)
        let data   = try Data(contentsOf: fileURL)
        let digest = SHA256.hash(data: data)

        return digest.map { String(format: "%02x", $0) }.joined()

    }

    // MARK: - Packaging

    /// Creates a self-contained `.machooext` bundle containing `extension.json`, the executable, and optional docs.
    ///
    /// Stages and validates the entire bundle before publishing it on the same filesystem.
    /// A previous build can be replaced only when it belongs to this plugin and has no extra files.
    ///
    /// - Parameters:
    ///   - plugin: Static plugin metadata manifest.
    ///   - executableURL: File URL of the compiled extension binary.
    ///   - arguments: Static command-line arguments embedded in the manifest.
    ///   - destinationBundleURL: Target `.machooext` bundle directory URL.
    ///   - backupSchema: Portable preference keys owned by the extension.
    ///   - licenseURL: Optional license file copied into the bundle root.
    ///   - readmeURL: Optional README file copied into the bundle root.
    ///   - idleTimeoutSeconds: Idle shutdown timeout in seconds.
    ///   - maxMemoryMB: Memory ceiling in megabytes.
    ///   - persistentData: Request a private installation directory from compatible supervisors.
    /// - Returns: The validated `ExtensionBundleManifest` written to the bundle.
    /// - Throws: `MacHooError.invalidManifest` on validation failures, or filesystem errors if packing fails.
    public static func pack(
        plugin: PluginManifest,
        executableURL: URL,
        arguments: [String] = [],
        destinationBundleURL: URL,
        backupSchema: PluginBackupSchema = .empty,
        licenseURL: URL? = nil,
        readmeURL: URL? = nil,
        idleTimeoutSeconds: Int = 300,
        maxMemoryMB: Int = 64,
        persistentData: Bool? = nil
    ) throws -> ExtensionBundleManifest {

        try plugin.validate()
        try ensureRegularNonSymlink(executableURL)

        let digest     = try sha256Hex(of: executableURL)
        let execName   = executableURL.lastPathComponent
        let fm         = FileManager.default
        let parent     = destinationBundleURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appending(path: ".machoo-pack-\(UUID().uuidString)", directoryHint: .isDirectory)
        guard mkdir(staging.path, 0o700) == 0 else {

            throw MacHooError.invalidManifest(reason: "Cannot create a private staging directory at \(parent.path).")

        }
        defer { try? fm.removeItem(at: staging) }
        let candidate = staging.appending(path: "candidate.machooext", directoryHint: .isDirectory)
        let binDir = candidate.appending(path: "bin", directoryHint: .isDirectory)

        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        let destExec = binDir.appending(path: execName)
        try fm.copyItem(at: executableURL, to: destExec)
        // Explicitly restore 0o755 — build pipelines and archive extractors love stripping the execute bit.
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destExec.path)

        var licenseName: String?
        if let licenseURL {

            try ensureRegularNonSymlink(licenseURL)
            let name = licenseURL.lastPathComponent
            try fm.copyItem(at: licenseURL, to: candidate.appending(path: name))
            licenseName = name

        }

        var readmeName: String?
        if let readmeURL {

            try ensureRegularNonSymlink(readmeURL)
            let name = readmeURL.lastPathComponent
            try fm.copyItem(at: readmeURL, to: candidate.appending(path: name))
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
            readmeFile: readmeName,
            persistentData: persistentData
        )
        try manifest.validate()

        let encoder = JSONEncoder()
        // Sorted keys keep manifest diffs deterministic across rebuilds; atomic write avoids truncated JSON on crash.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: candidate.appending(path: manifestFileName), options: .atomic)
        guard try validateBundle(at: candidate) == manifest else {

            throw MacHooError.invalidManifest(reason: "Staged bundle differs from its manifest.")

        }
        try publishBundle(candidate, at: destinationBundleURL, pluginID: plugin.id)
        return manifest

    }

    /// Atomically replace only a prior build of this project with no extra files.
    private static func publishBundle(_ candidate: URL, at destination: URL, pluginID: String) throws {

        let files = FileManager.default
        var info = stat()
        let exists = lstat(destination.path, &info) == 0
        if exists {

            let prior = try ExtensionBundleTool.validateBundle(at: destination)
            let expected = [ExtensionBundleTool.manifestFileName, "bin", prior.licenseFile, prior.readmeFile]
            let filesAtRoot = try files.contentsOfDirectory(atPath: destination.path)
            let binaries = try files.contentsOfDirectory(atPath: destination.appending(path: "bin").path)
            guard prior.plugin.id == pluginID, Set(filesAtRoot) == Set(expected.compactMap { $0 }),
                binaries == [prior.executable]
            else {

                throw MacHooError.invalidManifest(reason: "Output contains unrelated files. Choose a different destination.")

            }

        }
        // Staging shares the destination filesystem. A failed swap leaves the previous bundle untouched.
        let flags = UInt32(exists ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(candidate.path, destination.path, flags) == 0 else {

            throw MacHooError.invalidManifest(reason: "Cannot publish bundle: \(String(cString: strerror(errno))).")

        }

    }

    // MARK: - Validation

    /// Validates an existing `.machooext` bundle on disk for schema, non-symlink structure, and SHA-256 integrity.
    ///
    /// - Parameter bundleURL: File URL of the `.machooext` directory to verify.
    /// - Returns: The decoded and verified `ExtensionBundleManifest`.
    /// - Throws: `MacHooError.invalidManifest` if the structure, manifest, permissions, or SHA-256 digest are invalid.
    public static func validateBundle(at bundleURL: URL) throws -> ExtensionBundleManifest {

        let fm = FileManager.default
        var isDir: ObjCBool = false

        guard fm.fileExists(atPath: bundleURL.path, isDirectory: &isDir), isDir.boolValue else {

            throw MacHooError.invalidManifest(reason: "Bundle directory does not exist at \(bundleURL.path).")

        }

        // HERE BE DRAGONS: Every path segment inside the bundle gets lstat-checked against symlink escapes.
        // Note that validating a world-writable staging folder still carries a classic TOCTOU window until
        // the host moves the verified bundle into a user-owned install root before exec.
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

        for name in [manifest.licenseFile, manifest.readmeFile].compactMap({ $0 }) {

            try ensureRegularNonSymlink(bundleURL.appending(path: name))

        }
        let actualDigest = try sha256Hex(of: execURL)
        guard actualDigest == manifest.executableSHA256 else {

            throw MacHooError.invalidManifest(
                reason: "Executable SHA-256 mismatch: expected \(manifest.executableSHA256), got \(actualDigest)."
            )

        }

        return manifest

    }

    // MARK: - Private Helpers

    private static func ensureRegularNonSymlink(_ url: URL) throws {

        // SAFETY: Must use lstat, never stat or FileManager.fileExists — stat resolves symlinks
        // transparently and would cheerfully sign off on a symlink pointing at /bin/sh.
        var info = stat()
        guard lstat(url.path, &info) == 0 else {

            throw MacHooError.invalidManifest(reason: "Missing file at \(url.path).")

        }

        guard (info.st_mode & S_IFMT) == S_IFREG else {

            throw MacHooError.invalidManifest(reason: "Refusing non-regular or symlinked file at \(url.path).")

        }

    }

    private static func ensureDirectoryNonSymlink(_ url: URL) throws {

        // SAFETY: Same lstat rule for directories — a symlinked bin/ folder defeats filename-only checks.
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {

            throw MacHooError.invalidManifest(reason: "Refusing non-directory or symlinked directory at \(url.path).")

        }

    }

}
