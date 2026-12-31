import CryptoKit
import Foundation

// MARK: - Storage Limits

/// Defines bounded key, value, entry count, payload, and file size limits enforced by `FilePluginStorage`.
///
/// Every bound is checked before reading untrusted bytes from disk and before committing staged mutations,
/// preventing unbounded memory growth or oversized on-disk files.
public struct FilePluginStorageLimits: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Maximum UTF-8 byte length permitted for a single storage key.
    public let maxKeyBytes: Int

    /// Maximum raw byte length permitted for a single stored value.
    public let maxValueBytes: Int

    /// Maximum number of entries permitted inside a single plugin namespace.
    public let maxKeyCount: Int

    /// Maximum combined UTF-8 key and raw value byte count across all entries in the namespace.
    public let maxTotalPayloadBytes: Int

    /// Maximum serialized on-disk store file size in bytes checked before reading or writing.
    public let maxFileBytes: Int

    // MARK: - Presets

    /// Provides conservative production bounds suitable for per-extension settings and structured state.
    public static let `default` = FilePluginStorageLimits()

    // MARK: - Initialization

    /// Creates a storage bounds configuration.
    ///
    /// - Parameters:
    ///   - maxKeyBytes: Maximum UTF-8 byte length for a single key; defaults to `256`.
    ///   - maxValueBytes: Maximum raw byte length for a single value; defaults to `262_144` (256 KiB).
    ///   - maxKeyCount: Maximum entry count in a namespace; defaults to `1_024`.
    ///   - maxTotalPayloadBytes: Maximum combined raw key and value bytes; defaults to `2_097_152` (2 MiB).
    ///   - maxFileBytes: Maximum on-disk store file size in bytes; defaults to `4_194_304` (4 MiB).
    public init(
        maxKeyBytes: Int = 256,
        maxValueBytes: Int = 262_144,
        maxKeyCount: Int = 1_024,
        maxTotalPayloadBytes: Int = 2_097_152,
        maxFileBytes: Int = 4_194_304
    ) {

        self.maxKeyBytes          = maxKeyBytes
        self.maxValueBytes        = maxValueBytes
        self.maxKeyCount          = maxKeyCount
        self.maxTotalPayloadBytes = maxTotalPayloadBytes
        self.maxFileBytes         = maxFileBytes

    }

    // MARK: - Validation

    /// Validates that every bound is strictly positive and mutually consistent.
    ///
    /// - Throws: `FilePluginStorageError.invalidLimits` when any bound is non-positive or inconsistent.
    public func validate() throws(FilePluginStorageError) {

        guard maxKeyBytes > 0, maxKeyBytes <= 4_096 else {

            throw .invalidLimits(reason: "maxKeyBytes must be within 1...4096.")

        }
        guard maxValueBytes > 0 else {

            throw .invalidLimits(reason: "maxValueBytes must be positive.")

        }
        guard maxKeyCount > 0 else {

            throw .invalidLimits(reason: "maxKeyCount must be positive.")

        }
        guard maxTotalPayloadBytes >= maxValueBytes else {

            throw .invalidLimits(reason: "maxTotalPayloadBytes must be at least maxValueBytes.")

        }
        guard maxFileBytes >= maxTotalPayloadBytes, maxFileBytes <= 67_108_864 else {

            throw .invalidLimits(
                reason: "maxFileBytes must be at least maxTotalPayloadBytes and at most 64 MiB."
            )

        }

    }

}

// MARK: - Persistence Errors

/// Represents structured errors thrown by `FilePluginStorage`, transactions, migrations, and backup operations.
public enum FilePluginStorageError: Error, Sendable, Hashable, LocalizedError {

    // MARK: - Namespace & Directory Cases

    /// Indicates that the supplied plugin identifier failed strict reverse-DNS namespace validation.
    case invalidNamespace(pluginID: String, reason: String)

    /// Indicates that an on-disk store or backup payload belongs to a different plugin namespace.
    case namespaceMismatch(expected: String, found: String)

    /// Indicates that the supplied storage directory URL is invalid, non-local, or not a directory.
    case invalidDirectory(reason: String)

    /// Indicates that a directory, store file, or lock file resolved to a symbolic link.
    case symlinkNotAllowed(path: String)

    /// Indicates that the supplied `FilePluginStorageLimits` configuration is invalid.
    case invalidLimits(reason: String)

    // MARK: - Key & Size Bound Cases

    /// Indicates that a storage key contains forbidden control characters or violates key syntax.
    case invalidKey(key: String, reason: String)

    /// Indicates that a storage key exceeds `FilePluginStorageLimits.maxKeyBytes`.
    case keySizeLimitExceeded(key: String, actualBytes: Int, limitBytes: Int)

    /// Indicates that a value payload exceeds `FilePluginStorageLimits.maxValueBytes`.
    case valueSizeLimitExceeded(key: String, actualBytes: Int, limitBytes: Int)

    /// Indicates that the store would exceed `FilePluginStorageLimits.maxKeyCount`.
    case keyCountLimitExceeded(actualCount: Int, limitCount: Int)

    /// Indicates that the combined key and value bytes would exceed `FilePluginStorageLimits.maxTotalPayloadBytes`.
    case totalPayloadLimitExceeded(actualBytes: Int, limitBytes: Int)

    /// Indicates that the on-disk or serialized store file exceeds `FilePluginStorageLimits.maxFileBytes`.
    case fileSizeLimitExceeded(actualBytes: Int, limitBytes: Int)

    // MARK: - Integrity & Version Cases

    /// Indicates that the persisted store failed structural, Base64, or SHA-256 integrity verification.
    case corruptedStore(reason: String)

    /// Indicates that the on-disk store uses a persistence format version unsupported by this SDK.
    case unsupportedFormatVersion(found: Int, supported: Int)

    /// Indicates that the on-disk store has a higher schema version than the caller's migration plan supports.
    case unsupportedSchemaVersion(found: Int, maxSupported: Int)

    /// Indicates that a supplied migration plan has non-positive, duplicate, or non-ascending target versions.
    case invalidMigrationPlan(reason: String)

    // MARK: - Backup & Restore Cases

    /// Indicates that a `PluginBackupSchema` declares invalid or conflicting preference keys.
    case invalidBackupSchema(reason: String)

    /// Indicates that a backup payload failed format, namespace, or SHA-256 checksum verification.
    case corruptedBackup(reason: String)

    /// The export and destination use different preference schemas.
    case backupSchemaMismatch(expected: Int, found: Int)

    /// Indicates that a backed-up value failed type validation for its declared `PluginBackupSchema` category.
    case backupValueTypeMismatch(key: String, expectedType: String)

    // MARK: - Locking & I/O Cases

    /// Indicates that acquiring or opening the cross-process storage lock failed.
    case lockFailed(reason: String)

    /// Indicates that an underlying filesystem operation failed.
    case ioFailure(operation: String, underlyingDescription: String)

    // MARK: - LocalizedError

    /// Returns a diagnostic description of the persistence error.
    public var errorDescription: String? {

        switch self {
        case .invalidNamespace(let pluginID, let reason):
            return "Invalid storage namespace '\(pluginID)': \(reason)"
        case .namespaceMismatch(let expected, let found):
            return "Storage namespace mismatch: expected '\(expected)', found '\(found)'."
        case .invalidDirectory(let reason):
            return "Invalid storage directory: \(reason)"
        case .symlinkNotAllowed(let path):
            return "Symbolic links are not permitted in plugin storage path '\(path)'."
        case .invalidLimits(let reason):
            return "Invalid storage limits: \(reason)"
        case .invalidKey(let key, let reason):
            return "Invalid storage key '\(key)': \(reason)"
        case .keySizeLimitExceeded(let key, let actualBytes, let limitBytes):
            return "Storage key '\(key)' is \(actualBytes) bytes, exceeding limit of \(limitBytes) bytes."
        case .valueSizeLimitExceeded(let key, let actualBytes, let limitBytes):
            return "Value for key '\(key)' is \(actualBytes) bytes, exceeding limit of \(limitBytes) bytes."
        case .keyCountLimitExceeded(let actualCount, let limitCount):
            return "Storage entry count \(actualCount) exceeds limit of \(limitCount) keys."
        case .totalPayloadLimitExceeded(let actualBytes, let limitBytes):
            return "Combined storage payload is \(actualBytes) bytes, exceeding limit of \(limitBytes) bytes."
        case .fileSizeLimitExceeded(let actualBytes, let limitBytes):
            return "Serialized store size is \(actualBytes) bytes, exceeding limit of \(limitBytes) bytes."
        case .corruptedStore(let reason):
            return "Persisted plugin store is corrupted: \(reason)"
        case .unsupportedFormatVersion(let found, let supported):
            return "Unsupported store format version \(found); supported version is \(supported)."
        case .unsupportedSchemaVersion(let found, let maxSupported):
            return "Store schema version \(found) is newer than maximum supported version \(maxSupported)."
        case .invalidMigrationPlan(let reason):
            return "Invalid migration plan: \(reason)"
        case .invalidBackupSchema(let reason):
            return "Invalid backup schema: \(reason)"
        case .corruptedBackup(let reason):
            return "Backup payload failed integrity verification: \(reason)"
        case .backupSchemaMismatch(let expected, let found):
            return "Backup schema \(found) must be migrated to the destination schema \(expected) before restore."
        case .backupValueTypeMismatch(let key, let expectedType):
            return "Backup value for key '\(key)' did not match expected type \(expectedType)."
        case .lockFailed(let reason):
            return "Failed to acquire storage lock: \(reason)"
        case .ioFailure(let operation, let underlyingDescription):
            return "Storage I/O failure during \(operation): \(underlyingDescription)"
        }

    }

}

// MARK: - Storage Status & Read Snapshot

/// Summarizes verified metadata for a `FilePluginStorage` instance on disk.
public struct FilePluginStorageStatus: Sendable, Hashable {

    /// Identifies the owning plugin namespace.
    public let pluginID: String

    /// Indicates whether a committed store file currently exists on disk.
    public let existsOnDisk: Bool

    /// Reports the persistence envelope format version.
    public let formatVersion: Int

    /// Reports the committed extension schema version (`0` before any migration runs).
    public let schemaVersion: Int

    /// Reports the monotonically increasing committed write revision (`0` when unwritten).
    public let revision: UInt64

    /// Reports the number of keys currently persisted in the namespace.
    public let keyCount: Int

    /// Reports the combined UTF-8 key bytes and raw value bytes across all persisted entries.
    public let totalPayloadBytes: Int

    /// Reports the current on-disk store size in bytes (`0` when unwritten).
    public let fileBytes: Int

    /// Creates a storage status summary.
    public init(
        pluginID: String,
        existsOnDisk: Bool,
        formatVersion: Int,
        schemaVersion: Int,
        revision: UInt64,
        keyCount: Int,
        totalPayloadBytes: Int,
        fileBytes: Int
    ) {

        self.pluginID          = pluginID
        self.existsOnDisk      = existsOnDisk
        self.formatVersion     = formatVersion
        self.schemaVersion     = schemaVersion
        self.revision          = revision
        self.keyCount          = keyCount
        self.totalPayloadBytes = totalPayloadBytes
        self.fileBytes         = fileBytes

    }

}

/// Represents a consistent, immutable point-in-time snapshot exposed inside `FilePluginStorage.readTransaction(_:)`.
public struct FilePluginStorageSnapshot: Sendable, Hashable {

    // MARK: - Properties

    /// Identifies the owning plugin namespace.
    public let pluginID: String

    /// Reports the committed extension schema version for this snapshot.
    public let schemaVersion: Int

    /// Reports the committed revision counter for this snapshot.
    public let revision: UInt64

    private let entries: [String: Data]
    private let limits: FilePluginStorageLimits

    // MARK: - Initialization

    internal init(
        pluginID: String,
        schemaVersion: Int,
        revision: UInt64,
        entries: [String: Data],
        limits: FilePluginStorageLimits
    ) {

        self.pluginID      = pluginID
        self.schemaVersion = schemaVersion
        self.revision      = revision
        self.entries       = entries
        self.limits        = limits

    }

    // MARK: - Read API

    /// Returns the raw bytes stored under `key`, or `nil` if absent.
    ///
    /// - Parameter key: Namespace-local storage key to read.
    /// - Returns: Stored bytes for `key`, or `nil` when unset.
    /// - Throws: `MacHooError.invalidStorageKey` or `FilePluginStorageError` when `key` violates syntax or size bounds.
    public func data(forKey key: String) throws -> Data? {

        try PersistenceValidation.validateKey(key, limits: limits)
        return entries[key]

    }

    /// Checks whether a value exists under `key` in this snapshot.
    ///
    /// - Parameter key: Namespace-local storage key to inspect.
    /// - Returns: `true` if a value is stored under `key`; otherwise `false`.
    /// - Throws: `MacHooError.invalidStorageKey` or `FilePluginStorageError` when `key` violates syntax or size bounds.
    public func contains(key: String) throws -> Bool {

        try data(forKey: key) != nil

    }

    /// Returns all keys present in this snapshot.
    ///
    /// - Returns: Set of namespace-local storage keys.
    public func allKeys() -> Set<String> {

        Set(entries.keys)

    }

    /// Decodes a stored `Decodable` value under `key` using legacy JSON decoding, or returns `nil` if absent.
    ///
    /// - Parameters:
    ///   - key: Namespace-local storage key to decode.
    ///   - type: Expected `Decodable` type; inferred from context when omitted.
    /// - Returns: Decoded value, or `nil` when `key` is unset.
    /// - Throws: Key validation error or `MacHooError.storageCodingFailed` if decoding fails.
    public func value<Value: Decodable>(
        forKey key: String,
        as type: Value.Type = Value.self
    ) throws -> Value? {

        guard let raw = try data(forKey: key) else { return nil }
        return try PersistenceValidation.decodeLegacyJSON(Value.self, from: raw, key: key)

    }

    /// Decodes a stored value under `key`, returning `defaultValue` when the key is unset.
    ///
    /// - Parameters:
    ///   - key: Namespace-local storage key to decode.
    ///   - defaultValue: Fallback value returned when `key` is absent.
    /// - Returns: Decoded value, or `defaultValue` when unset.
    /// - Throws: Key validation error or `MacHooError.storageCodingFailed` if decoding fails.
    public func value<Value: Decodable>(
        forKey key: String,
        default defaultValue: Value
    ) throws -> Value {

        try value(forKey: key, as: Value.self) ?? defaultValue

    }

}

// MARK: - Mutable Transaction

/// Stages bounded read-modify-write mutations inside an exclusive `FilePluginStorage.transaction(_:)` or migration.
///
/// Mutations remain strictly in memory until the enclosing transaction completes without error and commits
/// atomically to disk. Throwing any error discards all staged mutations with zero partial disk writes.
public struct FilePluginStorageTransaction: Sendable {

    // MARK: - Properties

    /// Identifies the owning plugin namespace.
    public let pluginID: String

    /// Reports the schema version visible to this transaction (advanced automatically between migration steps).
    public internal(set) var schemaVersion: Int

    /// Reports the committed revision counter this transaction started from.
    public let revision: UInt64

    internal private(set) var entries: [String: Data]
    internal private(set) var totalPayloadBytes: Int
    internal private(set) var hasChanges: Bool
    private let limits: FilePluginStorageLimits

    // MARK: - Initialization

    internal init(
        pluginID: String,
        schemaVersion: Int,
        revision: UInt64,
        entries: [String: Data],
        totalPayloadBytes: Int,
        limits: FilePluginStorageLimits
    ) {

        self.pluginID          = pluginID
        self.schemaVersion     = schemaVersion
        self.revision          = revision
        self.entries           = entries
        self.totalPayloadBytes = totalPayloadBytes
        self.hasChanges        = false
        self.limits            = limits

    }

    // MARK: - Raw Byte Operations

    /// Returns the staged raw bytes for `key`, reflecting earlier writes in this transaction.
    ///
    /// - Parameter key: Namespace-local storage key to look up.
    /// - Returns: Staged bytes for `key`, or `nil` when unset.
    /// - Throws: `MacHooError.invalidStorageKey` or `FilePluginStorageError` if `key` violates syntax or size bounds.
    public func data(forKey key: String) throws -> Data? {

        try PersistenceValidation.validateKey(key, limits: limits)
        return entries[key]

    }

    /// Checks whether `key` currently has a staged value in this transaction.
    ///
    /// - Parameter key: Namespace-local storage key to inspect.
    /// - Returns: `true` if a value exists for `key`; otherwise `false`.
    /// - Throws: `MacHooError.invalidStorageKey` or `FilePluginStorageError` if `key` violates syntax or size bounds.
    public func contains(key: String) throws -> Bool {

        try data(forKey: key) != nil

    }

    /// Returns all namespace-local keys currently present in the staged transaction state.
    ///
    /// - Returns: Set of staged storage keys.
    public func allKeys() -> Set<String> {

        Set(entries.keys)

    }

    /// Stages raw bytes under `key`, or stages removal when `data` is `nil`, enforcing all size and count bounds.
    ///
    /// - Parameters:
    ///   - data: Raw bytes to store, or `nil` to remove `key`.
    ///   - key: Non-empty namespace-local storage key.
    /// - Throws: `MacHooError.invalidStorageKey` for blank keys, or `FilePluginStorageError` if any bound is exceeded.
    public mutating func setData(_ data: Data?, forKey key: String) throws {

        try PersistenceValidation.validateKey(key, limits: limits)

        guard let data else {

            try removeValue(forKey: key)
            return

        }

        guard data.count <= limits.maxValueBytes else {

            throw FilePluginStorageError.valueSizeLimitExceeded(
                key: key,
                actualBytes: data.count,
                limitBytes: limits.maxValueBytes
            )

        }

        let existing = entries[key]
        if existing == data {

            return

        }

        let keyBytes = key.utf8.count
        if existing == nil {

            let projectedCount = entries.count + 1
            guard projectedCount <= limits.maxKeyCount else {

                throw FilePluginStorageError.keyCountLimitExceeded(
                    actualCount: projectedCount,
                    limitCount: limits.maxKeyCount
                )

            }

        }

        let previousEntryBytes = existing.map { keyBytes + $0.count } ?? 0
        let newEntryBytes      = keyBytes + data.count
        let (projectedTotal, overflow) = (totalPayloadBytes - previousEntryBytes)
            .addingReportingOverflow(newEntryBytes)

        guard !overflow, projectedTotal <= limits.maxTotalPayloadBytes else {

            throw FilePluginStorageError.totalPayloadLimitExceeded(
                actualBytes: overflow ? Int.max : projectedTotal,
                limitBytes: limits.maxTotalPayloadBytes
            )

        }

        entries[key]      = data
        totalPayloadBytes = projectedTotal
        hasChanges        = true

    }

    /// Stages deletion of `key` from the namespace.
    ///
    /// - Parameter key: Non-empty namespace-local storage key to delete.
    /// - Throws: `MacHooError.invalidStorageKey` or `FilePluginStorageError` if `key` violates syntax or size bounds.
    public mutating func removeValue(forKey key: String) throws {

        try PersistenceValidation.validateKey(key, limits: limits)

        guard let removed = entries.removeValue(forKey: key) else {

            return

        }

        totalPayloadBytes = max(0, totalPayloadBytes - (key.utf8.count + removed.count))
        hasChanges        = true

    }

    /// Stages removal of every entry in this plugin namespace while preserving `schemaVersion`.
    public mutating func removeAll() {

        guard !entries.isEmpty else { return }
        entries.removeAll(keepingCapacity: false)
        totalPayloadBytes = 0
        hasChanges        = true

    }

    // MARK: - Typed Convenience API

    /// Encodes `value` using legacy Foundation JSON encoding and stages it under `key`.
    ///
    /// - Parameters:
    ///   - value: Value to JSON-encode and stage.
    ///   - key: Non-empty namespace-local storage key.
    /// - Throws: Key validation error, `FilePluginStorageError` if bounds are exceeded, or
    ///   `MacHooError.storageCodingFailed` if JSON encoding fails.
    public mutating func set<Value: Encodable>(_ value: Value, forKey key: String) throws {

        try PersistenceValidation.validateKey(key, limits: limits)
        let encoded = try PersistenceValidation.encodeLegacyJSON(value, key: key)
        try setData(encoded, forKey: key)

    }

    /// Decodes a staged `Decodable` value under `key` using legacy Foundation JSON decoding, or returns `nil` if absent.
    ///
    /// - Parameters:
    ///   - key: Non-empty namespace-local storage key.
    ///   - type: Expected `Decodable` type; inferred from context when omitted.
    /// - Returns: Decoded value, or `nil` when unset.
    /// - Throws: Key validation error or `MacHooError.storageCodingFailed` if JSON decoding fails.
    public func value<Value: Decodable>(
        forKey key: String,
        as type: Value.Type = Value.self
    ) throws -> Value? {

        guard let raw = try data(forKey: key) else { return nil }
        return try PersistenceValidation.decodeLegacyJSON(Value.self, from: raw, key: key)

    }

    /// Decodes a staged value under `key`, returning `defaultValue` when the key is unset.
    ///
    /// - Parameters:
    ///   - key: Non-empty namespace-local storage key.
    ///   - defaultValue: Fallback value returned when `key` is absent.
    /// - Returns: Decoded value, or `defaultValue` when unset.
    /// - Throws: Key validation error or `MacHooError.storageCodingFailed` if JSON decoding fails.
    public func value<Value: Decodable>(
        forKey key: String,
        default defaultValue: Value
    ) throws -> Value {

        try value(forKey: key, as: Value.self) ?? defaultValue

    }

    internal mutating func markSchemaVersionChanged(_ newVersion: Int) {

        if newVersion != schemaVersion {

            schemaVersion = newVersion
            hasChanges    = true

        }

    }

}

// MARK: - Versioned Migrations

/// Declares an idempotent schema migration step targeting a strictly positive schema version.
public struct PluginStorageMigration: Sendable {

    /// Target schema version produced once this step completes (must be `>= 1`).
    public let targetVersion: Int

    /// Optional human-readable description used in diagnostics.
    public let summary: String

    /// Mutation closure executed atomically against a staged `FilePluginStorageTransaction`.
    public let migrate: @Sendable (inout FilePluginStorageTransaction) throws -> Void

    /// Creates a versioned storage migration step.
    ///
    /// - Parameters:
    ///   - targetVersion: Strictly positive target schema version (`>= 1`).
    ///   - summary: Optional short summary describing what the migration transforms.
    ///   - migrate: Throwing closure mutating the staged transaction; throwing rolls back the migration batch.
    public init(
        targetVersion: Int,
        summary: String = "",
        migrate: @escaping @Sendable (inout FilePluginStorageTransaction) throws -> Void
    ) {

        self.targetVersion = targetVersion
        self.summary       = summary
        self.migrate       = migrate

    }

}

/// Reports the committed schema version transition after `FilePluginStorage.migrate(using:)` completes.
public struct PluginStorageMigrationReport: Sendable, Hashable {

    /// Committed schema version prior to evaluating the migration plan.
    public let initialVersion: Int

    /// Committed schema version after the migration plan completed.
    public let finalVersion: Int

    /// Strictly ascending list of target versions executed during this call (empty if already up to date).
    public let appliedVersions: [Int]

    /// Indicates whether one or more migration steps executed and committed.
    public var didMigrate: Bool { !appliedVersions.isEmpty }

    /// Creates a migration report.
    public init(initialVersion: Int, finalVersion: Int, appliedVersions: [Int]) {

        self.initialVersion  = initialVersion
        self.finalVersion    = finalVersion
        self.appliedVersions = appliedVersions

    }

}

// MARK: - Schema-Filtered Backup & Restore

/// Controls how `FilePluginStorage.restoreBackup(_:schema:disabledKeys:mode:)` reconciles enabled schema keys.
public enum PluginStorageRestoreMode: String, Sendable, Hashable, Codable {

    /// Writes enabled schema keys present in the backup while leaving all other keys untouched.
    case merge

    /// Replaces all enabled schema keys with the backup's contents (removing enabled schema keys absent
    /// from the backup) while preserving non-schema local keys and explicitly disabled keys.
    case replaceSchemaKeys

}

/// Represents a portable, integrity-checked backup of schema-filtered preferences for one plugin namespace.
public struct PluginStorageBackup: Sendable, Hashable, Codable {

    // MARK: - Constants

    /// Identifies the current backup envelope format version.
    public static let currentFormatVersion = 1

    // MARK: - Properties

    /// Identifies the serialized backup envelope format version.
    public let formatVersion: Int

    /// Identifies the owning plugin namespace in reverse-DNS format.
    public let pluginID: String

    /// Records the store schema version at the time the backup was exported.
    public let schemaVersion: Int

    /// Records when the backup snapshot was produced.
    public let exportedAt: Date

    /// Contains raw encoded bytes for the exported schema-allowed preference keys.
    public let entries: [String: Data]

    /// Holds the lowercase hexadecimal SHA-256 digest covering `formatVersion`, `pluginID`, `schemaVersion`, and `entries`.
    public let checksumSHA256: String

    // MARK: - Initialization

    /// Creates an integrity-checked backup payload for `pluginID`.
    ///
    /// - Parameters:
    ///   - pluginID: Valid reverse-DNS plugin identifier.
    ///   - schemaVersion: Non-negative extension schema version associated with `entries`.
    ///   - exportedAt: Timestamp for the backup snapshot; defaults to the current date.
    ///   - entries: Raw encoded values keyed by namespace-local preference key.
    /// - Throws: `FilePluginStorageError.invalidNamespace` or `FilePluginStorageError.corruptedBackup` if inputs are invalid.
    public init(
        pluginID: String,
        schemaVersion: Int,
        exportedAt: Date = Date(),
        entries: [String: Data]
    ) throws {

        try PersistenceValidation.validateNamespace(pluginID)

        guard schemaVersion >= 0 else {

            throw FilePluginStorageError.corruptedBackup(reason: "Backup schemaVersion must be non-negative.")

        }

        self.formatVersion  = Self.currentFormatVersion
        self.pluginID       = pluginID
        self.schemaVersion  = schemaVersion
        self.exportedAt     = exportedAt
        self.entries        = entries
        self.checksumSHA256 = PersistenceChecksum.backupDigest(
            formatVersion: Self.currentFormatVersion,
            pluginID: pluginID,
            schemaVersion: schemaVersion,
            entries: entries
        )

    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {

        case formatVersion
        case pluginID
        case schemaVersion
        case exportedAt
        case entries
        case checksumSHA256

    }

    /// Decodes a backup payload while strictly validating Base64 entry strings without recomputing `checksumSHA256`.
    public init(from decoder: any Decoder) throws {

        let container       = try decoder.container(keyedBy: CodingKeys.self)
        self.formatVersion  = try container.decode(Int.self, forKey: .formatVersion)
        self.pluginID       = try container.decode(String.self, forKey: .pluginID)
        self.schemaVersion  = try container.decode(Int.self, forKey: .schemaVersion)
        self.exportedAt     = try container.decode(Date.self, forKey: .exportedAt)
        self.checksumSHA256 = try container.decode(String.self, forKey: .checksumSHA256)

        let rawEntries = try container.decode([String: String].self, forKey: .entries)
        var decoded: [String: Data] = [:]
        decoded.reserveCapacity(rawEntries.count)

        for (key, encodedValue) in rawEntries {

            guard let rawData = Data(base64Encoded: encodedValue) else {

                throw DecodingError.dataCorruptedError(
                    forKey: .entries,
                    in: container,
                    debugDescription: "Invalid Base64 payload for backup key '\(key)'."
                )

            }
            decoded[key] = rawData

        }

        self.entries = decoded

    }

    /// Encodes the backup payload with deterministic Base64 values.
    public func encode(to encoder: any Encoder) throws {

        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(pluginID, forKey: .pluginID)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(exportedAt, forKey: .exportedAt)
        try container.encode(checksumSHA256, forKey: .checksumSHA256)

        var encodedEntries: [String: String] = [:]
        encodedEntries.reserveCapacity(entries.count)
        for (key, rawData) in entries {

            encodedEntries[key] = rawData.base64EncodedString()

        }
        try container.encode(encodedEntries, forKey: .entries)

    }

    // MARK: - Verification

    /// Verifies format version, namespace syntax, schema version, and SHA-256 digest integrity.
    ///
    /// - Throws: `FilePluginStorageError.corruptedBackup` when any integrity invariant fails.
    public func verifyIntegrity() throws(FilePluginStorageError) {

        guard formatVersion == Self.currentFormatVersion else {

            throw .corruptedBackup(
                reason: "Unsupported backup formatVersion \(formatVersion); expected \(Self.currentFormatVersion)."
            )

        }

        do {

            try PersistenceValidation.validateNamespace(pluginID)

        } catch {

            throw .corruptedBackup(reason: "Backup contains invalid pluginID '\(pluginID)'.")

        }

        guard schemaVersion >= 0 else {

            throw .corruptedBackup(reason: "Backup schemaVersion must be non-negative.")

        }

        guard PersistenceChecksum.isValidHexSHA256(checksumSHA256) else {

            throw .corruptedBackup(reason: "Backup checksumSHA256 is malformed.")

        }

        let expected = PersistenceChecksum.backupDigest(
            formatVersion: formatVersion,
            pluginID: pluginID,
            schemaVersion: schemaVersion,
            entries: entries
        )

        guard checksumSHA256 == expected else {

            throw .corruptedBackup(reason: "Backup SHA-256 digest mismatch.")

        }

    }

}

/// Summarizes which keys were restored, skipped, or removed during `FilePluginStorage.restoreBackup(_:schema:disabledKeys:mode:)`.
public struct PluginStorageRestoreReport: Sendable, Hashable {

    /// Keys permitted by `schema` (and not disabled) that were applied from the backup.
    public let restoredKeys: Set<String>

    /// Keys present in the backup that were ignored because they were omitted from `schema` or listed in `disabledKeys`.
    public let skippedKeys: Set<String>

    /// Enabled schema keys removed from storage in `.replaceSchemaKeys` mode because they were absent from the backup.
    public let removedKeys: Set<String>

    /// Creates a restore report.
    public init(restoredKeys: Set<String>, skippedKeys: Set<String>, removedKeys: Set<String>) {

        self.restoredKeys = restoredKeys
        self.skippedKeys  = skippedKeys
        self.removedKeys  = removedKeys

    }

}

// MARK: - Internal Validation & Checksum Helpers

internal enum BackupValueKind: String, Sendable {

    case bool       = "Bool"
    case int        = "Int"
    case double     = "Double"
    case string     = "String"
    case stringList = "[String]"
    case blob       = "Data"

}

internal enum PersistenceValidation {

    static func validateNamespace(_ pluginID: String) throws(FilePluginStorageError) {

        do {

            try PluginManifest.validatePluginID(pluginID)

        } catch {

            throw .invalidNamespace(
                pluginID: pluginID,
                reason: error.errorDescription ?? "Plugin ID must use lowercase reverse-DNS notation."
            )

        }

    }

    static func validateKey(_ key: String, limits: FilePluginStorageLimits) throws {

        // Preserve legacy PluginStorage contract: blank keys always throw MacHooError.invalidStorageKey.
        try validateStorageKey(key)

        for scalar in key.unicodeScalars {

            if scalar.value < 0x20 || scalar.value == 0x7F {

                throw FilePluginStorageError.invalidKey(
                    key: key,
                    reason: "Storage keys must not contain ASCII control characters."
                )

            }

        }

        let byteCount = key.utf8.count
        guard byteCount <= limits.maxKeyBytes else {

            throw FilePluginStorageError.keySizeLimitExceeded(
                key: key,
                actualBytes: byteCount,
                limitBytes: limits.maxKeyBytes
            )

        }

    }

    static func encodeLegacyJSON<Value: Encodable>(_ value: Value, key: String) throws -> Data {

        do {

            return try JSONEncoder().encode(value)

        } catch {

            throw MacHooError.storageCodingFailed(
                key: key,
                underlyingDescription: error.localizedDescription
            )

        }

    }

    static func decodeLegacyJSON<Value: Decodable>(
        _ type: Value.Type,
        from raw: Data,
        key: String
    ) throws -> Value {

        do {

            return try JSONDecoder().decode(Value.self, from: raw)

        } catch {

            throw MacHooError.storageCodingFailed(
                key: key,
                underlyingDescription: error.localizedDescription
            )

        }

    }

    static func validatedPayloadBytes(
        entries: [String: Data],
        limits: FilePluginStorageLimits
    ) throws -> Int {

        guard entries.count <= limits.maxKeyCount else {

            throw FilePluginStorageError.keyCountLimitExceeded(
                actualCount: entries.count,
                limitCount: limits.maxKeyCount
            )

        }

        var totalBytes = 0

        for (key, value) in entries {

            try validateKey(key, limits: limits)

            guard value.count <= limits.maxValueBytes else {

                throw FilePluginStorageError.valueSizeLimitExceeded(
                    key: key,
                    actualBytes: value.count,
                    limitBytes: limits.maxValueBytes
                )

            }

            let (entryBytes, entryOverflow) = key.utf8.count.addingReportingOverflow(value.count)
            let (sum, sumOverflow)          = totalBytes.addingReportingOverflow(entryBytes)
            guard !entryOverflow, !sumOverflow, sum <= limits.maxTotalPayloadBytes else {

                throw FilePluginStorageError.totalPayloadLimitExceeded(
                    actualBytes: (entryOverflow || sumOverflow) ? Int.max : sum,
                    limitBytes: limits.maxTotalPayloadBytes
                )

            }

            totalBytes = sum

        }

        return totalBytes

    }

    static func resolveBackupSchema(
        _ schema: PluginBackupSchema,
        limits: FilePluginStorageLimits
    ) throws -> [String: BackupValueKind] {

        var resolved: [String: BackupValueKind] = [:]

        let groups: [([String], BackupValueKind)] = [
            (schema.boolKeys, .bool),
            (schema.intKeys, .int),
            (schema.doubleKeys, .double),
            (schema.stringKeys, .string),
            (schema.stringListKeys, .stringList),
            (schema.blobKeys, .blob)
        ]

        for (keys, kind) in groups {

            for key in keys {

                // A portable backup must never replace the local record of evaluated legacy keys.
                guard key != FilePluginStorage.legacyImportReceiptKey else {

                    throw FilePluginStorageError.invalidBackupSchema(
                        reason: "The local legacy import receipt is reserved and cannot be a backup key."
                    )

                }
                do {

                    try validateKey(key, limits: limits)

                } catch {

                    throw FilePluginStorageError.invalidBackupSchema(
                        reason: "Schema contains invalid key '\(key)': \(error.localizedDescription)"
                    )

                }

                if let existing = resolved[key], existing != kind {

                    throw FilePluginStorageError.invalidBackupSchema(
                        reason: "Key '\(key)' is declared in conflicting categories (\(existing.rawValue) and \(kind.rawValue))."
                    )

                }

                resolved[key] = kind

            }

        }

        return resolved

    }

    static func validateBackupValue(
        _ data: Data,
        forKey key: String,
        kind: BackupValueKind,
        limits: FilePluginStorageLimits
    ) throws {

        guard data.count <= limits.maxValueBytes else {

            throw FilePluginStorageError.valueSizeLimitExceeded(
                key: key,
                actualBytes: data.count,
                limitBytes: limits.maxValueBytes
            )

        }

        let decoder = JSONDecoder()

        switch kind {
        case .bool:
            guard (try? decoder.decode(Bool.self, from: data)) != nil else {

                throw FilePluginStorageError.backupValueTypeMismatch(key: key, expectedType: kind.rawValue)

            }
        case .int:
            guard (try? decoder.decode(Int.self, from: data)) != nil else {

                throw FilePluginStorageError.backupValueTypeMismatch(key: key, expectedType: kind.rawValue)

            }
        case .double:
            guard let number = try? decoder.decode(Double.self, from: data), number.isFinite else {

                throw FilePluginStorageError.backupValueTypeMismatch(key: key, expectedType: kind.rawValue)

            }
        case .string:
            guard (try? decoder.decode(String.self, from: data)) != nil else {

                throw FilePluginStorageError.backupValueTypeMismatch(key: key, expectedType: kind.rawValue)

            }
        case .stringList:
            guard (try? decoder.decode([String].self, from: data)) != nil else {

                throw FilePluginStorageError.backupValueTypeMismatch(key: key, expectedType: kind.rawValue)

            }
        case .blob:
            break
        }

    }

}

internal enum PersistenceChecksum {

    // HERE BE DRAGONS: Length-prefixed binary framing ensures two distinct key-value maps can
    // never hash to the same preimage via delimiter smuggling, and sorting by UTF-8 bytes keeps
    // digests identical across randomized Swift Dictionary hash seeds and locale settings.

    static func storeDigest(
        formatVersion: Int,
        pluginID: String,
        schemaVersion: Int,
        revision: UInt64,
        entries: [String: Data]
    ) -> String {

        var hasher = SHA256()
        hasher.update(data: Data("machoo.storage.v1\0".utf8))
        updateInt64(&hasher, Int64(formatVersion))
        updateInt64(&hasher, Int64(schemaVersion))
        updateUInt64(&hasher, revision)
        updateLengthPrefixedString(&hasher, pluginID)
        updateEntries(&hasher, entries)
        return hexDigest(hasher.finalize())

    }

    static func backupDigest(
        formatVersion: Int,
        pluginID: String,
        schemaVersion: Int,
        entries: [String: Data]
    ) -> String {

        var hasher = SHA256()
        hasher.update(data: Data("machoo.backup.v1\0".utf8))
        updateInt64(&hasher, Int64(formatVersion))
        updateInt64(&hasher, Int64(schemaVersion))
        updateLengthPrefixedString(&hasher, pluginID)
        updateEntries(&hasher, entries)
        return hexDigest(hasher.finalize())

    }

    static func isValidHexSHA256(_ value: String) -> Bool {

        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            guard scalar.isASCII else { return false }
            let code = scalar.value
            return (code >= 48 && code <= 57) || (code >= 97 && code <= 102)
        }

    }

    private static func updateEntries(_ hasher: inout SHA256, _ entries: [String: Data]) {

        updateUInt64(&hasher, UInt64(entries.count))

        let sortedKeys = entries.keys.sorted { lhs, rhs in
            lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
        }

        for key in sortedKeys {

            guard let value = entries[key] else { continue }
            updateLengthPrefixedString(&hasher, key)
            updateUInt64(&hasher, UInt64(value.count))
            hasher.update(data: value)

        }

    }

    private static func updateLengthPrefixedString(_ hasher: inout SHA256, _ string: String) {

        let bytes = Data(string.utf8)
        updateUInt64(&hasher, UInt64(bytes.count))
        hasher.update(data: bytes)

    }

    private static func updateInt64(_ hasher: inout SHA256, _ value: Int64) {

        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { buffer in
            hasher.update(bufferPointer: buffer)
        }

    }

    private static func updateUInt64(_ hasher: inout SHA256, _ value: UInt64) {

        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { buffer in
            hasher.update(bufferPointer: buffer)
        }

    }

    private static func hexDigest(_ digest: SHA256.Digest) -> String {

        digest.map { byte in
            let hex = String(byte, radix: 16)
            return byte < 0x10 ? "0\(hex)" : hex
        }.joined()

    }

}
