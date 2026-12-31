import CryptoKit
import Foundation

// MARK: - Signature Envelope

/// Represents the cryptographic Ed25519 signature envelope stored at `<Bundle>.machooext/signature.json`.
public struct ExtensionSignatureEnvelope: Sendable, Hashable, Codable {

    // MARK: - Constants

    /// Canonical filename of the detached signature envelope inside a `.machooext` bundle.
    public static let fileName  = "signature.json"

    /// Wire identifier for the supported Ed25519 signature scheme (`"ed25519"`).
    public static let algorithm = "ed25519"

    // MARK: - Properties

    /// Cryptographic signature algorithm identifier; must equal `ExtensionSignatureEnvelope.algorithm`.
    public let algorithm: String

    /// Publisher key identifier used to select the verifying public key from a trusted keyring.
    public let keyID: String

    /// Reverse-DNS identifier of the signed plugin.
    public let pluginID: String

    /// Semantic version string bound to this signature.
    public let version: String

    /// Lowercase hexadecimal SHA-256 digest of the bundle's `extension.json` manifest.
    public let manifestSHA256: String

    /// Lowercase hexadecimal SHA-256 digest of the bundle's plugin executable.
    public let executableSHA256: String

    /// Base64-encoded Ed25519 signature over `canonicalPayload(pluginID:version:manifestSHA256:executableSHA256:)`.
    public let signatureBase64: String

    /// UTC timestamp recording when the envelope was created.
    public let signedAt: Date

    // MARK: - Initialization

    /// Creates a signature envelope binding manifest and executable digests to a publisher signature.
    ///
    /// - Parameters:
    ///   - algorithm: Signature algorithm identifier. Defaults to `ExtensionSignatureEnvelope.algorithm`.
    ///   - keyID: Identifier of the publisher signing key.
    ///   - pluginID: Reverse-DNS identifier of the signed plugin.
    ///   - version: Semantic version string of the signed release.
    ///   - manifestSHA256: SHA-256 hex digest of `extension.json` (normalized to lowercase).
    ///   - executableSHA256: SHA-256 hex digest of the plugin binary (normalized to lowercase).
    ///   - signatureBase64: Base64-encoded raw Ed25519 signature bytes.
    ///   - signedAt: Signing timestamp. Defaults to the current date.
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

    // MARK: - Canonical Payload

    /// Builds the domain-separated UTF-8 byte payload signed and verified by Ed25519.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS plugin identifier.
    ///   - version: Semantic version string.
    ///   - manifestSHA256: Hex-encoded SHA-256 digest of `extension.json`.
    ///   - executableSHA256: Hex-encoded SHA-256 digest of the plugin executable.
    ///
    /// - Returns: Deterministic UTF-8 bytes formatted as `machooext:v1:<pluginID>:<version>:<manifestSHA256>:<executableSHA256>`.
    public static func canonicalPayload(
        pluginID: String,
        version: String,
        manifestSHA256: String,
        executableSHA256: String
    ) -> Data {

        // HERE BE DRAGONS: Never alter the "machooext:v1:" prefix or delimiter layout without bumping the
        // format version. Domain separation prevents cross-protocol replay if a publisher reuses a key,
        // and validated pluginID/version/hex inputs cannot contain ":" to smuggle ambiguous field splits.
        let text = "machooext:v1:\(pluginID):\(version):\(manifestSHA256.lowercased()):\(executableSHA256.lowercased())"
        return Data(text.utf8)

    }

}

// MARK: - Publisher Keypair

/// Holds a freshly generated Ed25519 publisher keypair encoded as raw base64 strings for CLI and CI workflows.
public struct ExtensionPublisherKeyPair: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Human-meaningful identifier labeling this signing key (`1...64` characters).
    public let keyID: String

    /// Base64-encoded 32-byte raw Ed25519 public key suitable for distribution in a trusted keyring.
    public let publicKeyBase64: String

    /// Base64-encoded 32-byte raw Ed25519 private signing key; handle as a secret credential.
    public let privateKeyBase64: String

    // MARK: - Initialization

    /// Creates a publisher keypair record from pre-encoded base64 key material.
    ///
    /// - Parameters:
    ///   - keyID: Identifier naming the publisher key.
    ///   - publicKeyBase64: Base64-encoded raw Ed25519 public key.
    ///   - privateKeyBase64: Base64-encoded raw Ed25519 private key.
    public init(keyID: String, publicKeyBase64: String, privateKeyBase64: String) {

        self.keyID            = keyID
        self.publicKeyBase64  = publicKeyBase64
        self.privateKeyBase64 = privateKeyBase64

    }

    // MARK: - Key Generation

    /// Generates a new cryptographically random Ed25519 publisher keypair.
    ///
    /// - Parameter keyID: Non-empty key identifier up to `64` characters after trimming whitespace.
    ///
    /// - Returns: A newly generated `ExtensionPublisherKeyPair`.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` if `keyID` is empty or exceeds `64` characters.
    public static func generate(keyID: String) throws -> ExtensionPublisherKeyPair {

        let trimmed = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else {

            throw MacHooError.invalidManifest(reason: "Publisher keyID must be 1...64 characters.")

        }
        // WARNING: Swift Strings are immutable ARC-managed heap allocations that cannot be zeroed on deinit.
        // Intended strictly for short-lived CLI/CI keygen serialization, never long-lived host process memory.
        let privateKey = Curve25519.Signing.PrivateKey()
        return ExtensionPublisherKeyPair(
            keyID: trimmed,
            publicKeyBase64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            privateKeyBase64: privateKey.rawRepresentation.base64EncodedString()
        )

    }

}

// MARK: - Bundle Signer

/// Signs validated `.machooext` extension bundles with CryptoKit Ed25519 and writes `signature.json` atomically.
public enum ExtensionBundleSigner {

    /// Validates a `.machooext` bundle, signs its manifest and executable digests, and writes `signature.json` atomically.
    ///
    /// - Parameters:
    ///   - bundleURL: Filesystem URL of the `.machooext` bundle directory to sign.
    ///   - privateKeyBase64: Base64-encoded 32-byte raw Ed25519 private key.
    ///   - keyID: Publisher key identifier embedded in the resulting `ExtensionSignatureEnvelope`.
    ///
    /// - Returns: The signed `ExtensionSignatureEnvelope` written to disk.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` or CryptoKit/Foundation I/O errors if validation,
    ///   key decoding, signing, or atomic file replacement fails.
    public static func signBundle(
        at bundleURL: URL,
        privateKeyBase64: String,
        keyID: String
    ) throws -> ExtensionSignatureEnvelope {

        let trimmedKeyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyID.isEmpty, trimmedKeyID.count <= 64 else {

            throw MacHooError.invalidManifest(reason: "Publisher keyID must be 1...64 characters.")

        }
        // Validate the entire bundle before hashing/signing so we never bless a broken manifest or symlink trap.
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
        // Atomic write (temp file + rename) ensures concurrent verifiers never read a half-flushed signature.json.
        try data.write(to: bundleURL.appending(path: ExtensionSignatureEnvelope.fileName), options: .atomic)

        return envelope

    }

}

// MARK: - Verified Bundle

/// Pairs the validated bundle manifest and verified signature envelope returned by `ExtensionBundleVerifier`.
public struct VerifiedSignedBundle: Sendable, Hashable {

    /// Validated extension manifest decoded from `extension.json`.
    public let manifest: ExtensionBundleManifest

    /// Cryptographically verified signature envelope decoded from `signature.json`.
    public let signature: ExtensionSignatureEnvelope

}

// MARK: - Bundle Verifier

/// Verifies `.machooext` bundles against an explicit keyring of trusted Ed25519 publisher public keys.
public enum ExtensionBundleVerifier {

    /// Validates bundle integrity (`extension.json`, executable SHA-256, and symlink rules) and verifies
    /// `signature.json` against `trustedPublicKeys`.
    ///
    /// - Parameters:
    ///   - bundleURL: Filesystem URL of the `.machooext` bundle directory to verify.
    ///   - trustedPublicKeys: Caller-trusted map from publisher `keyID` to base64-encoded raw Ed25519 public key.
    ///
    /// - Returns: A `VerifiedSignedBundle` containing the validated manifest and verified signature envelope.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` or CryptoKit/Foundation I/O errors if bundle
    ///   integrity checks fail, the signing key is untrusted, digests mismatch, or signature verification fails.
    public static func verifySignedBundle(
        at bundleURL: URL,
        trustedPublicKeys: [String: String]
    ) throws -> VerifiedSignedBundle {

        let manifest    = try ExtensionBundleTool.validateBundle(at: bundleURL)
        let sigURL      = bundleURL.appending(path: ExtensionSignatureEnvelope.fileName)
        let manifestURL = bundleURL.appending(path: ExtensionBundleTool.manifestFileName)

        // SAFETY: Stat before reading to block symlink escapes, blocking FIFOs/sockets, and multi-gigabyte
        // OOM bombs disguised as signature.json. Callers must still stage bundles in an owner-private
        // directory—POSIX resourceValues-then-open inherently carries a local TOCTOU window in shared dirs.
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

        // Hard-pin algorithm equality; zero algorithm agility means zero downgrade surface.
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

        // Re-hash extension.json from disk and verify Ed25519 against the freshly computed digest + manifest
        // fields—never trust self-reported envelope hashes alone.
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
