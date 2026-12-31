import CryptoKit
import Foundation

/// Cryptographic Ed25519 signature envelope stored at `<Bundle>.machooext/signature.json`.
public struct ExtensionSignatureEnvelope: Sendable, Hashable, Codable {

    public static let fileName  = "signature.json"
    public static let algorithm = "ed25519"

    public let algorithm: String
    public let keyID: String
    public let pluginID: String
    public let version: String
    public let manifestSHA256: String
    public let executableSHA256: String
    public let signatureBase64: String
    public let signedAt: Date

    public init(
        algorithm: String = ExtensionSignatureEnvelope.algorithm,
        keyID: String,
        pluginID: String,
        version: String,
        manifestSHA256: String,
        executableSHA256: String,
        signatureBase64: String,
        signedAt: Date = Date()
    ) {

        self.algorithm        = algorithm
        self.keyID            = keyID
        self.pluginID         = pluginID
        self.version          = version
        self.manifestSHA256   = manifestSHA256.lowercased()
        self.executableSHA256 = executableSHA256.lowercased()
        self.signatureBase64  = signatureBase64
        self.signedAt         = signedAt

    }

    public static func canonicalPayload(
        pluginID: String,
        version: String,
        manifestSHA256: String,
        executableSHA256: String
    ) -> Data {

        let text = "machooext:v1:\(pluginID):\(version):\(manifestSHA256.lowercased()):\(executableSHA256.lowercased())"
        return Data(text.utf8)

    }

}

/// Generated Ed25519 publisher keypair encoded as raw base64 bytes for CLI and CI workflows.
public struct ExtensionPublisherKeyPair: Sendable, Hashable, Codable {

    public let keyID: String
    public let publicKeyBase64: String
    public let privateKeyBase64: String

    public init(keyID: String, publicKeyBase64: String, privateKeyBase64: String) {

        self.keyID            = keyID
        self.publicKeyBase64  = publicKeyBase64
        self.privateKeyBase64 = privateKeyBase64

    }

    public static func generate(keyID: String) throws -> ExtensionPublisherKeyPair {

        let trimmed = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else {

            throw MacHooError.invalidManifest(reason: "Publisher keyID must be 1...64 characters.")

        }
        let privateKey = Curve25519.Signing.PrivateKey()
        return ExtensionPublisherKeyPair(
            keyID: trimmed,
            publicKeyBase64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            privateKeyBase64: privateKey.rawRepresentation.base64EncodedString()
        )

    }

}

/// Signs `.machooext` bundles using CryptoKit Ed25519 over the validated manifest and binary digests.
public enum ExtensionBundleSigner {

    /// Signs a validated `.machooext` bundle and writes `signature.json` atomically.
    public static func signBundle(
        at bundleURL: URL,
        privateKeyBase64: String,
        keyID: String
    ) throws -> ExtensionSignatureEnvelope {

        let trimmedKeyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyID.isEmpty, trimmedKeyID.count <= 64 else {

            throw MacHooError.invalidManifest(reason: "Publisher keyID must be 1...64 characters.")

        }
        let manifest = try ExtensionBundleTool.validateBundle(at: bundleURL)
        guard let rawKey = Data(base64Encoded: privateKeyBase64) else {

            throw MacHooError.invalidManifest(reason: "Invalid base64 Ed25519 private key.")

        }
        let privateKey     = try Curve25519.Signing.PrivateKey(rawRepresentation: rawKey)
        let manifestURL    = bundleURL.appending(path: ExtensionBundleTool.manifestFileName)
        let manifestSHA256 = try ExtensionBundleTool.sha256Hex(of: manifestURL)
        let message        = ExtensionSignatureEnvelope.canonicalPayload(
            pluginID: manifest.plugin.id,
            version: manifest.plugin.version,
            manifestSHA256: manifestSHA256,
            executableSHA256: manifest.executableSHA256
        )
        let signature = try privateKey.signature(for: message)

        let envelope = ExtensionSignatureEnvelope(
            keyID: trimmedKeyID,
            pluginID: manifest.plugin.id,
            version: manifest.plugin.version,
            manifestSHA256: manifestSHA256,
            executableSHA256: manifest.executableSHA256,
            signatureBase64: signature.base64EncodedString()
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting     = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(envelope)
        try data.write(to: bundleURL.appending(path: ExtensionSignatureEnvelope.fileName), options: .atomic)

        return envelope

    }

}

/// Verified result of inspecting a cryptographically signed `.machooext` bundle.
public struct VerifiedSignedBundle: Sendable, Hashable {

    public let manifest: ExtensionBundleManifest
    public let signature: ExtensionSignatureEnvelope

}

/// Verifies `.machooext` bundles against an explicit keyring of trusted Ed25519 publisher public keys.
public enum ExtensionBundleVerifier {

    /// Validates bundle integrity (`extension.json` + SHA-256 + symlink checks) AND verifies `signature.json`
    /// against `trustedPublicKeys[keyID]` (base64 raw Ed25519 public key).
    public static func verifySignedBundle(
        at bundleURL: URL,
        trustedPublicKeys: [String: String]
    ) throws -> VerifiedSignedBundle {

        let manifest    = try ExtensionBundleTool.validateBundle(at: bundleURL)
        let sigURL      = bundleURL.appending(path: ExtensionSignatureEnvelope.fileName)
        let manifestURL = bundleURL.appending(path: ExtensionBundleTool.manifestFileName)

        let values = try sigURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true,
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= 16_384
        else {

            throw MacHooError.invalidManifest(reason: "Missing, oversized, or non-regular signature.json in bundle.")

        }

        let sigData = try Data(contentsOf: sigURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope = try decoder.decode(ExtensionSignatureEnvelope.self, from: sigData)

        guard envelope.algorithm == ExtensionSignatureEnvelope.algorithm else {

            throw MacHooError.invalidManifest(reason: "Unsupported signature algorithm '\(envelope.algorithm)'.")

        }
        guard let publicKeyBase64 = trustedPublicKeys[envelope.keyID],
              let publicKeyData = Data(base64Encoded: publicKeyBase64)
        else {

            throw MacHooError.invalidManifest(reason: "Untrusted publisher keyID '\(envelope.keyID)'.")

        }
        guard envelope.pluginID == manifest.plugin.id,
              envelope.version == manifest.plugin.version,
              envelope.executableSHA256 == manifest.executableSHA256
        else {

            throw MacHooError.invalidManifest(reason: "Signature envelope does not match bundle manifest.")

        }

        let actualManifestSHA = try ExtensionBundleTool.sha256Hex(of: manifestURL)
        guard actualManifestSHA == envelope.manifestSHA256 else {

            throw MacHooError.invalidManifest(reason: "Manifest SHA-256 mismatch against signature.json.")

        }

        guard let sigBytes = Data(base64Encoded: envelope.signatureBase64) else {

            throw MacHooError.invalidManifest(reason: "Malformed base64 signature in signature.json.")

        }

        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        let payload   = ExtensionSignatureEnvelope.canonicalPayload(
            pluginID: manifest.plugin.id,
            version: manifest.plugin.version,
            manifestSHA256: actualManifestSHA,
            executableSHA256: manifest.executableSHA256
        )

        guard publicKey.isValidSignature(sigBytes, for: payload) else {

            throw MacHooError.invalidManifest(reason: "Ed25519 signature verification failed for '\(manifest.plugin.id)'.")

        }

        return VerifiedSignedBundle(manifest: manifest, signature: envelope)

    }

}
