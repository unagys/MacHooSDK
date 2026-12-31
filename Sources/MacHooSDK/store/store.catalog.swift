import Foundation

// MARK: - Store Listing

/// Describes a single publishable extension release inside a signed `ExtensionStoreCatalog`.
public struct ExtensionStoreListing: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Reverse-DNS plugin identifier uniquely identifying the extension in the catalog.
    public let id: String

    /// Human-readable display name between `1` and `80` characters.
    public let name: String

    /// Semantic version string of this published release.
    public let version: String

    /// Short description of the extension's functionality.
    public let summary: String

    /// Display name of the extension author or organization.
    public let author: String

    /// Store category used for browsing and filtering.
    public let category: PluginCategory

    /// SF Symbol name representing the extension in store listings.
    public let symbolName: String

    /// Identifier of the publisher signing key used to produce `ed25519Signature`.
    public let publisherKeyID: String

    /// HTTPS URL from which the `.machooext` release archive is downloaded.
    public let downloadURL: String

    /// Lowercase 64-character hexadecimal SHA-256 digest of the downloadable release archive.
    public let archiveSHA256: String

    /// Base64-encoded 64-byte Ed25519 signature authenticating the release.
    public let ed25519Signature: String

    /// Minimum semantic SDK version required by this extension.
    public let minSDKVersion: String

    /// Capabilities the extension requests upon installation.
    public let requiredPermissions: [PluginPermission]

    /// Host presentation slots the extension contributes to.
    public let surfaces: [MacHooSurfaceKind]

    /// SPDX or display license identifier for the extension.
    public let licenseName: String

    /// Optional Markdown or plain-text changelog for this version.
    public let releaseNotes: String?

    /// Optional HTTPS project or documentation URL.
    public let homepageURL: String?

    // MARK: - Initialization

    /// Creates a store catalog listing for a signed extension release.
    ///
    /// - Parameters:
    ///   - id: Reverse-DNS plugin identifier.
    ///   - name: Human-readable display name.
    ///   - version: Semantic version string.
    ///   - summary: Short extension summary.
    ///   - author: Extension author or publisher name.
    ///   - category: Catalog category. Defaults to `.utilities`.
    ///   - symbolName: SF Symbol name for store UI. Defaults to `"puzzlepiece.extension"`.
    ///   - publisherKeyID: Signing key identifier matching a trusted public key.
    ///   - downloadURL: HTTPS URL pointing to the release archive.
    ///   - archiveSHA256: Hex-encoded SHA-256 digest of the archive (normalized to lowercase).
    ///   - ed25519Signature: Base64-encoded 64-byte Ed25519 signature.
    ///   - minSDKVersion: Minimum compatible SDK semantic version. Defaults to `"1.0.0"`.
    ///   - requiredPermissions: Permissions declared by the extension. Defaults to `[.ipc]`.
    ///   - surfaces: Host surface slots used by the extension. Defaults to `[]`.
    ///   - licenseName: License name string. Defaults to `"MIT"`.
    ///   - releaseNotes: Optional release notes. Defaults to `nil`.
    ///   - homepageURL: Optional HTTPS homepage URL. Defaults to `nil`.
    public init(
        id: String,
        name: String,
        version: String,
        summary: String,
        author: String,
        category: PluginCategory = .utilities,
        symbolName: String = "puzzlepiece.extension",
        publisherKeyID: String,
        downloadURL: String,
        archiveSHA256: String,
        ed25519Signature: String,
        minSDKVersion: String = "1.0.0",
        requiredPermissions: [PluginPermission] = [.ipc],
        surfaces: [MacHooSurfaceKind] = [],
        licenseName: String = "MIT",
        releaseNotes: String? = nil,
        homepageURL: String? = nil
    ) {

        self.id                  = id
        self.name                = name
        self.version             = version
        self.summary             = summary
        self.author              = author
        self.category            = category
        self.symbolName          = symbolName
        self.publisherKeyID      = publisherKeyID
        self.downloadURL         = downloadURL
        self.archiveSHA256       = archiveSHA256.lowercased()
        self.ed25519Signature    = ed25519Signature
        self.minSDKVersion       = minSDKVersion
        self.requiredPermissions = requiredPermissions
        self.surfaces            = surfaces
        self.licenseName         = licenseName
        self.releaseNotes        = releaseNotes
        self.homepageURL         = homepageURL

    }

    // MARK: - Validation

    /// Validates metadata formatting, HTTPS transport constraints, SHA-256 hex encoding, and Ed25519 signature length.
    ///
    /// This method checks structural integrity only; cryptographic verification against downloaded
    /// archive bytes and a trusted keyring occurs during installation.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` if any field violates catalog schema rules.
    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(id)
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 80 else {

            throw .invalidManifest(reason: "Store listing name must be 1...80 characters.")

        }
        guard PluginManifest.isValidSemanticVersion(version) else {

            throw .invalidManifest(reason: "Store listing version '\(version)' must follow semantic versioning.")

        }
        guard PluginManifest.isValidSemanticVersion(minSDKVersion) else {

            throw .invalidManifest(reason: "Store listing minSDKVersion '\(minSDKVersion)' must follow semantic versioning.")

        }
        guard !publisherKeyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {

            throw .invalidManifest(reason: "Store listing requires publisherKeyID.")

        }
        // Require non-nil host alongside "https": URL(string: "https:///etc/passwd") and "https:"
        // happily parse with scheme == "https" and no host whatsoever.
        guard let url = URL(string: downloadURL), url.scheme?.lowercased() == "https", url.host != nil else {

            throw .invalidManifest(reason: "Store listing downloadURL must use HTTPS.")

        }
        if let homepageURL {

            guard let home = URL(string: homepageURL), home.scheme?.lowercased() == "https", home.host != nil else {

                throw .invalidManifest(reason: "Store listing homepageURL must use HTTPS.")

            }

        }
        // Synthesized Codable init(from:) bypasses our memberwise init's `.lowercased()`, so enforce
        // strict lowercase ASCII hex here rather than silently tripping case-sensitive digest checks later.
        guard archiveSHA256.count == 64,
              archiveSHA256.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102)
              })
        else {

            throw .invalidManifest(reason: "Store listing archiveSHA256 must be 64-character lowercase hex.")

        }
        // Structural check only (raw Ed25519 signatures are always 64 bytes); cryptographic proof runs on download.
        guard let sigData = Data(base64Encoded: ed25519Signature), sigData.count == 64 else {

            throw .invalidManifest(reason: "Store listing ed25519Signature must decode to 64 bytes.")

        }

    }

}

// MARK: - Store Catalog

/// Represents a versioned catalog of signed `.machooext` releases hosted on GitHub Releases or any static HTTPS endpoint.
public struct ExtensionStoreCatalog: Sendable, Hashable, Codable {

    // MARK: - Constants

    /// Current wire schema version supported by this SDK release (`1`).
    public static let currentSchemaVersion = 1

    // MARK: - Properties

    /// Schema version number of this catalog document.
    public let schemaVersion: Int

    /// Timestamp recording when the catalog index was generated.
    public let generatedAt: Date

    /// Directory mapping publisher key identifiers to base64-encoded raw Ed25519 public keys.
    ///
    /// Callers must pin root trust out of band rather than implicitly trusting public keys embedded in
    /// an unauthenticated catalog response.
    public let publisherPublicKeys: [String: String]

    /// Published extension listings contained in the catalog.
    public let extensions: [ExtensionStoreListing]

    // MARK: - Initialization

    /// Creates an extension store catalog document.
    ///
    /// - Parameters:
    ///   - schemaVersion: Catalog schema version. Defaults to `ExtensionStoreCatalog.currentSchemaVersion`.
    ///   - generatedAt: Catalog generation timestamp. Defaults to the current date.
    ///   - publisherPublicKeys: Map of publisher `keyID` to base64-encoded raw Ed25519 public key. Defaults to `[:]`.
    ///   - extensions: Ordered list of extension store listings.
    public init(
        schemaVersion: Int = ExtensionStoreCatalog.currentSchemaVersion,
        generatedAt: Date = Date(),
        publisherPublicKeys: [String: String] = [:],
        extensions: [ExtensionStoreListing]
    ) {

        self.schemaVersion       = schemaVersion
        self.generatedAt         = generatedAt
        self.publisherPublicKeys = publisherPublicKeys
        self.extensions          = extensions

    }

    // MARK: - Validation

    /// Validates the catalog schema version, every contained listing, and uniqueness of extension identifiers.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` if the schema version is unsupported, any listing
    ///   is invalid, or duplicate extension identifiers are present.
    public func validate() throws(MacHooError) {

        // Exact schemaVersion equality—guessing forward compatibility on signed install metadata is how
        // downgrade bugs happen.
        guard schemaVersion == Self.currentSchemaVersion else {

            throw .invalidManifest(reason: "Unsupported store catalog schemaVersion \(schemaVersion).")

        }
        // Reject duplicate IDs so a second malicious entry in the JSON array cannot shadow a vetted listing.
        var seenIDs = Set<String>()
        for entry in extensions {

            try entry.validate()
            guard seenIDs.insert(entry.id).inserted else {

                throw .invalidManifest(reason: "Duplicate store catalog extension id '\(entry.id)'.")

            }

        }

    }

}
