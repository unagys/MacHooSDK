import Foundation

/// Single publishable extension entry inside a signed `ExtensionStoreCatalog`.
public struct ExtensionStoreListing: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let name: String
    public let version: String
    public let summary: String
    public let author: String
    public let category: PluginCategory
    public let symbolName: String
    public let publisherKeyID: String
    public let downloadURL: String
    public let archiveSHA256: String
    public let ed25519Signature: String
    public let minSDKVersion: String
    public let requiredPermissions: [PluginPermission]
    public let surfaces: [MacHooSurfaceKind]
    public let licenseName: String
    public let releaseNotes: String?
    public let homepageURL: String?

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
        guard let url = URL(string: downloadURL), url.scheme?.lowercased() == "https", url.host != nil else {

            throw .invalidManifest(reason: "Store listing downloadURL must use HTTPS.")

        }
        if let homepageURL {

            guard let home = URL(string: homepageURL), home.scheme?.lowercased() == "https", home.host != nil else {

                throw .invalidManifest(reason: "Store listing homepageURL must use HTTPS.")

            }

        }
        guard archiveSHA256.count == 64,
              archiveSHA256.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102)
              })
        else {

            throw .invalidManifest(reason: "Store listing archiveSHA256 must be 64-character lowercase hex.")

        }
        guard let sigData = Data(base64Encoded: ed25519Signature), sigData.count == 64 else {

            throw .invalidManifest(reason: "Store listing ed25519Signature must decode to 64 bytes.")

        }

    }

}

/// Catalog of signed `.machooext` releases served from GitHub Releases or any static HTTPS host.
public struct ExtensionStoreCatalog: Sendable, Hashable, Codable {

    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let generatedAt: Date
    public let publisherPublicKeys: [String: String]
    public let extensions: [ExtensionStoreListing]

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

    public func validate() throws(MacHooError) {

        guard schemaVersion == Self.currentSchemaVersion else {

            throw .invalidManifest(reason: "Unsupported store catalog schemaVersion \(schemaVersion).")

        }
        var seenIDs = Set<String>()
        for entry in extensions {

            try entry.validate()
            guard seenIDs.insert(entry.id).inserted else {

                throw .invalidManifest(reason: "Duplicate store catalog extension id '\(entry.id)'.")

            }

        }

    }

}
