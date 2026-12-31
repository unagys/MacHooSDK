import Darwin
import Foundation

// MARK: - File-Backed Plugin Storage

/// Provides bounded, atomic, crash-safe per-extension persistence conforming to `PluginStorage`.
///
/// Each `FilePluginStorage` instance owns a single isolated directory containing an integrity-checked
/// store file (`storage.json`) and an advisory lock file (`.storage.lock`). Writes are serialized across
/// instances and OS processes via an in-process canonical-path lock paired with BSD `flock(2)`, staged
/// into `0600` temporary files, flushed with `F_FULLFSYNC`/`fsync`, and committed via atomic `rename(2)`.
///
/// Corrupt, truncated, oversized, or foreign-namespace files are never silently reset or overwritten.
public final class FilePluginStorage: PluginStorage, @unchecked Sendable {

    // MARK: - Constants

    /// Identifies the current on-disk persistence envelope format version.
    public static let currentFormatVersion = 1

    /// Names the committed store file inside the plugin's isolated storage directory.
    public static let storeFileName = "storage.json"

    /// Names the advisory cross-process lock file inside the plugin's isolated storage directory.
    public static let lockFileName = ".storage.lock"

    private static let tempFilePrefix = ".\(storeFileName)."
    private static let tempFileSuffix = ".tmp"

    // MARK: - Properties

    /// Identifies the owning plugin in validated reverse-DNS notation.
    public let pluginID: String

    /// Points to the canonical isolated directory containing this plugin's persisted store.
    public let directoryURL: URL

    /// Points to the committed store file (`storage.json`) inside `directoryURL`.
    public let storeFileURL: URL

    /// Declares the bounded key, value, count, payload, and file size limits enforced on reads and writes.
    public let limits: FilePluginStorageLimits

    private let canonicalDirectoryPath: String
    private let directoryHandle: FileHandle
    private var directoryFD: Int32 { directoryHandle.fileDescriptor }
    private let storeFilePath: String
    private let lockFilePath: String

    // SAFETY: All immutable path properties are fixed at initialization, and every disk read or write
    // acquires `directoryLock.lock` (shared across all instances pointing at the same canonical directory)
    // followed by a cross-process BSD `flock(2)` lease on `lockFilePath`.
    private let directoryLock: DirectoryLockBox

    // MARK: - Initialization

    /// Creates a persisted storage handle bound to `pluginID` inside an already isolated `directory`.
    ///
    /// Validates `pluginID` against strict reverse-DNS namespace rules, validates `limits`, rejects
    /// path traversal and symbolic links, creates `directory` with `0700` permissions if absent, and
    /// fails fast if an existing valid store in `directory` belongs to a different plugin namespace.
    ///
    /// - Parameters:
    ///   - pluginID: Strict reverse-DNS identifier of the owning plugin (for example `"com.example.timer"`).
    ///   - directory: Absolute local file URL to an isolated directory dedicated to `pluginID`.
    ///   - limits: Bounded key, value, count, payload, and file size limits; defaults to `.default`.
    /// - Throws: `FilePluginStorageError` if namespace, directory, limits, symlink, I/O, or existing
    ///   namespace-ownership checks fail.
    public init(
        pluginID: String,
        directory: URL,
        limits: FilePluginStorageLimits = .default
    ) throws {

        try PersistenceValidation.validateNamespace(pluginID)
        try limits.validate()

        let (canonicalPath, handle) = try Self.validateAndPrepareDirectory(directory)
        let storePath     = canonicalPath + "/" + Self.storeFileName
        let lockPath      = canonicalPath + "/" + Self.lockFileName

        try Self.rejectUnsafeFileNode(at: storePath, allowMissing: true)
        try Self.rejectUnsafeFileNode(at: lockPath, allowMissing: true)

        self.pluginID               = pluginID
        self.limits                 = limits
        self.canonicalDirectoryPath = canonicalPath
        self.directoryHandle        = handle
        self.directoryURL           = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        self.storeFilePath          = storePath
        self.storeFileURL           = URL(fileURLWithPath: storePath, isDirectory: false)
        self.lockFilePath           = lockPath
        self.directoryLock          = ProcessLockTable.shared.acquireBox(for: canonicalPath)

        // Fail fast on cross-namespace directory reuse without creating lock files prematurely
        // or silently resetting a corrupted store that callers may inspect via `verifyIntegrity()`.
        var existingStoreInfo = stat()
        if Darwin.lstat(storePath, &existingStoreInfo) == 0 {

            do {

                _ = try withStorageLock(exclusive: false) {
                    try loadLockedState()
                }

            } catch let error as FilePluginStorageError {

                switch error {
                case .namespaceMismatch, .symlinkNotAllowed:
                    throw error
                default:
                    break
                }

            }

        }

    }

    // MARK: - PluginStorage Conformance (Legacy Protocol)

    /// Returns the raw bytes stored under `key`, or `nil` if absent, invalid, or unreadable.
    ///
    /// Never modifies or resets a corrupted store on disk. Call `readData(forKey:)` or
    /// `verifyIntegrity()` when structured error reporting is required.
    ///
    /// - Parameter key: Namespace-local storage key to look up.
    /// - Returns: Stored bytes for `key`, or `nil` when unset or unavailable.
    public func data(forKey key: String) -> Data? {

        try? readData(forKey: key)

    }

    /// Writes raw bytes under `key`, or deletes the entry when `data` is `nil`, atomically on disk.
    ///
    /// Enforces key and value size bounds before reading or mutating disk and refuses to overwrite
    /// a corrupted or foreign-namespace store.
    ///
    /// - Parameters:
    ///   - data: Raw bytes to persist, or `nil` to remove `key`.
    ///   - key: Non-empty namespace-local storage key.
    /// - Throws: `MacHooError.invalidStorageKey` for blank keys, or `FilePluginStorageError` on
    ///   limit violation, corruption, namespace mismatch, locking error, or I/O failure.
    public func setData(_ data: Data?, forKey key: String) throws {

        try PersistenceValidation.validateKey(key, limits: limits)
        if let data, data.count > limits.maxValueBytes {

            throw FilePluginStorageError.valueSizeLimitExceeded(
                key: key,
                actualBytes: data.count,
                limitBytes: limits.maxValueBytes
            )

        }

        try transaction { tx in
            try tx.setData(data, forKey: key)
        }

    }

    /// Removes the value stored under `key` when the persisted store is healthy.
    ///
    /// Never modifies or resets a corrupted store on disk. Call `removeValueThrowing(forKey:)`
    /// to propagate persistence errors.
    ///
    /// - Parameter key: Namespace-local storage key to delete.
    public func removeValue(forKey key: String) {

        try? removeValueThrowing(forKey: key)

    }

    /// Returns all namespace-local keys currently persisted, or an empty set if unreadable or empty.
    ///
    /// Never modifies or resets a corrupted store on disk. Call `readAllKeys()` to propagate errors.
    ///
    /// - Returns: Set of stored namespace-local keys.
    public func allKeys() -> Set<String> {

        (try? readAllKeys()) ?? []

    }

    /// Removes every entry in this namespace while preserving `schemaVersion` when the store is healthy.
    ///
    /// Never resets or overwrites a corrupted or foreign-namespace store on disk. Call
    /// `removeAllThrowing()` to propagate errors.
    public func removeAll() {

        try? removeAllThrowing()

    }

    // MARK: - Throwing Direct API

    /// Reads raw bytes stored under `key`, propagating key bound, integrity, namespace, and I/O errors.
    ///
    /// - Parameter key: Namespace-local storage key to read.
    /// - Returns: Raw stored bytes for `key`, or `nil` when unset.
    /// - Throws: `MacHooError.invalidStorageKey` for blank keys, or `FilePluginStorageError` on
    ///   bound violation, corruption, namespace mismatch, or I/O error.
    public func readData(forKey key: String) throws -> Data? {

        // Validate key bounds BEFORE acquiring disk locks or reading the store file.
        try PersistenceValidation.validateKey(key, limits: limits)

        return try readTransaction { snapshot in
            try snapshot.data(forKey: key)
        }

    }

    /// Reads and decodes a `Decodable` value under `key` using legacy Foundation JSON decoding.
    ///
    /// - Parameters:
    ///   - key: Namespace-local storage key to read.
    ///   - type: Expected decoded type; inferred from context when omitted.
    /// - Returns: Decoded value, or `nil` when `key` is unset.
    /// - Throws: Key validation error, `FilePluginStorageError`, or `MacHooError.storageCodingFailed`.
    public func readValue<Value: Decodable>(
        forKey key: String,
        as type: Value.Type = Value.self
    ) throws -> Value? {

        guard let raw = try readData(forKey: key) else { return nil }
        return try PersistenceValidation.decodeLegacyJSON(Value.self, from: raw, key: key)

    }

    /// Reads and decodes a value under `key`, returning `defaultValue` when the key is unset.
    ///
    /// - Parameters:
    ///   - key: Namespace-local storage key to read.
    ///   - defaultValue: Fallback value returned when `key` is absent.
    /// - Returns: Decoded value, or `defaultValue` when unset.
    /// - Throws: Key validation error, `FilePluginStorageError`, or `MacHooError.storageCodingFailed`.
    public func readValue<Value: Decodable>(
        forKey key: String,
        default defaultValue: Value
    ) throws -> Value {

        try readValue(forKey: key, as: Value.self) ?? defaultValue

    }

    /// Returns all namespace-local keys currently persisted, propagating integrity and I/O errors.
    ///
    /// - Returns: Set of stored namespace-local keys.
    /// - Throws: `FilePluginStorageError` on corruption, namespace mismatch, size-limit violation, or I/O failure.
    public func readAllKeys() throws -> Set<String> {

        try readTransaction { snapshot in
            snapshot.allKeys()
        }

    }

    /// Removes `key` atomically and propagates any validation, integrity, or I/O error.
    ///
    /// - Parameter key: Namespace-local storage key to delete.
    /// - Throws: `MacHooError.invalidStorageKey` or `FilePluginStorageError`.
    public func removeValueThrowing(forKey key: String) throws {

        try PersistenceValidation.validateKey(key, limits: limits)

        try transaction { tx in
            try tx.removeValue(forKey: key)
        }

    }

    /// Removes every entry atomically while preserving `schemaVersion`, propagating integrity and I/O errors.
    ///
    /// - Throws: `FilePluginStorageError` if the existing store is corrupt, foreign, or unwritable.
    public func removeAllThrowing() throws {

        try transaction { tx in
            tx.removeAll()
        }

    }

    /// Returns the committed extension schema version (`0` before any migration has committed).
    ///
    /// - Returns: Non-negative committed schema version.
    /// - Throws: `FilePluginStorageError` if the store fails integrity or namespace verification.
    public func schemaVersion() throws -> Int {

        try verifyIntegrity().schemaVersion

    }

    /// Loads and verifies the persisted store on disk without mutating any files.
    ///
    /// - Returns: A `FilePluginStorageStatus` snapshot summarizing verified store metadata.
    /// - Throws: `FilePluginStorageError` when the store is corrupted, oversized, unsupported, or mismatched.
    public func verifyIntegrity() throws -> FilePluginStorageStatus {

        try withStorageLock(exclusive: false) {

            let state = try loadLockedState()
            return FilePluginStorageStatus(
                pluginID: pluginID,
                existsOnDisk: state.existsOnDisk,
                formatVersion: Self.currentFormatVersion,
                schemaVersion: state.schemaVersion,
                revision: state.revision,
                keyCount: state.entries.count,
                totalPayloadBytes: state.totalPayloadBytes,
                fileBytes: state.fileBytes
            )

        }

    }

    // MARK: - Transactions

    /// Executes an atomic, serialized read-modify-write transaction across instances and processes.
    ///
    /// All mutations are staged in memory and committed via a single checksummed atomic file replacement
    /// only when `body` returns normally and actually changes state. Throwing any error inside `body`
    /// or encountering a bound/I/O error during commit rolls back completely, leaving the last committed
    /// file intact on disk.
    ///
    /// - Parameter body: Synchronous throwing closure operating on the staged `FilePluginStorageTransaction`.
    /// - Returns: The value returned by `body` after atomic commit succeeds.
    /// - Throws: Any error thrown by `body`, or `FilePluginStorageError` on validation, corruption,
    ///   locking, or commit failure.
    @discardableResult
    public func transaction<Result>(
        _ body: (inout FilePluginStorageTransaction) throws -> Result
    ) throws -> Result {

        try withStorageLock(exclusive: true) {

            let state = try loadLockedState()
            var tx    = FilePluginStorageTransaction(
                pluginID: pluginID,
                schemaVersion: state.schemaVersion,
                revision: state.revision,
                entries: state.entries,
                totalPayloadBytes: state.totalPayloadBytes,
                limits: limits
            )

            let result = try body(&tx)

            if tx.hasChanges {

                try commitLockedState(
                    schemaVersion: tx.schemaVersion,
                    revision: state.revision &+ 1,
                    entries: tx.entries
                )

            }

            return result

        }

    }

    /// Executes a consistent read-only snapshot transaction serialized against concurrent writers.
    ///
    /// - Parameter body: Closure inspecting a verified point-in-time `FilePluginStorageSnapshot`.
    /// - Returns: The value returned by `body`.
    /// - Throws: Any error thrown by `body`, or `FilePluginStorageError` on corruption, size-limit, or I/O error.
    public func readTransaction<Result>(
        _ body: (FilePluginStorageSnapshot) throws -> Result
    ) throws -> Result {

        try withStorageLock(exclusive: false) {

            let state    = try loadLockedState()
            let snapshot = FilePluginStorageSnapshot(
                pluginID: pluginID,
                schemaVersion: state.schemaVersion,
                revision: state.revision,
                entries: state.entries,
                limits: limits
            )
            return try body(snapshot)

        }

    }

    // MARK: - Versioned Migrations

    /// Applies any pending migrations whose `targetVersion` exceeds the committed schema version.
    ///
    /// Execution is serialized across instances and processes, strictly idempotent once committed,
    /// and atomic across all pending steps: throwing any error or interruption rolls back every
    /// staged change and leaves the prior committed schema version intact on disk.
    ///
    /// - Parameter migrations: Strictly ascending list of migrations with positive `targetVersion` values.
    /// - Returns: A `PluginStorageMigrationReport` describing initial, final, and applied versions.
    /// - Throws: `FilePluginStorageError.invalidMigrationPlan`, `FilePluginStorageError.unsupportedSchemaVersion`
    ///   (when the store is already newer than the plan), any error thrown by a migration closure, or a
    ///   persistence/I/O error.
    @discardableResult
    public func migrate(
        using migrations: [PluginStorageMigration]
    ) throws -> PluginStorageMigrationReport {

        var previousVersion = 0
        for migration in migrations {

            guard migration.targetVersion >= 1 else {

                throw FilePluginStorageError.invalidMigrationPlan(
                    reason: "Migration targetVersion must be >= 1; found \(migration.targetVersion)."
                )

            }
            guard migration.targetVersion > previousVersion else {

                throw FilePluginStorageError.invalidMigrationPlan(
                    reason: "Migration target versions must be unique and strictly ascending."
                )

            }
            previousVersion = migration.targetVersion

        }

        let maxSupportedVersion = migrations.last?.targetVersion ?? 0

        return try withStorageLock(exclusive: true) {

            let state = try loadLockedState()

            if state.schemaVersion > maxSupportedVersion {

                throw FilePluginStorageError.unsupportedSchemaVersion(
                    found: state.schemaVersion,
                    maxSupported: maxSupportedVersion
                )

            }

            let pending = migrations.filter { $0.targetVersion > state.schemaVersion }
            guard !pending.isEmpty else {

                return PluginStorageMigrationReport(
                    initialVersion: state.schemaVersion,
                    finalVersion: state.schemaVersion,
                    appliedVersions: []
                )

            }

            var tx = FilePluginStorageTransaction(
                pluginID: pluginID,
                schemaVersion: state.schemaVersion,
                revision: state.revision,
                entries: state.entries,
                totalPayloadBytes: state.totalPayloadBytes,
                limits: limits
            )

            var applied: [Int] = []
            applied.reserveCapacity(pending.count)

            for step in pending {

                try step.migrate(&tx)
                tx.markSchemaVersionChanged(step.targetVersion)
                applied.append(step.targetVersion)

            }

            try commitLockedState(
                schemaVersion: tx.schemaVersion,
                revision: state.revision &+ 1,
                entries: tx.entries
            )

            return PluginStorageMigrationReport(
                initialVersion: state.schemaVersion,
                finalVersion: tx.schemaVersion,
                appliedVersions: applied
            )

        }

    }

    // MARK: - Schema-Filtered Backup & Restore

    /// Exports an integrity-checked backup containing only keys permitted by `schema` and not listed in `disabledKeys`.
    ///
    /// Keys outside `schema` and keys in `disabledKeys` are excluded so machine-local state and disabled
    /// preferences never leak into portable backups.
    ///
    /// - Parameters:
    ///   - schema: Portable preference schema declaring allowed keys and expected value categories.
    ///   - disabledKeys: Optional keys temporarily disabled from export even if declared in `schema`.
    ///   - exportedAt: Timestamp attached to the backup payload; defaults to the current date.
    /// - Returns: An integrity-checked `PluginStorageBackup` for `pluginID`.
    /// - Throws: `FilePluginStorageError` if `schema` is invalid, the store is corrupt, or a declared
    ///   entry fails type or size validation.
    public func exportBackup(
        schema: PluginBackupSchema,
        disabledKeys: Set<String> = [],
        exportedAt: Date = Date()
    ) throws -> PluginStorageBackup {

        let schemaKinds = try PersistenceValidation.resolveBackupSchema(schema, limits: limits)

        return try withStorageLock(exclusive: false) {

            let state = try loadLockedState()
            var filtered: [String: Data] = [:]

            for (key, kind) in schemaKinds where !disabledKeys.contains(key) {

                guard let raw = state.entries[key] else { continue }
                try PersistenceValidation.validateBackupValue(raw, forKey: key, kind: kind, limits: limits)
                filtered[key] = raw

            }

            return try PluginStorageBackup(
                pluginID: pluginID,
                schemaVersion: state.schemaVersion,
                exportedAt: exportedAt,
                entries: filtered
            )

        }

    }

    /// Restores schema-permitted keys from `backup` atomically while preserving non-schema and disabled keys.
    ///
    /// Verifies `backup` integrity, namespace ownership, `schema` consistency, value types, and storage
    /// bounds before committing. Keys outside `schema` or listed in `disabledKeys` are never written or
    /// removed, even when `mode` is `.replaceSchemaKeys`.
    ///
    /// - Parameters:
    ///   - backup: Previously exported `PluginStorageBackup` payload to apply.
    ///   - schema: Portable preference schema declaring allowed keys and expected value categories.
    ///   - disabledKeys: Optional keys excluded from restoration and preserved verbatim in storage.
    ///   - mode: Conflict reconciliation strategy (`.merge` or `.replaceSchemaKeys`); defaults to `.merge`.
    /// - Returns: A `PluginStorageRestoreReport` listing restored, skipped, and removed keys.
    /// - Throws: `FilePluginStorageError` on checksum mismatch, namespace mismatch, schema conflict,
    ///   type mismatch, bound violation, store corruption, or I/O failure.
    @discardableResult
    public func restoreBackup(
        _ backup: PluginStorageBackup,
        schema: PluginBackupSchema,
        disabledKeys: Set<String> = [],
        mode: PluginStorageRestoreMode = .merge
    ) throws -> PluginStorageRestoreReport {

        try backup.verifyIntegrity()

        guard backup.pluginID == pluginID else {

            throw FilePluginStorageError.namespaceMismatch(expected: pluginID, found: backup.pluginID)

        }

        let schemaKinds  = try PersistenceValidation.resolveBackupSchema(schema, limits: limits)
        let allowedKinds = schemaKinds.filter { !disabledKeys.contains($0.key) }

        var validatedIncoming: [String: Data] = [:]
        var skippedKeys = Set<String>()

        for (key, raw) in backup.entries {

            guard let expectedKind = allowedKinds[key] else {

                skippedKeys.insert(key)
                continue

            }

            try PersistenceValidation.validateBackupValue(raw, forKey: key, kind: expectedKind, limits: limits)
            validatedIncoming[key] = raw

        }

        return try withStorageLock(exclusive: true) {

            let state = try loadLockedState()
            var tx    = FilePluginStorageTransaction(
                pluginID: pluginID,
                schemaVersion: state.schemaVersion,
                revision: state.revision,
                entries: state.entries,
                totalPayloadBytes: state.totalPayloadBytes,
                limits: limits
            )

            guard state.schemaVersion == backup.schemaVersion else {

                throw FilePluginStorageError.backupSchemaMismatch(
                    expected: state.schemaVersion, found: backup.schemaVersion
                )

            }
            var removedKeys = Set<String>()

            if mode == .replaceSchemaKeys {

                let keysToRemove = allowedKinds.keys
                    .filter { validatedIncoming[$0] == nil }
                    .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }

                for key in keysToRemove {

                    if try tx.contains(key: key) {

                        try tx.removeValue(forKey: key)
                        removedKeys.insert(key)

                    }

                }

            }

            // Order shrinking overwrites before neutral/growing overwrites and insertions so swaps near
            // maxTotalPayloadBytes never fail nondeterministically due to Dictionary iteration order.
            var orderedWrites: [(key: String, raw: Data, bucket: Int, delta: Int)] = []
            orderedWrites.reserveCapacity(validatedIncoming.count)

            for (key, raw) in validatedIncoming {

                let existing      = try tx.data(forKey: key)
                let keyBytes      = key.utf8.count
                let previousBytes = existing.map { keyBytes + $0.count } ?? 0
                let nextBytes     = keyBytes + raw.count
                let delta         = nextBytes - previousBytes
                let bucket: Int
                if delta < 0 {

                    bucket = 0

                } else if delta == 0 {

                    bucket = 1

                } else if existing != nil {

                    bucket = 2

                } else {

                    bucket = 3

                }
                orderedWrites.append((key: key, raw: raw, bucket: bucket, delta: delta))

            }

            orderedWrites.sort { lhs, rhs in
                if lhs.bucket != rhs.bucket { return lhs.bucket < rhs.bucket }
                if lhs.delta != rhs.delta { return lhs.delta < rhs.delta }
                return lhs.key.utf8.lexicographicallyPrecedes(rhs.key.utf8)
            }

            var restoredKeys = Set<String>()
            for write in orderedWrites {

                try tx.setData(write.raw, forKey: write.key)
                restoredKeys.insert(write.key)

            }

            if tx.hasChanges {

                try commitLockedState(
                    schemaVersion: tx.schemaVersion,
                    revision: state.revision &+ 1,
                    entries: tx.entries
                )

            }

            return PluginStorageRestoreReport(
                restoredKeys: restoredKeys,
                skippedKeys: skippedKeys,
                removedKeys: removedKeys
            )

        }

    }

    // MARK: - Private Locking

    private func withStorageLock<Result>(
        exclusive: Bool,
        _ body: () throws -> Result
    ) throws -> Result {

        // A synchronous callback must use its transaction. Reentering through a sibling store can deadlock.
        let thread = Thread.current.threadDictionary
        let key = "MacHooSDK.FilePluginStorage.transaction"
        guard thread[key] == nil else {

            throw FilePluginStorageError.lockFailed(reason: "Use the active transaction for nested access.")

        }
        thread[key] = true
        defer { thread.removeObject(forKey: key) }
        return try directoryLock.lock.withLock {

            try verifyDirectoryIdentity()
            let lockFD = try openLockDescriptor(exclusive: exclusive)
            defer {
                if lockFD >= 0 {

                    _ = retryOnEINTR { flock(lockFD, LOCK_UN) }
                    _ = Darwin.close(lockFD)

                }
            }

            if lockFD >= 0 {

                let mode: Int32 = exclusive ? LOCK_EX : LOCK_SH
                let lockResult  = retryOnEINTR { flock(lockFD, mode) }
                if lockResult != 0 {

                    throw FilePluginStorageError.lockFailed(
                        reason: Self.posixErrorDescription(errno)
                    )

                }

            }

            return try body()

        }

    }

    private func verifyDirectoryIdentity() throws {

        var opened  = stat()
        var current = stat()
        guard Darwin.fstat(directoryFD, &opened) == 0,
              Darwin.lstat(canonicalDirectoryPath, &current) == 0,
              opened.st_dev == current.st_dev, opened.st_ino == current.st_ino else {

            throw FilePluginStorageError.invalidDirectory(reason: "Storage moved. Reopen the extension directory.")

        }

    }

    private func openLockDescriptor(exclusive: Bool) throws -> Int32 {

        let fd: Int32
        let flags = O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC
        if exclusive {

            fd = retryOnEINTR {
                Darwin.openat(directoryFD, Self.lockFileName, O_RDWR | O_CREAT | flags, mode_t(0o600))
            }

        } else {

            let readFD = retryOnEINTR {
                Darwin.openat(directoryFD, Self.lockFileName, O_RDONLY | flags)
            }
            if readFD >= 0 {

                fd = readFD

            } else if errno == ENOENT {

                let createFD = retryOnEINTR {
                    Darwin.openat(directoryFD, Self.lockFileName, O_RDWR | O_CREAT | flags, mode_t(0o600))
                }
                if createFD < 0 && (errno == EACCES || errno == EROFS) {

                    // Read-only directory without an existing lock file cannot accept writes anyway;
                    // returning -1 allows read-only inspection without mutating the directory.
                    return -1

                }
                fd = createFD

            } else {

                fd = readFD

            }

        }

        if fd < 0 {

            let code = errno
            if code == ELOOP {

                throw FilePluginStorageError.symlinkNotAllowed(path: lockFilePath)

            }
            throw FilePluginStorageError.lockFailed(reason: Self.posixErrorDescription(code))

        }

        var info = stat()
        guard Darwin.fstat(fd, &info) == 0 else {

            let code = errno
            _ = Darwin.close(fd)
            throw FilePluginStorageError.lockFailed(reason: Self.posixErrorDescription(code))

        }

        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else {

            _ = Darwin.close(fd)
            throw FilePluginStorageError.invalidDirectory(
                reason: "Lock path '\(Self.lockFileName)' must be a private regular file."
            )

        }

        if exclusive {

            // Ensure owner-only permissions even if the process ran under a permissive umask.
            _ = Darwin.fchmod(fd, mode_t(0o600))

        }

        return fd

    }

    // MARK: - Private Read & Commit

    private func loadLockedState() throws -> LoadedStoreState {

        let fd = retryOnEINTR {
            Darwin.openat(directoryFD, Self.storeFileName, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        }

        if fd < 0 {

            let code = errno
            if code == ENOENT {

                return LoadedStoreState(
                    existsOnDisk: false,
                    schemaVersion: 0,
                    revision: 0,
                    entries: [:],
                    totalPayloadBytes: 0,
                    fileBytes: 0
                )

            }
            if code == ELOOP {

                throw FilePluginStorageError.symlinkNotAllowed(path: storeFilePath)

            }
            throw FilePluginStorageError.ioFailure(
                operation: "openStore",
                underlyingDescription: Self.posixErrorDescription(code)
            )

        }

        defer { _ = Darwin.close(fd) }

        var info = stat()
        guard Darwin.fstat(fd, &info) == 0 else {

            throw FilePluginStorageError.ioFailure(
                operation: "statStore",
                underlyingDescription: Self.posixErrorDescription(errno)
            )

        }

        guard (info.st_mode & S_IFMT) == S_IFREG else {

            throw FilePluginStorageError.corruptedStore(
                reason: "Store path '\(Self.storeFileName)' is not a regular file."
            )

        }

        let declaredSize = info.st_size
        guard declaredSize >= 0 else {

            throw FilePluginStorageError.corruptedStore(reason: "Store file reported negative size.")

        }

        // SAFETY: Enforce maxFileBytes on the open file descriptor BEFORE allocating a buffer so
        // an oversized or hostile file on disk can never trigger unbounded RAM allocation.
        guard declaredSize <= Int64(limits.maxFileBytes) else {

            throw FilePluginStorageError.fileSizeLimitExceeded(
                actualBytes: Int(clamping: declaredSize),
                limitBytes: limits.maxFileBytes
            )

        }

        guard declaredSize > 0 else {

            throw FilePluginStorageError.corruptedStore(
                reason: "Store file is empty (0 bytes); refusing silent reset."
            )

        }

        let rawData = try readBoundedBytes(from: fd, expectedSize: Int(declaredSize), maxBytes: limits.maxFileBytes)
        return try decodeAndVerifyEnvelope(rawData)

    }

    private func readBoundedBytes(from fd: Int32, expectedSize: Int, maxBytes: Int) throws -> Data {

        var buffer = Data()
        buffer.reserveCapacity(min(expectedSize, maxBytes))

        let chunkSize = 16_384
        var chunk     = [UInt8](repeating: 0, count: chunkSize)

        while true {

            let bytesRead = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return 0 }
                while true {

                    let count = Darwin.read(fd, base, chunkSize)
                    if count < 0 && errno == EINTR { continue }
                    return count

                }
            }

            if bytesRead < 0 {

                throw FilePluginStorageError.ioFailure(
                    operation: "readStore",
                    underlyingDescription: Self.posixErrorDescription(errno)
                )

            }

            if bytesRead == 0 {

                break

            }

            let projected = buffer.count + bytesRead
            guard projected <= maxBytes else {

                throw FilePluginStorageError.fileSizeLimitExceeded(
                    actualBytes: projected,
                    limitBytes: maxBytes
                )

            }

            buffer.append(contentsOf: chunk.prefix(bytesRead))

        }

        return buffer

    }

    private func decodeAndVerifyEnvelope(_ rawData: Data) throws -> LoadedStoreState {

        let envelope: PersistedStoreEnvelope
        do {

            envelope = try JSONDecoder().decode(PersistedStoreEnvelope.self, from: rawData)

        } catch {

            throw FilePluginStorageError.corruptedStore(
                reason: "Failed to decode store JSON: \(error.localizedDescription)"
            )

        }

        guard envelope.formatVersion == Self.currentFormatVersion else {

            throw FilePluginStorageError.unsupportedFormatVersion(
                found: envelope.formatVersion,
                supported: Self.currentFormatVersion
            )

        }

        guard envelope.pluginID == pluginID else {

            throw FilePluginStorageError.namespaceMismatch(
                expected: pluginID,
                found: envelope.pluginID
            )

        }

        guard envelope.schemaVersion >= 0 else {

            throw FilePluginStorageError.corruptedStore(
                reason: "Store schemaVersion \(envelope.schemaVersion) is negative."
            )

        }

        guard PersistenceChecksum.isValidHexSHA256(envelope.checksumSHA256) else {

            throw FilePluginStorageError.corruptedStore(reason: "Store checksumSHA256 is malformed.")

        }

        guard envelope.entries.count <= limits.maxKeyCount else {

            throw FilePluginStorageError.keyCountLimitExceeded(
                actualCount: envelope.entries.count,
                limitCount: limits.maxKeyCount
            )

        }

        var decodedEntries: [String: Data] = [:]
        decodedEntries.reserveCapacity(envelope.entries.count)

        for (key, base64Value) in envelope.entries {

            guard let rawBytes = Data(base64Encoded: base64Value) else {

                throw FilePluginStorageError.corruptedStore(
                    reason: "Entry '\(key)' contains invalid Base64 data."
                )

            }
            decodedEntries[key] = rawBytes

        }

        let expectedChecksum = PersistenceChecksum.storeDigest(
            formatVersion: envelope.formatVersion,
            pluginID: envelope.pluginID,
            schemaVersion: envelope.schemaVersion,
            revision: envelope.revision,
            entries: decodedEntries
        )

        guard envelope.checksumSHA256 == expectedChecksum else {

            throw FilePluginStorageError.corruptedStore(
                reason: "SHA-256 integrity checksum mismatch."
            )

        }

        let totalPayloadBytes: Int
        do {

            totalPayloadBytes = try PersistenceValidation.validatedPayloadBytes(
                entries: decodedEntries,
                limits: limits
            )

        } catch let error as MacHooError {

            throw FilePluginStorageError.corruptedStore(
                reason: "Store contains invalid key: \(error.localizedDescription)"
            )

        } catch let error as FilePluginStorageError {

            if case .invalidKey(let key, let reason) = error {

                throw FilePluginStorageError.corruptedStore(
                    reason: "Store contains invalid key '\(key)': \(reason)"
                )

            }
            throw error

        }

        return LoadedStoreState(
            existsOnDisk: true,
            schemaVersion: envelope.schemaVersion,
            revision: envelope.revision,
            entries: decodedEntries,
            totalPayloadBytes: totalPayloadBytes,
            fileBytes: rawData.count
        )

    }

    private func commitLockedState(
        schemaVersion: Int,
        revision: UInt64,
        entries: [String: Data]
    ) throws {

        _ = try PersistenceValidation.validatedPayloadBytes(entries: entries, limits: limits)

        var encodedEntries: [String: String] = [:]
        encodedEntries.reserveCapacity(entries.count)
        for (key, value) in entries {

            encodedEntries[key] = value.base64EncodedString()

        }

        let checksum = PersistenceChecksum.storeDigest(
            formatVersion: Self.currentFormatVersion,
            pluginID: pluginID,
            schemaVersion: schemaVersion,
            revision: revision,
            entries: entries
        )

        let envelope = PersistedStoreEnvelope(
            formatVersion: Self.currentFormatVersion,
            pluginID: pluginID,
            schemaVersion: schemaVersion,
            revision: revision,
            entries: encodedEntries,
            checksumSHA256: checksum
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let serialized: Data
        do {

            serialized = try encoder.encode(envelope)

        } catch {

            throw FilePluginStorageError.ioFailure(
                operation: "encodeStore",
                underlyingDescription: error.localizedDescription
            )

        }

        guard serialized.count <= limits.maxFileBytes else {

            throw FilePluginStorageError.fileSizeLimitExceeded(
                actualBytes: serialized.count,
                limitBytes: limits.maxFileBytes
            )

        }

        try atomicWriteStoreFile(serialized)
        sweepStaleTempFilesLocked()

    }

    private func atomicWriteStoreFile(_ data: Data) throws {

        // SAFETY: Stage in the same directory with O_CREAT | O_EXCL | O_NOFOLLOW at 0600 so the
        // file never appears world-readable, cannot follow a pre-planted symlink, and stays on the
        // same filesystem mount so rename(2) is atomic.
        let tempPath = Self.tempFilePrefix + UUID().uuidString + Self.tempFileSuffix
        let flags    = O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC
        let fd       = retryOnEINTR {
            Darwin.openat(directoryFD, tempPath, flags, mode_t(0o600))
        }

        guard fd >= 0 else {

            throw FilePluginStorageError.ioFailure(
                operation: "createTempFile",
                underlyingDescription: Self.posixErrorDescription(errno)
            )

        }

        var committed = false
        var fdClosed  = false

        defer {
            if !fdClosed {

                _ = Darwin.close(fd)

            }
            if !committed {

                _ = Darwin.unlinkat(directoryFD, tempPath, 0)

            }
        }

        _ = Darwin.fchmod(fd, mode_t(0o600))

        try writeAllBytes(data, to: fd)
        try flushDescriptor(fd)

        fdClosed = true
        if Darwin.close(fd) != 0 {

            throw FilePluginStorageError.ioFailure(
                operation: "closeTempFile",
                underlyingDescription: Self.posixErrorDescription(errno)
            )

        }

        // Refuse to replace a target that was swapped to a symlink or directory.
        try verifyDirectoryIdentity()
        try Self.rejectUnsafeFileNode(at: storeFilePath, allowMissing: true)

        if Darwin.renameat(directoryFD, tempPath, directoryFD, Self.storeFileName) != 0 {

            throw FilePluginStorageError.ioFailure(
                operation: "renameStore",
                underlyingDescription: Self.posixErrorDescription(errno)
            )

        }

        committed = true
        flushParentDirectoryBestEffort()

    }

    private func writeAllBytes(_ data: Data, to fd: Int32) throws {

        try data.withUnsafeBytes { rawBuffer in

            guard let baseAddress = rawBuffer.baseAddress else { return }
            var offset    = 0
            var remaining = rawBuffer.count

            while remaining > 0 {

                let written = Darwin.write(fd, baseAddress.advanced(by: offset), remaining)
                if written < 0 {

                    if errno == EINTR { continue }
                    throw FilePluginStorageError.ioFailure(
                        operation: "writeTempFile",
                        underlyingDescription: Self.posixErrorDescription(errno)
                    )

                }
                if written == 0 {

                    throw FilePluginStorageError.ioFailure(
                        operation: "writeTempFile",
                        underlyingDescription: "Short write returned zero bytes."
                    )

                }

                offset    += written
                remaining -= written

            }

        }

    }

    private func flushDescriptor(_ fd: Int32) throws {

        // F_FULLFSYNC asks macOS/APFS to flush drive write caches before rename(2). Fall back to
        // POSIX fsync(2) on virtual or network filesystems that report ENOTSUP/EINVAL.
        let fullSync = retryOnEINTR { Darwin.fcntl(fd, F_FULLFSYNC) }
        if fullSync == 0 { return }

        let fullSyncError = errno
        if fullSyncError == ENOTSUP || fullSyncError == EINVAL || fullSyncError == ENOTTY {

            let posixSync = retryOnEINTR { Darwin.fsync(fd) }
            if posixSync != 0 {

                throw FilePluginStorageError.ioFailure(
                    operation: "fsyncTempFile",
                    underlyingDescription: Self.posixErrorDescription(errno)
                )

            }
            return

        }

        throw FilePluginStorageError.ioFailure(
            operation: "fullFsyncTempFile",
            underlyingDescription: Self.posixErrorDescription(fullSyncError)
        )

    }

    private func flushParentDirectoryBestEffort() {

        // Post-rename directory fsync improves crash durability without falsely reporting a
        // rollback failure after rename(2) has already atomically committed the new store inode.
        _ = retryOnEINTR { Darwin.fsync(directoryFD) }

    }

    private func sweepStaleTempFilesLocked() {

        // Safe exclusively while holding LOCK_EX: no other writer can own a live staging temp file.
        let fd = Darwin.openat(directoryFD, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return }
        guard let stream = Darwin.fdopendir(fd) else {

            _ = Darwin.close(fd)
            return

        }
        defer { Darwin.closedir(stream) }

        while let item = Darwin.readdir(stream) {

            let count = Int(item.pointee.d_namlen)
            guard count == Self.tempFilePrefix.utf8.count + 36 + Self.tempFileSuffix.utf8.count else { continue }
            let name = withUnsafeBytes(of: &item.pointee.d_name) { String(decoding: $0.prefix(count), as: UTF8.self) }
            guard name.hasPrefix(Self.tempFilePrefix), name.hasSuffix(Self.tempFileSuffix) else { continue }
            let token = name.dropFirst(Self.tempFilePrefix.count).dropLast(Self.tempFileSuffix.count)
            guard token.count == 36, UUID(uuidString: String(token)) != nil else { continue }
            var info = stat()
            if Darwin.fstatat(directoryFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) == S_IFREG {

                _ = Darwin.unlinkat(directoryFD, name, 0)

            }

        }

    }

    // MARK: - Private Directory Validation

    private static func validateAndPrepareDirectory(_ directory: URL) throws -> (String, FileHandle) {

        guard directory.isFileURL else {

            throw FilePluginStorageError.invalidDirectory(reason: "Storage directory URL must use the file:// scheme.")

        }

        let rawPath = directory.path(percentEncoded: false)
        guard rawPath.hasPrefix("/"), !rawPath.isEmpty, rawPath.utf8.count <= Int(PATH_MAX) else {

            throw FilePluginStorageError.invalidDirectory(
                reason: "Storage directory path must be an absolute path within \(PATH_MAX) bytes."
            )

        }

        for scalar in rawPath.unicodeScalars {

            if scalar.value < 0x20 || scalar.value == 0x7F {

                throw FilePluginStorageError.invalidDirectory(
                    reason: "Storage directory path must not contain ASCII control characters."
                )

            }

        }

        if directory.pathComponents.contains("..") {

            throw FilePluginStorageError.invalidDirectory(
                reason: "Storage directory path must not contain '..' traversal segments."
            )

        }

        // WARNING: POSIX lstat() follows a symlink if the path ends with a trailing slash. Strip
        // trailing slashes before inspecting the target node so symlink directories cannot slip past.
        var trimmedPath = rawPath
        while trimmedPath.count > 1 && trimmedPath.hasSuffix("/") {

            trimmedPath.removeLast()

        }

        guard trimmedPath != "/" else {

            throw FilePluginStorageError.invalidDirectory(
                reason: "Filesystem root '/' cannot be used as an isolated plugin storage directory."
            )

        }

        var info = stat()
        if Darwin.lstat(trimmedPath, &info) == 0 {

            let fileType = info.st_mode & S_IFMT
            if fileType == S_IFLNK {

                throw FilePluginStorageError.symlinkNotAllowed(path: trimmedPath)

            }
            guard fileType == S_IFDIR else {

                throw FilePluginStorageError.invalidDirectory(
                    reason: "Storage path exists and is not a directory."
                )

            }

        } else if errno == ENOENT {

            do {

                try FileManager.default.createDirectory(
                    at: URL(fileURLWithPath: trimmedPath, isDirectory: true),
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )

            } catch {

                throw FilePluginStorageError.ioFailure(
                    operation: "createDirectory",
                    underlyingDescription: error.localizedDescription
                )

            }

        } else {

            throw FilePluginStorageError.ioFailure(
                operation: "inspectDirectory",
                underlyingDescription: posixErrorDescription(errno)
            )

        }

        let dirFD = Darwin.open(trimmedPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else {

            let code = errno
            if code == ELOOP {

                throw FilePluginStorageError.symlinkNotAllowed(path: trimmedPath)

            }
            if code == ENOTDIR {

                throw FilePluginStorageError.invalidDirectory(reason: "Storage path is not a directory.")

            }
            throw FilePluginStorageError.ioFailure(
                operation: "openDirectory",
                underlyingDescription: posixErrorDescription(code)
            )

        }
        let handle = FileHandle(fileDescriptor: dirFD, closeOnDealloc: true)

        // Resolve canonical path via F_GETPATH so aliases such as /var vs /private/var map to the
        // exact same in-process lock key in ProcessLockTable.
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard Darwin.fcntl(dirFD, F_GETPATH, &pathBuffer) == 0 else {

            throw FilePluginStorageError.ioFailure(
                operation: "canonicalizeDirectory",
                underlyingDescription: posixErrorDescription(errno)
            )

        }

        let length        = pathBuffer.firstIndex(of: 0) ?? pathBuffer.count
        let canonicalPath = String(decoding: pathBuffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard !canonicalPath.isEmpty, canonicalPath != "/" else {

            throw FilePluginStorageError.invalidDirectory(reason: "Resolved storage directory path is invalid.")

        }

        return (canonicalPath, handle)

    }

    private static func rejectUnsafeFileNode(at path: String, allowMissing: Bool) throws {

        var info = stat()
        if Darwin.lstat(path, &info) == 0 {

            let fileType = info.st_mode & S_IFMT
            if fileType == S_IFLNK {

                throw FilePluginStorageError.symlinkNotAllowed(path: path)

            }
            guard fileType == S_IFREG else {

                throw FilePluginStorageError.invalidDirectory(
                    reason: "Storage node at '\(path)' exists and is not a regular file."
                )

            }

        } else if errno == ENOENT, allowMissing {

            return

        } else {

            throw FilePluginStorageError.ioFailure(
                operation: "inspectFile",
                underlyingDescription: posixErrorDescription(errno)
            )

        }

    }

    private static func posixErrorDescription(_ code: Int32) -> String {

        NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription

    }

    private func retryOnEINTR(_ call: () -> Int32) -> Int32 {

        while true {

            let result = call()
            if result < 0 && errno == EINTR { continue }
            return result

        }

    }

}

// MARK: - Private On-Disk Envelope

private struct PersistedStoreEnvelope: Codable {

    let formatVersion: Int
    let pluginID: String
    let schemaVersion: Int
    let revision: UInt64
    let entries: [String: String]
    let checksumSHA256: String

}

private struct LoadedStoreState {

    let existsOnDisk: Bool
    let schemaVersion: Int
    let revision: UInt64
    let entries: [String: Data]
    let totalPayloadBytes: Int
    let fileBytes: Int

}

// MARK: - Private In-Process Canonical Directory Lock Table

/// Shares one `NSLock` across all `FilePluginStorage` instances targeting the same canonical directory
/// while automatically pruning entries once the last storage handle is deallocated.
private final class ProcessLockTable: @unchecked Sendable {

    static let shared = ProcessLockTable()

    // SAFETY: `entries` is mutated and inspected exclusively while holding `tableLock`.
    private let tableLock = NSLock()
    private var entries: [String: WeakDirectoryLockBox] = [:]

    func acquireBox(for canonicalPath: String) -> DirectoryLockBox {

        tableLock.withLock {

            if let existing = entries[canonicalPath]?.value {

                return existing

            }

            let created = DirectoryLockBox(key: canonicalPath)
            entries[canonicalPath] = WeakDirectoryLockBox(value: created)
            return created

        }

    }

    func pruneIfDead(for canonicalPath: String) {

        tableLock.withLock {

            if entries[canonicalPath]?.value == nil {

                entries.removeValue(forKey: canonicalPath)

            }

        }

    }

}

private struct WeakDirectoryLockBox {

    weak var value: DirectoryLockBox?

}

private final class DirectoryLockBox: @unchecked Sendable {

    let key: String
    let lock = NSLock()

    init(key: String) {

        self.key = key

    }

    deinit {

        ProcessLockTable.shared.pruneIfDead(for: key)

    }

}
