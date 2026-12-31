import Darwin
import Foundation
import MacHooSDK

// MARK: - Project Identity

/// Derives validated reverse-DNS, filesystem, and Swift identifier metadata from a user-supplied extension slug.
struct MacHooProjectIdentity: Sendable, Hashable {

    // MARK: - Properties

    /// Normalized lowercase kebab-case slug (e.g. `"focus-clock"`).
    let canonicalSlug: String

    /// Safe PascalCase Swift type prefix starting with an ASCII letter (e.g. `"FocusClock"` or `"Ext2faHelper"`).
    let swiftPrefix: String

    /// Human-readable extension display name (e.g. `"Focus Clock"`).
    let displayName: String

    /// Validated reverse-DNS plugin identifier (e.g. `"dev.machoo.ext.focus-clock"`).
    let pluginID: String

    /// SwiftPM package name (e.g. `"FocusClockExtension"`).
    var packageName: String { "\(swiftPrefix)Extension" }

    /// Library target containing the `MacHooPlugin` implementation (e.g. `"FocusClockPlugin"`).
    var libraryTarget: String { "\(swiftPrefix)Plugin" }

    /// Executable product and runner target name (e.g. `"FocusClockRunner"`).
    var executableProduct: String { "\(swiftPrefix)Runner" }

    /// Swift Testing test target name (e.g. `"FocusClockPluginTests"`).
    var testTarget: String { "\(swiftPrefix)PluginTests" }

    /// Primary `MacHooPlugin` class name (e.g. `"FocusClockPlugin"`).
    var pluginTypeName: String { "\(swiftPrefix)Plugin" }

    /// Packaged `.machooext` bundle directory name (e.g. `"FocusClock.machooext"`).
    var bundleName: String { "\(swiftPrefix).machooext" }

    // MARK: - Lifecycle

    /// Builds a validated `MacHooProjectIdentity` from raw CLI inputs.
    ///
    /// - Parameters:
    ///   - rawSlug: User-supplied extension slug containing ASCII letters, digits, hyphens, underscores, or spaces.
    ///   - displayName: Optional display name override.
    ///   - pluginID: Optional reverse-DNS identifier override.
    ///
    /// - Throws: `MacHooError.invalidManifest` when any identifier violates safety, length, or reverse-DNS rules.
    init(rawSlug: String, displayName: String? = nil, pluginID: String? = nil) throws {

        let trimmedSlug = rawSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSlug.isEmpty, trimmedSlug.count <= 64 else {

            throw MacHooError.invalidManifest(reason: "Project slug must be between 1 and 64 characters.")

        }

        // SAFETY: Restrict raw slug scalars to plain ASCII alphanumeric + separators so path traversal
        // ("../escape"), slashes, NUL bytes, shell metacharacters, and Unicode confusables fail closed.
        guard trimmedSlug.unicodeScalars.allSatisfy(Self.isAllowedSlugScalar) else {

            throw MacHooError.invalidManifest(
                reason: "Project slug '\(rawSlug)' may contain only ASCII letters, digits, hyphens, underscores, and spaces."
            )

        }

        let tokens = Self.splitSlugTokens(trimmedSlug)

        guard !tokens.isEmpty else {

            throw MacHooError.invalidManifest(reason: "Project slug '\(rawSlug)' must contain at least one letter or digit.")

        }

        let canonicalSlug = tokens.joined(separator: "-")
        guard canonicalSlug.count <= 64 else {

            throw MacHooError.invalidManifest(reason: "Normalized project slug '\(canonicalSlug)' exceeded 64 characters.")

        }

        let rawPascal = tokens.map(Self.capitalizeASCII).joined()
        let prefixed  = Self.makeSafeSwiftPrefix(rawPascal)
        guard Self.isValidSwiftIdentifier(prefixed) else {

            throw MacHooError.invalidManifest(reason: "Could not derive a valid Swift identifier from '\(rawSlug)'.")

        }

        let resolvedDisplayName: String
        if let displayName {

            let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, cleanName.count <= 64,
                  !cleanName.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
            else {

                throw MacHooError.invalidManifest(
                    reason: "Display name must be 1...64 printable characters without control characters."
                )

            }
            resolvedDisplayName = cleanName

        } else {

            resolvedDisplayName = tokens.map(Self.capitalizeASCII).joined(separator: " ")

        }

        let resolvedPluginID = pluginID?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "dev.machoo.ext.\(canonicalSlug)"
        try PluginManifest.validatePluginID(resolvedPluginID)

        self.canonicalSlug = canonicalSlug
        self.swiftPrefix   = prefixed
        self.displayName   = resolvedDisplayName
        self.pluginID      = resolvedPluginID

    }

    // MARK: - Helpers

    /// Escapes a string for safe embedding inside a double-quoted Swift string literal.
    static func swiftStringLiteral(_ value: String) -> String {

        var result = "\""
        for scalar in value.unicodeScalars {

            switch scalar {
            case "\\": result.append("\\\\")
            case "\"": result.append("\\\"")
            case "\t": result.append("\\t")
            case "\r": result.append("\\r")
            case "\n": result.append("\\n")
            default:   result.unicodeScalars.append(scalar)
            }

        }
        result.append("\"")
        return result

    }

    /// Validates whether `candidate` is a plain ASCII Swift identifier that is not a reserved keyword.
    static func isValidSwiftIdentifier(_ candidate: String) -> Bool {

        guard let first = candidate.unicodeScalars.first else { return false }
        let firstOK = (first.value >= 65 && first.value <= 90) || (first.value >= 97 && first.value <= 122)
        guard firstOK else { return false }
        let restOK = candidate.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || (scalar.value >= 48 && scalar.value <= 57)
        }
        return restOK && !Self.reservedIdentifiers.contains(candidate)

    }

    private static func isAllowedSlugScalar(_ scalar: Unicode.Scalar) -> Bool {

        let v = scalar.value
        return (v >= 65 && v <= 90)
            || (v >= 97 && v <= 122)
            || (v >= 48 && v <= 57)
            || v == 45 // '-'
            || v == 95 // '_'
            || v == 32 // ' '

    }

    private static func splitSlugTokens(_ raw: String) -> [String] {

        var tokens: [String] = []
        let chunks = raw.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
        for chunk in chunks {

            let chars = Array(chunk)
            var current = ""
            for i in chars.indices {

                let ch = chars[i]
                if i > 0, ch.isUppercase {

                    let prev = chars[i - 1]
                    let nextIsLower = (i + 1 < chars.count) && chars[i + 1].isLowercase
                    if prev.isLowercase || prev.isNumber || (prev.isUppercase && nextIsLower) {

                        if !current.isEmpty {

                            tokens.append(current.lowercased())
                            current = ""

                        }

                    }

                }
                current.append(ch)

            }
            if !current.isEmpty { tokens.append(current.lowercased()) }

        }
        return tokens

    }

    private static func capitalizeASCII(_ token: String) -> String {

        guard let first = token.first else { return "" }
        return first.uppercased() + token.dropFirst()

    }

    private static func makeSafeSwiftPrefix(_ rawPascal: String) -> String {

        guard let first = rawPascal.unicodeScalars.first else { return "ExtExtension" }
        var candidate = rawPascal
        if first.value >= 48 && first.value <= 57 {

            candidate = "Ext\(candidate)"

        }
        if Self.reservedIdentifiers.contains(candidate) {

            candidate = "Ext\(candidate)"

        }
        return candidate

    }

    private static let reservedIdentifiers: Set<String> = [
        "Any", "Actor", "Array", "Bool", "Class", "Data", "Date", "Default", "Dictionary",
        "Double", "Enum", "Error", "Extension", "Float", "Import", "Int", "Main", "MainActor",
        "Never", "Optional", "Plugin", "Protocol", "Result", "Self", "Sendable", "Set",
        "String", "Struct", "Switch", "System", "Task", "Type", "URL", "Void"
    ]

}

// MARK: - Project Descriptor

/// Captures the local `machoo.project.json` descriptor enabling no-flag CLI workflows for standalone extensions.
struct MacHooProjectDescriptor: Sendable, Hashable, Codable {

    // MARK: - Constants

    /// Canonical filename discovered at the root of every standalone extension project.
    static let fileName = "machoo.project.json"

    /// Current descriptor schema version.
    static let currentSchemaVersion = 1

    /// Upper bound on descriptor JSON size to reject runaway or hostile files before decoding.
    static let maxDescriptorBytes = 262_144

    // MARK: - Nested Configuration Types

    /// Records exact SwiftPM package, target, product, watch-directory, and launch metadata.
    struct PackageConfig: Sendable, Hashable, Codable {

        /// SwiftPM package name declared in `Package.swift`.
        let packageName: String

        /// Library target hosting the `MacHooPlugin` type.
        let libraryTarget: String

        /// Executable product built and launched by `dev`, `preview`, `inspect`, `simulate`, and `pack`.
        let executableProduct: String

        /// Swift Testing target executed by `test`.
        let testTarget: String

        /// Relative source directory watched for hot-reload changes (defaults to `"Sources"`).
        let watchDirectory: String

        /// Static command-line arguments forwarded to the extension executable during dev and packaging.
        let launchArguments: [String]

        init(
            packageName: String,
            libraryTarget: String,
            executableProduct: String,
            testTarget: String,
            watchDirectory: String = "Sources",
            launchArguments: [String] = []
        ) {

            self.packageName       = packageName
            self.libraryTarget     = libraryTarget
            self.executableProduct = executableProduct
            self.testTarget        = testTarget
            self.watchDirectory    = watchDirectory
            self.launchArguments   = launchArguments

        }

    }

    /// Mirrors `PluginManifest` fields in deterministic JSON so packaging preserves exact metadata.
    struct ManifestConfig: Sendable, Hashable, Codable {

        /// Reverse-DNS plugin identifier.
        let id: String

        /// Display name shown in catalogs and Settings.
        let name: String

        /// Semantic version string (`MAJOR.MINOR.PATCH`).
        let version: String

        /// One-line summary of the extension.
        let summary: String

        /// Optional author or organization name.
        let author: String?

        /// Optional homepage or repository URL.
        let homepageURL: URL?

        /// Functional grouping category.
        let category: PluginCategory

        /// SF Symbol name representing the extension.
        let symbolName: String

        /// Minimum `MacHooSDK` semantic version required.
        let minimumSDKVersion: String

        /// Ordered list of required `PluginPermission` capabilities.
        let requiredPermissions: [PluginPermission]

        /// Search keywords for catalog discovery.
        let keywords: [String]

        /// Activation and hibernation policy (`.alwaysOn` or `.onDemand(...)`).
        let activationPolicy: PluginActivationPolicy

        init(
            id: String,
            name: String,
            version: String = "0.1.0",
            summary: String,
            author: String? = nil,
            homepageURL: URL? = nil,
            category: PluginCategory,
            symbolName: String,
            minimumSDKVersion: String = MacHooSDK.version,
            requiredPermissions: [PluginPermission],
            keywords: [String] = [],
            activationPolicy: PluginActivationPolicy = .alwaysOn
        ) {

            self.id                  = id
            self.name                = name
            self.version             = version
            self.summary             = summary
            self.author              = author
            self.homepageURL         = homepageURL
            self.category            = category
            self.symbolName          = symbolName
            self.minimumSDKVersion   = minimumSDKVersion
            self.requiredPermissions = requiredPermissions
            self.keywords            = keywords
            self.activationPolicy    = activationPolicy

        }

        /// Converts this configuration into a `PluginManifest`.
        func makePluginManifest() -> PluginManifest {

            PluginManifest(
                id: id,
                name: name,
                version: version,
                summary: summary,
                author: author,
                homepageURL: homepageURL,
                category: category,
                symbolName: symbolName,
                minimumSDKVersion: minimumSDKVersion,
                requiredPermissions: Set(requiredPermissions),
                keywords: keywords,
                activationPolicy: activationPolicy
            )

        }

    }

    /// Records `.machooext` output, backup schema, documentation files, and resource ceilings.
    struct BundleConfig: Sendable, Hashable, Codable {

        /// Plain `.machooext` directory filename created inside `outputDirectory`.
        let bundleName: String

        /// Relative directory under the project root where packed bundles are written (defaults to `"dist"`).
        let outputDirectory: String

        /// Portable preference keys preserved during host backup and restore.
        let backupSchema: PluginBackupSchema

        /// Idle shutdown timeout in seconds (`0...86_400`).
        let idleTimeoutSeconds: Int

        /// Maximum memory ceiling in megabytes (`8...512`).
        let maxMemoryMB: Int

        /// Optional relative path to the license file bundled at the root of `.machooext`.
        let licenseFile: String?

        /// Optional relative path to the README file bundled at the root of `.machooext`.
        let readmeFile: String?

        init(
            bundleName: String,
            outputDirectory: String = "dist",
            backupSchema: PluginBackupSchema = .empty,
            idleTimeoutSeconds: Int = 300,
            maxMemoryMB: Int = 64,
            licenseFile: String? = "LICENSE.txt",
            readmeFile: String? = "README.md"
        ) {

            self.bundleName         = bundleName
            self.outputDirectory    = outputDirectory
            self.backupSchema       = backupSchema
            self.idleTimeoutSeconds = max(0, min(86_400, idleTimeoutSeconds))
            self.maxMemoryMB        = max(8, min(512, maxMemoryMB))
            self.licenseFile        = licenseFile
            self.readmeFile         = readmeFile

        }

    }

    /// Records default standalone simulator preview and scenario preferences.
    struct PreviewConfig: Sendable, Hashable, Codable {

        /// Optional simulator scenario identifier forwarded to `machoo-sim --scenario <id>`.
        let scenario: String?

        /// Optional preferred host surface kind for preview guidance.
        let surfaceKind: NotchSurfaceKind?

        init(scenario: String? = nil, surfaceKind: NotchSurfaceKind? = nil) {

            self.scenario    = scenario
            self.surfaceKind = surfaceKind

        }

    }

    // MARK: - Properties

    /// Descriptor schema version (`1`).
    let schemaVersion: Int

    /// Canonical project slug.
    let slug: String

    /// Template identifier used to scaffold the project.
    let template: String

    /// SwiftPM package and executable metadata.
    let package: PackageConfig

    /// Extension manifest metadata preserved into `.machooext` bundles.
    let manifest: ManifestConfig

    /// Packaging and resource-budget configuration.
    let bundle: BundleConfig

    /// Optional simulator preview and scenario defaults.
    let preview: PreviewConfig?

    // MARK: - Lifecycle

    init(
        schemaVersion: Int = MacHooProjectDescriptor.currentSchemaVersion,
        slug: String,
        template: String,
        package: PackageConfig,
        manifest: ManifestConfig,
        bundle: BundleConfig,
        preview: PreviewConfig? = nil
    ) {

        self.schemaVersion = schemaVersion
        self.slug          = slug
        self.template      = template
        self.package       = package
        self.manifest      = manifest
        self.bundle        = bundle
        self.preview       = preview

    }

    // MARK: - Validation

    /// Validates descriptor schema version, nested `PluginManifest`, package names, and path safety.
    ///
    /// - Throws: `MacHooError.invalidManifest` when any invariant or path-safety check fails.
    func validate() throws {

        guard schemaVersion == Self.currentSchemaVersion else {

            throw MacHooError.invalidManifest(
                reason: "Unsupported \(Self.fileName) schemaVersion \(schemaVersion); expected \(Self.currentSchemaVersion)."
            )

        }

        _ = try MacHooProjectIdentity(rawSlug: slug, displayName: manifest.name, pluginID: manifest.id)

        guard MacHooProjectTemplate(cliValue: template) != nil else {

            throw MacHooError.invalidManifest(
                reason: "Unknown project template '\(template)'. Supported: \(MacHooProjectTemplate.allCaseNames)."
            )

        }

        for (field, value) in [
            ("package.packageName", package.packageName),
            ("package.libraryTarget", package.libraryTarget),
            ("package.executableProduct", package.executableProduct),
            ("package.testTarget", package.testTarget)
        ] {

            guard Self.isSafeSwiftTargetName(value) else {

                throw MacHooError.invalidManifest(reason: "Invalid \(field) '\(value)'.")

            }

        }

        try Self.validateRelativeSubpath(package.watchDirectory, field: "package.watchDirectory")

        if package.launchArguments.contains(where: { $0.contains("\0") || $0.contains("\n") }) {

            throw MacHooError.invalidManifest(reason: "package.launchArguments must not contain NUL or newline characters.")

        }

        try manifest.makePluginManifest().validate()

        guard bundle.bundleName.hasSuffix(".machooext"),
              bundle.bundleName.count > ".machooext".count,
              !bundle.bundleName.contains("/"),
              !bundle.bundleName.contains("\\"),
              !bundle.bundleName.contains(".."),
              !bundle.bundleName.hasPrefix("."),
              !bundle.bundleName.contains("\0")
        else {

            throw MacHooError.invalidManifest(
                reason: "bundle.bundleName '\(bundle.bundleName)' must be a plain filename ending in '.machooext'."
            )

        }

        try Self.validateRelativeSubpath(bundle.outputDirectory, field: "bundle.outputDirectory")
        if let licenseFile = bundle.licenseFile {

            try Self.validateRelativeSubpath(licenseFile, field: "bundle.licenseFile")

        }
        if let readmeFile = bundle.readmeFile {

            try Self.validateRelativeSubpath(readmeFile, field: "bundle.readmeFile")

        }

        guard (0...86_400).contains(bundle.idleTimeoutSeconds) else {

            throw MacHooError.invalidManifest(reason: "bundle.idleTimeoutSeconds must be within 0...86400.")

        }
        guard (8...512).contains(bundle.maxMemoryMB) else {

            throw MacHooError.invalidManifest(reason: "bundle.maxMemoryMB must be within 8...512.")

        }

        if let scenario = preview?.scenario, !Self.isValidScenarioID(scenario) {

            throw MacHooError.invalidManifest(
                reason: "preview.scenario '\(scenario)' must be 1...64 ASCII letters, digits, '.', '_', or '-'."
            )

        }

    }

    /// Validates a simulator scenario identifier passed on the CLI or stored in `machoo.project.json`.
    static func isValidScenarioID(_ value: String) -> Bool {

        guard !value.isEmpty, value.count <= 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 65 && v <= 90)
                || (v >= 97 && v <= 122)
                || (v >= 48 && v <= 57)
                || v == 45 || v == 46 || v == 95
        }

    }

    private static func isSafeSwiftTargetName(_ value: String) -> Bool {

        guard !value.isEmpty, value.count <= 128,
              !value.contains("/"),
              !value.contains("\\"),
              !value.contains(".."),
              !value.contains("\0"),
              !value.contains("\n")
        else { return false }

        return value.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 65 && v <= 90)
                || (v >= 97 && v <= 122)
                || (v >= 48 && v <= 57)
                || v == 95 || v == 45
        }

    }

    /// Rejects absolute paths, parent traversal (`..`), backslashes, and NUL bytes in descriptor-owned subpaths.
    static func validateRelativeSubpath(_ path: String, field: String) throws {

        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0"),
              !trimmed.split(separator: "/").contains("..")
        else {

            throw MacHooError.invalidManifest(
                reason: "\(field) '\(path)' must be a relative path within the project root without '..'."
            )

        }

    }

    /// Encodes the descriptor deterministically with pretty-printing and sorted keys.
    func encodedJSON() throws -> Data {

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data

    }

}

// MARK: - Resolved Project & Workspace Discovery

/// Pairs a validated `MacHooProjectDescriptor` with its resolved filesystem root and derived paths.
struct ResolvedMacHooProject: Sendable {

    // MARK: - Properties

    /// Root directory containing `Package.swift` and `machoo.project.json`.
    let rootURL: URL

    /// Exact path to `machoo.project.json`.
    let descriptorURL: URL

    /// Validated project descriptor decoded from `descriptorURL`.
    let descriptor: MacHooProjectDescriptor

    /// SwiftPM manifest URL at `<rootURL>/Package.swift`.
    var packageManifestURL: URL { rootURL.appending(path: "Package.swift", directoryHint: .notDirectory) }

    /// Source directory watched by `dev` and `preview`.
    var watchDirectoryURL: URL { rootURL.appending(path: descriptor.package.watchDirectory, directoryHint: .isDirectory) }

    /// Directory where `pack` places the `.machooext` bundle.
    var outputDirectoryURL: URL { rootURL.appending(path: descriptor.bundle.outputDirectory, directoryHint: .isDirectory) }

    /// Default `.machooext` bundle path produced by no-flag `pack` and checked by no-flag `validate`.
    var bundleURL: URL { outputDirectoryURL.appending(path: descriptor.bundle.bundleName, directoryHint: .isDirectory) }

    /// Optional license file URL inside `rootURL`.
    var licenseURL: URL? {
        descriptor.bundle.licenseFile.map { rootURL.appending(path: $0, directoryHint: .notDirectory) }
    }

    /// Optional README file URL inside `rootURL`.
    var readmeURL: URL? {
        descriptor.bundle.readmeFile.map { rootURL.appending(path: $0, directoryHint: .notDirectory) }
    }

    // MARK: - Discovery & Loading

    /// Resolves a project either from an explicit `--project` path or by walking upward from `startingDirectory`.
    ///
    /// - Parameters:
    ///   - explicitPath: Optional path to a project directory or directly to a `machoo.project.json` file.
    ///   - startingDirectory: Starting directory for upward discovery when `explicitPath` is `nil`.
    ///
    /// - Returns: A validated `ResolvedMacHooProject`.
    static func resolve(
        explicitPath: String? = nil,
        startingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    ) throws -> ResolvedMacHooProject {

        if let explicitPath, !explicitPath.isEmpty {

            let candidate = URL(fileURLWithPath: explicitPath).standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir) else {

                throw MacHooError.invalidManifest(reason: "Project path does not exist: \(candidate.path)")

            }

            let descriptorURL = isDir.boolValue
                ? candidate.appending(path: MacHooProjectDescriptor.fileName, directoryHint: .notDirectory)
                : candidate
            return try load(descriptorURL: descriptorURL)

        }

        if let discovered = try discoverUpward(from: startingDirectory) {

            return discovered

        }

        throw MacHooError.invalidManifest(
            reason: "No \(MacHooProjectDescriptor.fileName) found in \(startingDirectory.path) or any parent directory. Run 'machoo create <slug>' or pass '--project <path>'."
        )

    }

    /// Walks upward from `startingDirectory` looking for `machoo.project.json`, returning `nil` if absent.
    ///
    /// Throws if a `machoo.project.json` file IS found but fails validation or decoding, so corrupt
    /// descriptors never silently fall back to bare package behavior.
    static func discoverUpward(from startingDirectory: URL) throws -> ResolvedMacHooProject? {

        var cursor = startingDirectory.standardizedFileURL
        var visited = Set<String>()

        while visited.insert(cursor.path).inserted {

            let candidate = cursor.appending(path: MacHooProjectDescriptor.fileName, directoryHint: .notDirectory)
            var info = stat()
            if lstat(candidate.path, &info) == 0 {

                return try load(descriptorURL: candidate)

            }

            let parent = cursor.deletingLastPathComponent().standardizedFileURL
            if parent.path == cursor.path { break }
            cursor = parent

        }

        return nil

    }

    /// Loads and validates a `machoo.project.json` file while refusing symlinks and oversized payloads.
    static func load(descriptorURL: URL) throws -> ResolvedMacHooProject {

        let standardized = descriptorURL.standardizedFileURL

        // SAFETY: `lstat` rejects symlinks and non-regular files before reading, and size cap stops
        // giant hand-crafted JSON payloads from exhausting CLI memory.
        var info = stat()
        guard lstat(standardized.path, &info) == 0 else {

            throw MacHooError.invalidManifest(
                reason: "Missing project descriptor at \(standardized.path)."
            )

        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {

            throw MacHooError.invalidManifest(
                reason: "Refusing non-regular or symlinked project descriptor at \(standardized.path)."
            )

        }
        guard info.st_size <= MacHooProjectDescriptor.maxDescriptorBytes else {

            throw MacHooError.invalidManifest(
                reason: "Project descriptor at \(standardized.path) exceeded \(MacHooProjectDescriptor.maxDescriptorBytes) bytes."
            )

        }

        let data = try Data(contentsOf: standardized)
        let descriptor: MacHooProjectDescriptor
        do {

            descriptor = try JSONDecoder().decode(MacHooProjectDescriptor.self, from: data)

        } catch {

            throw MacHooError.invalidManifest(
                reason: "Failed to decode \(standardized.path): \(error.localizedDescription)"
            )

        }

        try descriptor.validate()
        let rootURL = standardized.deletingLastPathComponent().standardizedFileURL
        return ResolvedMacHooProject(rootURL: rootURL, descriptorURL: standardized, descriptor: descriptor)

    }

    /// Scans `rootDirectory` (bounded depth and entry count) for local MacHoo extension projects.
    static func scanProjects(in rootDirectory: URL, maxDepth: Int = 3) -> [ResolvedMacHooProject] {

        let standardizedRoot = rootDirectory.standardizedFileURL
        let prunedDirs: Set<String> = [".build", ".git", ".swiftpm", "DerivedData", "node_modules", "dist"]
        var found: [ResolvedMacHooProject] = []
        var seenRoots = Set<String>()

        if let current = try? discoverUpward(from: standardizedRoot),
           seenRoots.insert(current.rootURL.path).inserted
        {

            found.append(current)

        }

        var queue: [(url: URL, depth: Int)] = [(standardizedRoot, 0)]
        var queueIndex = 0
        var scannedEntries = 0
        let maxEntries = 2_000

        while queueIndex < queue.count, scannedEntries < maxEntries {

            let (dir, depth) = queue[queueIndex]
            queueIndex += 1

            let descriptorCandidate = dir.appending(path: MacHooProjectDescriptor.fileName, directoryHint: .notDirectory)
            var descStat = stat()
            if lstat(descriptorCandidate.path, &descStat) == 0,
               (descStat.st_mode & S_IFMT) == S_IFREG,
               let resolved = try? load(descriptorURL: descriptorCandidate),
               seenRoots.insert(resolved.rootURL.path).inserted
            {

                found.append(resolved)

            }

            guard depth < maxDepth else { continue }

            guard let children = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {

                scannedEntries += 1
                if scannedEntries >= maxEntries { break }

                let name = child.lastPathComponent
                if prunedDirs.contains(name) || name.hasSuffix(".machooext") { continue }

                // SAFETY: `lstat` skips symlinked subdirectories so cyclic links never trap scans.
                var childStat = stat()
                guard lstat(child.path, &childStat) == 0, (childStat.st_mode & S_IFMT) == S_IFDIR else {
                    continue
                }

                queue.append((child.standardizedFileURL, depth + 1))

            }

        }

        return found.sorted { $0.rootURL.path < $1.rootURL.path }

    }

}
