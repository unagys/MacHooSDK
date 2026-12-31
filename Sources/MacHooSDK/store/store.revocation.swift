import CryptoKit
import Foundation

// MARK: - Revocation Entries

/// Records a compromised or retired publisher signing key that hosts must refuse immediately.
public struct RevokedKeyEntry: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Publisher key identifier revoked across all bundles and catalogs.
    public let keyID: String

    /// Human-readable reason explaining the revocation.
    public let reason: String

    /// Timestamp when the key was revoked.
    public let revokedAt: Date

    // MARK: - Lifecycle

    /// Creates a revoked publisher key entry.
    ///
    /// - Parameters:
    ///   - keyID: Compromised or retired signing key identifier.
    ///   - reason: Short explanation recorded in audit logs.
    ///   - revokedAt: Effective revocation timestamp; defaults to the current date.
    public init(keyID: String, reason: String, revokedAt: Date = Date()) {

        self.keyID     = keyID
        self.reason    = reason
        self.revokedAt = revokedAt

    }

}

/// Records a specific extension release (or entire plugin ID) blocked from installation and execution.
public struct RevokedPluginEntry: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS plugin identifier targeted by this revocation.
    public let pluginID: String

    /// Optional semantic version revoked; `nil` revokes every version of `pluginID`.
    public let version: String?

    /// Human-readable explanation for why the release was revoked.
    public let reason: String

    /// Timestamp when the revocation was issued.
    public let revokedAt: Date

    // MARK: - Lifecycle

    /// Creates a revoked plugin entry.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS plugin identifier.
    ///   - version: Specific revoked version, or `nil` to block all versions.
    ///   - reason: Explanation surfaced in audit logs and store UI.
    ///   - revokedAt: Revocation timestamp; defaults to the current date.
    public init(pluginID: String, version: String? = nil, reason: String, revokedAt: Date = Date()) {

        self.pluginID  = pluginID
        self.version   = version
        self.reason    = reason
        self.revokedAt = revokedAt

    }

}

// MARK: - Signed Key & Extension Revocation List (CRL)

/// Represents a cryptographically signed Certificate/Key Revocation List checked before installing or loading bundles.
///
/// Hosts verify `ed25519Signature` over the canonical payload digest against a pinned root public key before
/// honoring or caching any revocation list received over the network.
public struct ExtensionRevocationList: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Schema version number (`1`).
    public let schemaVersion: Int

    /// Monotonically increasing sequence number preventing rollback to an older revocation list.
    public let sequence: UInt64

    /// Timestamp when this list was signed by the root authority.
    public let issuedAt: Date

    /// Identifier of the pinned root authority key used to sign this CRL.
    public let authorityKeyID: String

    /// Publisher signing keys that must be rejected.
    public let revokedKeys: [RevokedKeyEntry]

    /// Plugin identifiers or exact plugin versions that must be rejected.
    public let revokedPlugins: [RevokedPluginEntry]

    /// Base64-encoded 64-byte Ed25519 signature over `canonicalSigningData()`.
    public let ed25519Signature: String

    // MARK: - Lifecycle

    /// Creates a revocation list payload.
    ///
    /// - Parameters:
    ///   - schemaVersion: CRL schema version; defaults to `1`.
    ///   - sequence: Monotonic anti-rollback sequence number.
    ///   - issuedAt: Issuance timestamp; defaults to the current date.
    ///   - authorityKeyID: Root authority key identifier.
    ///   - revokedKeys: Revoked publisher keys.
    ///   - revokedPlugins: Revoked plugins or specific plugin versions.
    ///   - ed25519Signature: Base64-encoded Ed25519 signature authenticating the list.
    public init(
        schemaVersion: Int = 1,
        sequence: UInt64,
        issuedAt: Date = Date(),
        authorityKeyID: String,
        revokedKeys: [RevokedKeyEntry] = [],
        revokedPlugins: [RevokedPluginEntry] = [],
        ed25519Signature: String
    ) {

        self.schemaVersion    = schemaVersion
        self.sequence         = sequence
        self.issuedAt         = issuedAt
        self.authorityKeyID   = authorityKeyID
        self.revokedKeys      = revokedKeys
        self.revokedPlugins   = revokedPlugins
        self.ed25519Signature = ed25519Signature

    }

    // MARK: - Signing & Verification

    /// Signs a new `ExtensionRevocationList` using `authorityKeyPair`.
    ///
    /// - Parameters:
    ///   - sequence: Monotonic CRL sequence number.
    ///   - issuedAt: Issuance timestamp (truncated to whole seconds for ISO-8601 determinism).
    ///   - revokedKeys: Revoked publisher key entries.
    ///   - revokedPlugins: Revoked plugin entries.
    ///   - authorityKeyPair: Root authority Ed25519 key pair.
    ///
    /// - Returns: A signed `ExtensionRevocationList`.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` if signing fails.
    public static func sign(
        sequence: UInt64,
        issuedAt: Date = Date(),
        revokedKeys: [RevokedKeyEntry] = [],
        revokedPlugins: [RevokedPluginEntry] = [],
        using authorityKeyPair: ExtensionPublisherKeyPair
    ) throws(MacHooError) -> ExtensionRevocationList {

        // Truncate sub-second precision so ISO-8601 JSON round-trips preserve byte-identical signing material.
        let wholeSecondDate = Date(timeIntervalSince1970: floor(issuedAt.timeIntervalSince1970))
        let canonical = canonicalSigningBytes(
            schemaVersion: 1,
            sequence: sequence,
            issuedAt: wholeSecondDate,
            authorityKeyID: authorityKeyPair.keyID,
            revokedKeys: revokedKeys,
            revokedPlugins: revokedPlugins
        )

        let privateKey: Curve25519.Signing.PrivateKey
        do {

            guard let rawPrivate = Data(base64Encoded: authorityKeyPair.privateKeyBase64) else {

                throw MacHooError.invalidManifest(reason: "Authority private key is not valid base64.")

            }
            privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: rawPrivate)
            let sig = try privateKey.signature(for: canonical)
            return ExtensionRevocationList(
                schemaVersion: 1,
                sequence: sequence,
                issuedAt: wholeSecondDate,
                authorityKeyID: authorityKeyPair.keyID,
                revokedKeys: revokedKeys,
                revokedPlugins: revokedPlugins,
                ed25519Signature: sig.base64EncodedString()
            )

        } catch let error as MacHooError {

            throw error

        } catch {

            throw .invalidManifest(reason: "Failed to sign revocation list: \(error.localizedDescription)")

        }

    }

    /// Verifies the Ed25519 signature against `trustedAuthorityPublicKeys` and checks anti-rollback `minimumSequence`.
    ///
    /// - Parameters:
    ///   - trustedAuthorityPublicKeys: Out-of-band pinned root authority public keys (`keyID` -> base64 raw 32-byte key).
    ///   - minimumSequence: Last accepted sequence number; lists with `sequence < minimumSequence` are rejected.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` if signature verification or sequence checks fail.
    public func verify(
        trustedAuthorityPublicKeys: [String: String],
        minimumSequence: UInt64 = 0
    ) throws(MacHooError) {

        guard schemaVersion == 1 else {

            throw .invalidManifest(reason: "Unsupported revocation list schemaVersion \(schemaVersion).")

        }
        guard sequence >= minimumSequence else {

            throw .invalidManifest(reason: "Revocation list sequence \(sequence) is older than minimum \(minimumSequence).")

        }
        guard let pubBase64 = trustedAuthorityPublicKeys[authorityKeyID],
              let pubData = Data(base64Encoded: pubBase64),
              let sigData = Data(base64Encoded: ed25519Signature),
              sigData.count == 64
        else {

            throw .invalidManifest(reason: "Untrusted authority key '\(authorityKeyID)' or malformed CRL signature.")

        }

        let canonical = Self.canonicalSigningBytes(
            schemaVersion: schemaVersion,
            sequence: sequence,
            issuedAt: issuedAt,
            authorityKeyID: authorityKeyID,
            revokedKeys: revokedKeys,
            revokedPlugins: revokedPlugins
        )

        do {

            let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: pubData)
            guard publicKey.isValidSignature(sigData, for: canonical) else {

                throw MacHooError.invalidManifest(reason: "Revocation list Ed25519 signature verification failed.")

            }

        } catch let error as MacHooError {

            throw error

        } catch {

            throw .invalidManifest(reason: "Invalid Ed25519 authority public key: \(error.localizedDescription)")

        }

    }

    // MARK: - Queries

    /// Evaluates whether `keyID`, `pluginID`, or `(pluginID, version)` is blocked by this revocation list.
    ///
    /// - Parameters:
    ///   - keyID: Publisher signing key identifier.
    ///   - pluginID: Reverse-DNS plugin identifier.
    ///   - version: Semantic version of the candidate release.
    ///
    /// - Returns: The revocation reason string when blocked, or `nil` if clean.
    public func revocationReason(
        keyID: String,
        pluginID: String,
        version: String
    ) -> String? {

        if let entry = revokedKeys.first(where: { $0.keyID == keyID }) {

            return "Publisher key '\(keyID)' revoked: \(entry.reason)"

        }
        if let entry = revokedPlugins.first(where: {
            $0.pluginID == pluginID && ($0.version == nil || $0.version == version)
        }) {

            return "Extension '\(pluginID)' (\(version)) revoked: \(entry.reason)"

        }
        return nil

    }

    // MARK: - Private Helpers

    private static func canonicalSigningBytes(
        schemaVersion: Int,
        sequence: UInt64,
        issuedAt: Date,
        authorityKeyID: String,
        revokedKeys: [RevokedKeyEntry],
        revokedPlugins: [RevokedPluginEntry]
    ) -> Data {

        // SAFETY: Canonical length-prefixed framing prevents ambiguity across arbitrary reason strings.
        var buffer = Data("machoo.crl.v1".utf8)

        func appendField(_ string: String) {

            let bytes  = Data(string.utf8)
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { buffer.append(contentsOf: $0) }
            buffer.append(bytes)

        }

        appendField(String(schemaVersion))
        appendField(String(sequence))
        appendField(String(Int64(floor(issuedAt.timeIntervalSince1970))))
        appendField(authorityKeyID)

        let sortedKeys = revokedKeys.sorted { ($0.keyID, $0.reason) < ($1.keyID, $1.reason) }
        appendField(String(sortedKeys.count))
        for entry in sortedKeys {

            appendField(entry.keyID)
            appendField(entry.reason)
            appendField(String(Int64(floor(entry.revokedAt.timeIntervalSince1970))))

        }

        let sortedPlugins = revokedPlugins.sorted {
            ($0.pluginID, $0.version ?? "", $0.reason) < ($1.pluginID, $1.version ?? "", $1.reason)
        }
        appendField(String(sortedPlugins.count))
        for entry in sortedPlugins {

            appendField(entry.pluginID)
            appendField(entry.version == nil ? "0" : "1")
            appendField(entry.version ?? "")
            appendField(entry.reason)
            appendField(String(Int64(floor(entry.revokedAt.timeIntervalSince1970))))

        }

        return buffer

    }

}
