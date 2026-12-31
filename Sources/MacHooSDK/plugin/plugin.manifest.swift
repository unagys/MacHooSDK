import Foundation

// MARK: - On-Demand Activation & Auto-Hibernation

/// Declares an event trigger capable of waking an on-demand out-of-process extension from 0 MB hibernation.
public enum ActivationTrigger: Sendable, Hashable, Codable {

    /// Wakes the plugin when the user queries the host Launcher.
    case launcherQuery

    /// Wakes the plugin when a deep-link URL targeting this plugin arrives.
    case urlRoute

    /// Wakes the plugin when files conforming to any of `utis` are dropped onto the notch or shelf.
    case fileDrop(utis: [String])

    /// Wakes the plugin when one of its registered global hotkeys fires.
    case hotkey

    /// Wakes the plugin periodically at `intervalSeconds` (clamped by host energy budgets).
    case schedule(intervalSeconds: Double)

    /// Wakes the plugin when a named host system event occurs (e.g. `"vpnChanged"`, `"screenLocked"`).
    case systemEvent(String)

    /// Wakes the plugin when another extension or App Intent invokes `intentID`.
    case extensionIntent(String)

}

/// Controls whether a plugin stays resident or runs on demand and auto-hibernates to 0 MB RAM when idle.
public enum PluginActivationPolicy: Sendable, Hashable, Codable {

    /// Keeps the plugin active for the full host lifecycle.
    case alwaysOn

    /// Starts the plugin strictly when one of `triggers` fires and hibernates it after `idleTimeoutSeconds`.
    case onDemand(triggers: [ActivationTrigger], idleTimeoutSeconds: Double = 60)

}

// MARK: - Plugin Manifest

/// Describes static metadata and capability requirements for a `MacHooPlugin`.
///
/// Hosts validate every manifest before registration to guarantee well-formed reverse-DNS
/// identifiers, semantic version strings, and non-empty display metadata.
public struct PluginManifest: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Identifies the plugin using reverse-DNS notation such as `"com.example.pomodoro"`.
    public let id: String

    /// Displays the plugin name in the host catalog and Settings.
    public let name: String

    /// Specifies the plugin's semantic version string (`MAJOR.MINOR.PATCH` with optional prerelease or build metadata).
    public let version: String

    /// Summarizes what the plugin does in a single line.
    public let summary: String

    /// Identifies the optional author or organization name.
    public let author: String?

    /// Links to the optional project homepage or repository URL.
    public let homepageURL: URL?

    /// Groups the plugin inside host catalogs and Settings.
    public let category: PluginCategory

    /// Specifies the SF Symbol name representing the plugin when no custom app icon is provided.
    public let symbolName: String

    /// Declares the minimum `MacHooSDK` semantic version required by this plugin.
    public let minimumSDKVersion: String

    /// Lists permissions declared by the plugin for transparent user disclosure.
    public let requiredPermissions: Set<PluginPermission>

    /// Provides search keywords to improve discoverability in host catalogs.
    public let keywords: [String]

    /// Declares whether the host should keep this plugin resident or wake it on demand and hibernate when idle.
    ///
    /// Optional on the wire so manifests serialized by earlier `MacHooSDK` versions decode cleanly as `.alwaysOn`.
    public let activationPolicy: PluginActivationPolicy?

    // MARK: - Initialization

    /// Creates a plugin manifest.
    ///
    /// - Parameters:
    ///   - id: Reverse-DNS plugin identifier.
    ///   - name: Display name shown in catalogs and Settings.
    ///   - version: Semantic version string following SemVer 2.0.
    ///   - summary: Concise one-line description of the plugin.
    ///   - author: Optional author or organization name.
    ///   - homepageURL: Optional project homepage or repository URL.
    ///   - category: Functional grouping category for the plugin.
    ///   - symbolName: Optional SF Symbol override; defaults to `category.defaultSymbolName` when `nil`.
    ///   - minimumSDKVersion: Minimum `MacHooSDK` semantic version required; defaults to `MacHooSDK.version`.
    ///   - requiredPermissions: Capabilities declared by the plugin.
    ///   - keywords: Search keywords associated with the plugin.
    ///   - activationPolicy: Optional on-demand activation and auto-hibernation policy; defaults to `nil` (`.alwaysOn`).
    public init(
        id: String,
        name: String,
        version: String,
        summary: String,
        author: String? = nil,
        homepageURL: URL? = nil,
        category: PluginCategory = .utilities,
        symbolName: String? = nil,
        minimumSDKVersion: String = MacHooSDK.version,
        requiredPermissions: Set<PluginPermission> = [],
        keywords: [String] = [],
        activationPolicy: PluginActivationPolicy? = nil
    ) {

        self.id                  = id
        self.name                = name
        self.version             = version
        self.summary             = summary
        self.author              = author
        self.homepageURL         = homepageURL
        self.category            = category
        self.symbolName          = symbolName ?? category.defaultSymbolName
        self.minimumSDKVersion   = minimumSDKVersion
        self.requiredPermissions = requiredPermissions
        self.keywords            = keywords
        self.activationPolicy    = activationPolicy

    }

    /// Returns the effective activation policy, defaulting to `.alwaysOn` when omitted.
    public var effectiveActivationPolicy: PluginActivationPolicy {

        activationPolicy ?? .alwaysOn

    }

    // MARK: - Validation

    /// Validates all manifest fields against identifier, metadata, and semantic version rules.
    ///
    /// - Throws: `MacHooError.invalidManifest` when any required field is empty or malformed.
    public func validate() throws(MacHooError) {

        try Self.validatePluginID(id)

        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

            throw .invalidManifest(reason: "Plugin name must not be empty.")

        }

        if summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

            throw .invalidManifest(reason: "Plugin summary must not be empty.")

        }

        if symbolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

            throw .invalidManifest(reason: "Symbol name must not be empty.")

        }

        if !Self.isValidSemanticVersion(version) {

            throw .invalidManifest(reason: "Version '\(version)' must follow semantic versioning (e.g. '1.0.0').")

        }

        if !Self.isValidSemanticVersion(minimumSDKVersion) {

            throw .invalidManifest(
                reason: "Minimum SDK version '\(minimumSDKVersion)' must follow semantic versioning."
            )

        }

        if case .onDemand(let triggers, let idleTimeoutSeconds) = activationPolicy {

            guard !triggers.isEmpty, triggers.count <= 16 else {

                throw .invalidManifest(reason: "On-demand activation requires 1...16 triggers.")

            }
            guard idleTimeoutSeconds.isFinite, idleTimeoutSeconds >= 5, idleTimeoutSeconds <= 86_400 else {

                throw .invalidManifest(reason: "On-demand idleTimeoutSeconds must be finite within 5...86400.")

            }

        }

    }

    // MARK: - Searching

    /// Evaluates whether a search query is empty or matches the manifest's searchable metadata.
    ///
    /// - Parameter query: User-entered search string matched against identifier, name, summary, category, author, and keywords.
    /// - Returns: `true` when `query` is blank or matches any searchable metadata field.
    public func matches(searchQuery query: String) -> Bool {

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let searchable = [
            id,
            name,
            summary,
            category.displayName,
            author ?? "",
            keywords.joined(separator: " ")
        ].joined(separator: " ")

        // Finder-style case- and diacritic-insensitive matching without hand-rolled Unicode folding.
        return searchable.localizedStandardContains(trimmed)

    }

    // MARK: - Identifier & Version Rules

    /// Validates a reverse-DNS plugin identifier.
    ///
    /// Valid identifiers are 1 to 128 characters long, contain at least two dot-separated segments,
    /// and use only lowercase ASCII letters, digits, and internal hyphens.
    ///
    /// - Parameter id: Candidate reverse-DNS identifier to verify.
    /// - Throws: `MacHooError.invalidManifest` when `id` violates reverse-DNS syntax or length bounds.
    public static func validatePluginID(_ id: String) throws(MacHooError) {

        // SAFETY: pluginID doubles as a UserDefaults key prefix, IPC routing token, and on-disk
        // path segment. Strict lowercase ASCII + no empty segments shuts down path traversal ("..")
        // and prevents case-insensitive APFS volumes from colliding two "distinct" plugin IDs.
        guard !id.isEmpty, id.count <= 128 else {

            throw .invalidManifest(reason: "Plugin ID must be between 1 and 128 characters.")

        }

        let segments = id.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2 else {

            throw .invalidManifest(
                reason: "Plugin ID '\(id)' must use reverse-DNS format (e.g. 'com.example.plugin')."
            )

        }

        for segment in segments {

            guard !segment.isEmpty else {

                throw .invalidManifest(
                    reason: "Plugin ID '\(id)' must not contain empty segments or leading/trailing dots."
                )

            }

            guard let first = segment.first, first.isASCIILowercaseAlphanumeric else {

                throw .invalidManifest(
                    reason: "Each segment of plugin ID '\(id)' must start with a lowercase ASCII letter or digit."
                )

            }

            guard segment.allSatisfy({ $0.isASCIILowercaseAlphanumeric || $0 == "-" }) else {

                throw .invalidManifest(
                    reason: "Plugin ID '\(id)' may contain only lowercase ASCII letters, digits, hyphens, and dots."
                )

            }

            guard segment.last != "-" else {

                throw .invalidManifest(reason: "Segments in plugin ID '\(id)' must not end with a hyphen.")

            }

        }

    }

    /// Validates whether a version string conforms to Semantic Versioning 2.0 (`MAJOR.MINOR.PATCH[-prerelease][+build]`).
    ///
    /// - Parameter string: Candidate semantic version string.
    /// - Returns: `true` when `string` satisfies SemVer 2.0 core, prerelease, and build metadata syntax.
    static func isValidSemanticVersion(_ string: String) -> Bool {

        // Split '+' (build metadata) before '-' (prerelease) because SemVer build identifiers
        // are allowed to contain hyphens (e.g. "1.0.0+exp.sha-5114f85").
        let coreAndBuild = string.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        guard !coreAndBuild.isEmpty else { return false }

        if coreAndBuild.count == 2 {

            let build = coreAndBuild[1]
            guard !build.isEmpty, build.allSatisfy(\.isASCIISemVerExtensionChar) else { return false }

        }

        let coreAndPrerelease = coreAndBuild[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        if coreAndPrerelease.count == 2 {

            let prerelease = coreAndPrerelease[1]
            guard !prerelease.isEmpty, prerelease.allSatisfy(\.isASCIISemVerExtensionChar) else { return false }

        }

        let parts = coreAndPrerelease[0].split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }

        for part in parts {

            guard !part.isEmpty, part.allSatisfy(\.isASCIIDigit) else { return false }
            // SemVer forbids leading zeros ("01.2.3") so string equality and numeric parsing never disagree.
            if part.count > 1 && part.first == "0" { return false }

        }

        return true

    }

}

// MARK: - Private ASCII Helpers

private extension Character {

    // WARNING: Checking `unicodeScalars.count == 1` is non-negotiable — a Swift Character is an
    // extended grapheme cluster, so `"a\u{0301}"` ("á") has ASCII `'a'` as its first scalar while
    // still smuggling combining diacritics straight through a naive `first`-only check.

    var isASCIIDigit: Bool {

        guard let scalar = unicodeScalars.first, unicodeScalars.count == 1 else { return false }

        return scalar.value >= 48 && scalar.value <= 57

    }

    var isASCIILowercaseAlphanumeric: Bool {

        guard let scalar = unicodeScalars.first, unicodeScalars.count == 1 else { return false }
        let value = scalar.value

        return (value >= 97 && value <= 122) || (value >= 48 && value <= 57)

    }

    var isASCIISemVerExtensionChar: Bool {

        guard let scalar = unicodeScalars.first, unicodeScalars.count == 1 else { return false }
        let value = scalar.value

        return (value >= 48 && value <= 57)
            || (value >= 65 && value <= 90)
            || (value >= 97 && value <= 122)
            || value == 45
            || value == 46

    }

}
