import Darwin
import Foundation

// MARK: - Environment Keys

public extension MacHooSDK {

    /// The environment variable carrying the supervisor-assigned isolated data directory path for an extension.
    static let dataDirectoryEnvironmentKey = "MACHOO_DATA_DIR"

}

// MARK: - Legacy Import Types

/// Identifies the read-only legacy storage source migrated into `FilePluginStorage`.
public enum PluginStorageLegacySource: Sendable {

    /// Reads allowlisted keys strictly from the plugin's prefixed `UserDefaults` namespace
    /// (`"<namespacePrefix>.<pluginID>.<key>"`) without enumerating global preferences.
    case userDefaults(
        suiteName: String? = nil,
        namespacePrefix: String = "dev.machoo.plugin"
    )

    /// Reads allowlisted keys strictly from an injected `PluginStorage` bound to the same `pluginID`.
    case storage(any PluginStorage, identifier: String = "injected")

}

/// Controls how `FilePluginStorage.openEnvironmentStorage(...)` responds when `MACHOO_DATA_DIR` is absent.
///
/// Only an absent environment variable triggers this policy. An empty, malformed, relative, symlinked,
/// unwritable, foreign-namespace, or corrupted `MACHOO_DATA_DIR` always fails closed by throwing.
public enum PluginStorageMissingDirectoryPolicy: Sendable {

    /// Falls back to the legacy source's scoped storage (`UserDefaultsPluginStorage(pluginID:)` by default)
    /// for standalone development runs outside a host supervisor.
    case fallbackToLegacySource

    /// Falls back to a caller-supplied `PluginStorage` bound to the same `pluginID`.
    case fallbackToStorage(any PluginStorage)

    /// Fails closed by throwing `FilePluginStorageError.invalidDirectory` when `MACHOO_DATA_DIR` is unset.
    case failClosed

}

/// Configures an opt-in, plugin-ID-bound, allowlisted, insert-only legacy storage import.
public struct PluginStorageLegacyImportPlan: Sendable {

    // MARK: - Properties

    /// Monotonic import version (`>= 1`) recorded in the transactional receipt.
    public let importVersion: Int

    /// Explicit allowlist of namespace-local keys eligible for insert-only import.
    public let allowlistedKeys: Set<String>

    /// Optional portable backup schema used to validate legacy value types for declared keys.
    public let validationSchema: PluginBackupSchema?

    /// Optional keys explicitly excluded from import (for example disabled or machine-local keys).
    public let excludedKeys: Set<String>

    /// Read-only legacy storage source; defaults to the plugin's scoped `UserDefaultsPluginStorage`.
    public let source: PluginStorageLegacySource

    /// Optional upper bound on the target store's committed `schemaVersion`.
    ///
    /// When set, importing into a store whose `schemaVersion` exceeds this bound fails closed with
    /// `FilePluginStorageError.unsupportedSchemaVersion`, protecting newer stores during binary rollback.
    public let maxSupportedSchemaVersion: Int?

    /// Optional synchronous per-entry validation hook invoked inside the transaction before staging each legacy value.
    ///
    /// Throwing any error (including `CancellationError`) aborts and rolls back the entire import atomically.
    /// Callbacks must not re-enter `FilePluginStorage` on the same thread.
    public let validateEntry: (@Sendable (_ key: String, _ data: Data) throws -> Void)?

    // MARK: - Initialization

    /// Creates a legacy import plan for an explicit allowlist of namespace-local keys.
    ///
    /// - Parameters:
    ///   - allowlistedKeys: Namespace-local keys eligible for insert-only migration.
    ///   - excludedKeys: Optional keys excluded from import; defaults to `[]`.
    ///   - importVersion: Strictly positive monotonic import version (`>= 1`); defaults to `1`.
    ///   - source: Read-only legacy source; defaults to `.userDefaults()`.
    ///   - maxSupportedSchemaVersion: Optional maximum supported target store `schemaVersion`; defaults to `nil`.
    ///   - validateEntry: Optional synchronous per-entry validation hook; defaults to `nil`.
    public init(
        allowlistedKeys: Set<String>,
        excludedKeys: Set<String> = [],
        importVersion: Int = 1,
        source: PluginStorageLegacySource = .userDefaults(),
        maxSupportedSchemaVersion: Int? = nil,
        validateEntry: (@Sendable (_ key: String, _ data: Data) throws -> Void)? = nil
    ) {

        self.importVersion             = importVersion
        self.allowlistedKeys           = allowlistedKeys
        self.validationSchema          = nil
        self.excludedKeys              = excludedKeys
        self.source                    = source
        self.maxSupportedSchemaVersion = maxSupportedSchemaVersion
        self.validateEntry             = validateEntry

    }

    /// Creates a legacy import plan derived from `PluginBackupSchema` with schema-level type validation.
    ///
    /// - Parameters:
    ///   - schema: Portable preference schema declaring allowlisted keys and expected value categories.
    ///   - additionalAllowlistedKeys: Optional extra keys outside `schema` migrated as raw bytes; defaults to `[]`.
    ///   - disabledKeys: Optional keys excluded from import and left unevaluated; defaults to `[]`.
    ///   - importVersion: Strictly positive monotonic import version (`>= 1`); defaults to `1`.
    ///   - source: Read-only legacy source; defaults to `.userDefaults()`.
    ///   - maxSupportedSchemaVersion: Optional maximum supported target store `schemaVersion`; defaults to `nil`.
    ///   - validateEntry: Optional synchronous per-entry validation hook; defaults to `nil`.
    public init(
        schema: PluginBackupSchema,
        additionalAllowlistedKeys: Set<String> = [],
        disabledKeys: Set<String> = [],
        importVersion: Int = 1,
        source: PluginStorageLegacySource = .userDefaults(),
        maxSupportedSchemaVersion: Int? = nil,
        validateEntry: (@Sendable (_ key: String, _ data: Data) throws -> Void)? = nil
    ) {

        self.importVersion             = importVersion
        self.allowlistedKeys           = schema.allKeys.union(additionalAllowlistedKeys)
        self.validationSchema          = schema
        self.excludedKeys              = disabledKeys
        self.source                    = source
        self.maxSupportedSchemaVersion = maxSupportedSchemaVersion
        self.validateEntry             = validateEntry

    }

}

/// Persists versioned metadata inside `FilePluginStorage` recording completed legacy storage imports.
public struct PluginStorageLegacyImportReceipt: Sendable, Hashable, Codable {

    // MARK: - Constants

    /// Identifies the current persisted receipt format version.
    public static let currentFormatVersion = 1

    // MARK: - Properties

    /// Identifies the serialized receipt envelope format version.
    public let formatVersion: Int

    /// Identifies the owning plugin namespace in validated reverse-DNS format.
    public let pluginID: String

    /// Records the highest monotonic `importVersion` committed for this store (`>= 1`).
    public let importVersion: Int

    /// Records the target store's `schemaVersion` observed when this receipt was committed.
    public let storeSchemaVersion: Int

    /// Identifies the legacy source flavor used for the most recent committed import step.
    public let sourceIdentifier: String

    /// Lists every allowlisted key cumulatively evaluated through `importVersion`, sorted by UTF-8 byte order.
    public let evaluatedKeys: [String]

    /// Lists the keys inserted from legacy storage during the most recent committed import step, sorted by UTF-8 byte order.
    public let importedKeys: [String]

    // MARK: - Initialization

    /// Creates a legacy import receipt value.
    ///
    /// - Parameters:
    ///   - formatVersion: Receipt format version; defaults to `currentFormatVersion`.
    ///   - pluginID: Owning plugin identifier.
    ///   - importVersion: Committed monotonic import version (`>= 1`).
    ///   - storeSchemaVersion: Target store `schemaVersion` observed at commit time.
    ///   - sourceIdentifier: Canonical identifier for the legacy source.
    ///   - evaluatedKeys: Cumulative allowlisted keys evaluated through `importVersion`.
    ///   - importedKeys: Keys inserted during the most recent committed import step.
    public init(
        formatVersion: Int = PluginStorageLegacyImportReceipt.currentFormatVersion,
        pluginID: String,
        importVersion: Int,
        storeSchemaVersion: Int,
        sourceIdentifier: String,
        evaluatedKeys: [String],
        importedKeys: [String]
    ) {

        self.formatVersion      = formatVersion
        self.pluginID           = pluginID
        self.importVersion      = importVersion
        self.storeSchemaVersion = storeSchemaVersion
        self.sourceIdentifier   = sourceIdentifier
        self.evaluatedKeys      = evaluatedKeys
        self.importedKeys       = importedKeys

    }

}

/// Describes the transactional outcome of `FilePluginStorage.importLegacyStorage(using:)`.
public enum PluginStorageLegacyImportOutcome: String, Sendable, Hashable, Codable {

    /// Performed the first legacy import for this store and committed a new receipt atomically.
    case imported

    /// Upgraded an existing receipt to a higher `importVersion` and committed any newly allowlisted keys atomically.
    case upgraded

    /// Found an existing valid receipt at or above the requested `importVersion` and performed zero writes.
    case alreadyImported

}

/// Summarizes the result of executing `FilePluginStorage.importLegacyStorage(using:)`.
public struct PluginStorageLegacyImportReport: Sendable, Hashable {

    /// Transactional outcome of the import attempt.
    public let outcome: PluginStorageLegacyImportOutcome

    /// Committed legacy import receipt after the call completed.
    public let receipt: PluginStorageLegacyImportReceipt

    /// Keys inserted from legacy storage during this call (empty when `outcome == .alreadyImported`).
    public let importedKeys: Set<String>

    /// Allowlisted keys skipped during this call because the target store already held a value.
    public let preservedExistingKeys: Set<String>

    /// Allowlisted keys skipped during an upgrade because an earlier import version had already evaluated them.
    public let skippedPreviouslyEvaluatedKeys: Set<String>

    /// Allowlisted keys absent from both the target store and the legacy source during this call.
    public let missingSourceKeys: Set<String>

    /// Indicates whether this call committed a new or upgraded receipt to disk.
    public var didCommitReceipt: Bool { outcome != .alreadyImported }

    /// Creates a legacy import report.
    public init(
        outcome: PluginStorageLegacyImportOutcome,
        receipt: PluginStorageLegacyImportReceipt,
        importedKeys: Set<String>,
        preservedExistingKeys: Set<String>,
        skippedPreviouslyEvaluatedKeys: Set<String>,
        missingSourceKeys: Set<String>
    ) {

        self.outcome                        = outcome
        self.receipt                        = receipt
        self.importedKeys                   = importedKeys
        self.preservedExistingKeys          = preservedExistingKeys
        self.skippedPreviouslyEvaluatedKeys = skippedPreviouslyEvaluatedKeys
        self.missingSourceKeys              = missingSourceKeys

    }

}

/// Pairs an opened `FilePluginStorage` with its optional transactional legacy import report.
public struct FilePluginStorageOpenResult: Sendable {

    /// Opened, integrity-verified `FilePluginStorage` bound to `MACHOO_DATA_DIR`.
    public let storage: FilePluginStorage

    /// Import report returned when an import plan was supplied; otherwise `nil`.
    public let importReport: PluginStorageLegacyImportReport?

    /// Creates an environment open result.
    public init(storage: FilePluginStorage, importReport: PluginStorageLegacyImportReport?) {

        self.storage      = storage
        self.importReport = importReport

    }

}

/// Describes the storage handle resolved from `MACHOO_DATA_DIR` or a standalone development fallback.
public struct PluginStorageEnvironmentResolution: Sendable {

    /// Distinguishes supervised file-backed persistence from standalone development fallback.
    public enum Mode: Sendable, Hashable {

        /// Opened `FilePluginStorage` at the supervisor-supplied `MACHOO_DATA_DIR`.
        case fileStorage(directoryURL: URL)

        /// `MACHOO_DATA_DIR` was absent from the environment and resolved via `PluginStorageMissingDirectoryPolicy`.
        case standaloneFallback

    }

    /// Ready-to-use `PluginStorage` handle suitable for passing directly to `MacHooOutOfProcessRunner`.
    public let storage: any PluginStorage

    /// Underlying `FilePluginStorage` when `mode` is `.fileStorage`; `nil` on `.standaloneFallback`.
    public let fileStorage: FilePluginStorage?

    /// Resolution mode distinguishing supervised persistence from standalone fallback.
    public let mode: Mode

    /// Transactional legacy import report when `importPlan` ran against `FilePluginStorage`; otherwise `nil`.
    public let importReport: PluginStorageLegacyImportReport?

    /// Creates a storage environment resolution.
    public init(
        storage: any PluginStorage,
        fileStorage: FilePluginStorage?,
        mode: Mode,
        importReport: PluginStorageLegacyImportReport?
    ) {

        self.storage      = storage
        self.fileStorage  = fileStorage
        self.mode         = mode
        self.importReport = importReport

    }

}

// MARK: - FilePluginStorage Environment Open & Legacy Import

public extension FilePluginStorage {

    /// Reserves the namespace-local storage key holding the versioned `PluginStorageLegacyImportReceipt`.
    static let legacyImportReceiptKey = "__machoo.storage.legacy_import.receipt"

    /// Opens `FilePluginStorage` at the supervisor-supplied `MACHOO_DATA_DIR`, returning `nil` only when unset.
    ///
    /// Validates `pluginID`, `limits`, and `importPlan` up front so configuration errors never stay hidden
    /// in standalone development. When `MACHOO_DATA_DIR` is present in `environment`, every invalid path,
    /// symlink, namespace mismatch, store corruption, or import error fails closed by throwing.
    ///
    /// - Parameters:
    ///   - pluginID: Strict reverse-DNS identifier of the owning plugin.
    ///   - environment: Process environment dictionary to inspect; defaults to `ProcessInfo.processInfo.environment`.
    ///   - limits: Bounded key, value, count, payload, and file size limits; defaults to `.default`.
    ///   - importPlan: Optional opt-in legacy import plan executed atomically after opening; defaults to `nil`.
    /// - Returns: A `FilePluginStorageOpenResult` when `MACHOO_DATA_DIR` is set, or `nil` when unset.
    /// - Throws: `FilePluginStorageError`, `MacHooError`, or any error thrown by `importPlan.validateEntry`.
    static func openFromEnvironment(
        pluginID: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        limits: FilePluginStorageLimits = .default,
        importPlan: PluginStorageLegacyImportPlan? = nil
    ) throws -> FilePluginStorageOpenResult? {

        try PersistenceValidation.validateNamespace(pluginID)
        try limits.validate()
        let validatedPlan = try importPlan.map {
            try ValidatedLegacyImportPlan(plan: $0, pluginID: pluginID, limits: limits)
        }

        guard let rawPath = environment[MacHooSDK.dataDirectoryEnvironmentKey] else {

            return nil

        }

        let directoryURL = try LegacyImportValidation.validateEnvironmentDirectoryPath(rawPath)
        let storage      = try FilePluginStorage(pluginID: pluginID, directory: directoryURL, limits: limits)

        if let validatedPlan {

            let report = try storage.executeLegacyImport(using: validatedPlan)
            return FilePluginStorageOpenResult(storage: storage, importReport: report)

        }

        // Verify on-disk integrity even without an import plan so corrupt stores fail closed at startup.
        _ = try storage.verifyIntegrity()
        return FilePluginStorageOpenResult(storage: storage, importReport: nil)

    }

    /// Resolves `FilePluginStorage` at `MACHOO_DATA_DIR` or applies `missingDirectoryPolicy` when unset.
    ///
    /// Designed for direct consumption at out-of-process runner initialization. An absent `MACHOO_DATA_DIR`
    /// selects the configured standalone fallback; any present but invalid `MACHOO_DATA_DIR`, corrupt store,
    /// or failed legacy import fails closed and never falls back silently.
    ///
    /// - Parameters:
    ///   - pluginID: Strict reverse-DNS identifier of the owning plugin.
    ///   - environment: Process environment dictionary to inspect; defaults to `ProcessInfo.processInfo.environment`.
    ///   - limits: Bounded key, value, count, payload, and file size limits; defaults to `.default`.
    ///   - importPlan: Optional opt-in legacy import plan executed when `MACHOO_DATA_DIR` is set; defaults to `nil`.
    ///   - missingDirectoryPolicy: Standalone behavior when `MACHOO_DATA_DIR` is absent; defaults to `.fallbackToLegacySource`.
    /// - Returns: A `PluginStorageEnvironmentResolution` carrying the ready-to-use `PluginStorage`.
    /// - Throws: `FilePluginStorageError`, `MacHooError`, or any error thrown by `importPlan.validateEntry`.
    static func openEnvironmentStorage(
        pluginID: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        limits: FilePluginStorageLimits = .default,
        importPlan: PluginStorageLegacyImportPlan? = nil,
        missingDirectoryPolicy: PluginStorageMissingDirectoryPolicy = .fallbackToLegacySource
    ) throws -> PluginStorageEnvironmentResolution {

        // Validate custom fallback ownership up front so misconfigured fallbacks fail even under a supervisor.
        if case .fallbackToStorage(let customFallback) = missingDirectoryPolicy {

            try PersistenceValidation.validateNamespace(pluginID)
            guard customFallback.pluginID == pluginID else {

                throw FilePluginStorageError.namespaceMismatch(
                    expected: pluginID,
                    found: customFallback.pluginID
                )

            }

        }

        if let opened = try openFromEnvironment(
            pluginID: pluginID,
            environment: environment,
            limits: limits,
            importPlan: importPlan
        ) {

            return PluginStorageEnvironmentResolution(
                storage: opened.storage,
                fileStorage: opened.storage,
                mode: .fileStorage(directoryURL: opened.storage.directoryURL),
                importReport: opened.importReport
            )

        }

        switch missingDirectoryPolicy {
        case .fallbackToLegacySource:
            let fallbackStorage: any PluginStorage
            if let source = importPlan?.source {

                switch source {
                case .userDefaults(let suiteName, let namespacePrefix):
                    fallbackStorage = UserDefaultsPluginStorage(
                        pluginID: pluginID,
                        suiteName: suiteName,
                        namespacePrefix: namespacePrefix
                    )
                case .storage(let injected, _):
                    fallbackStorage = injected
                }

            } else {

                fallbackStorage = UserDefaultsPluginStorage(pluginID: pluginID)

            }
            return PluginStorageEnvironmentResolution(
                storage: fallbackStorage,
                fileStorage: nil,
                mode: .standaloneFallback,
                importReport: nil
            )

        case .fallbackToStorage(let customFallback):
            return PluginStorageEnvironmentResolution(
                storage: customFallback,
                fileStorage: nil,
                mode: .standaloneFallback,
                importReport: nil
            )

        case .failClosed:
            throw FilePluginStorageError.invalidDirectory(
                reason: "Environment variable '\(MacHooSDK.dataDirectoryEnvironmentKey)' is not set."
            )
        }

    }

    /// Runs an atomic, idempotent, allowlisted, insert-only migration from legacy storage into this store.
    ///
    /// Legacy storage is read-only and preserved untouched. All inserted entries and the versioned
    /// `PluginStorageLegacyImportReceipt` commit inside a single `FilePluginStorage.transaction(_:)`,
    /// rolling back completely on any validation, quota, cancellation, or I/O error.
    ///
    /// - Parameter plan: Validated allowlist, version, legacy source, and optional validation rules.
    /// - Returns: A `PluginStorageLegacyImportReport` describing committed, preserved, skipped, and missing keys.
    /// - Throws: `FilePluginStorageError`, `MacHooError`, or any error thrown by `plan.validateEntry`.
    @discardableResult
    func importLegacyStorage(
        using plan: PluginStorageLegacyImportPlan
    ) throws -> PluginStorageLegacyImportReport {

        let validated = try ValidatedLegacyImportPlan(plan: plan, pluginID: pluginID, limits: limits)
        return try executeLegacyImport(using: validated)

    }

    /// Reads and validates the committed legacy import receipt stored in this `FilePluginStorage`, if any.
    ///
    /// - Returns: The verified `PluginStorageLegacyImportReceipt`, or `nil` when no legacy import has committed.
    /// - Throws: `FilePluginStorageError` if the store or receipt is corrupted, mismatched, or uses an unsupported format.
    func legacyImportReceipt() throws -> PluginStorageLegacyImportReceipt? {

        try readTransaction { snapshot in

            guard let rawReceipt = try snapshot.data(forKey: Self.legacyImportReceiptKey) else {

                return nil

            }
            return try LegacyImportValidation.decodeAndValidateReceipt(
                from: rawReceipt,
                expectedPluginID: pluginID,
                currentStoreSchemaVersion: snapshot.schemaVersion,
                limits: limits
            )

        }

    }

    // MARK: - Private Import Execution

    private func executeLegacyImport(
        using validated: ValidatedLegacyImportPlan
    ) throws -> PluginStorageLegacyImportReport {

        if case .storage(let injected, _) = validated.source,
           let fileSource = injected as? FilePluginStorage,
           fileSource.directoryURL == directoryURL
        {

            throw FilePluginStorageError.invalidMigrationPlan(
                reason: "Legacy import source cannot reference the same canonical FilePluginStorage directory."
            )

        }

        // Step 1: Shared read fast-path checks integrity, schema ceiling, and receipt without taking LOCK_EX
        // or reading UserDefaults on steady-state launches where the receipt is already up to date.
        enum FastPathDecision {

            case alreadyImported(PluginStorageLegacyImportReceipt)
            case needsImport(candidateKeys: [String])

        }

        let decision: FastPathDecision = try readTransaction { snapshot in

            if let maxSchema = validated.maxSupportedSchemaVersion, snapshot.schemaVersion > maxSchema {

                throw FilePluginStorageError.unsupportedSchemaVersion(
                    found: snapshot.schemaVersion,
                    maxSupported: maxSchema
                )

            }

            let existingReceipt: PluginStorageLegacyImportReceipt?
            if let rawReceipt = try snapshot.data(forKey: Self.legacyImportReceiptKey) {

                existingReceipt = try LegacyImportValidation.decodeAndValidateReceipt(
                    from: rawReceipt,
                    expectedPluginID: pluginID,
                    currentStoreSchemaVersion: snapshot.schemaVersion,
                    limits: limits
                )

            } else {

                existingReceipt = nil

            }

            if let existingReceipt, existingReceipt.importVersion >= validated.importVersion {

                return .alreadyImported(existingReceipt)

            }

            let priorEvaluated = Set(existingReceipt?.evaluatedKeys ?? [])
            var candidateKeys: [String] = []
            candidateKeys.reserveCapacity(validated.sortedAllowlistedKeys.count)

            for key in validated.sortedAllowlistedKeys {

                guard !priorEvaluated.contains(key) else { continue }
                guard !(try snapshot.contains(key: key)) else { continue }
                candidateKeys.append(key)

            }

            return .needsImport(candidateKeys: candidateKeys)

        }

        let candidateKeys: [String]
        switch decision {
        case .alreadyImported(let existingReceipt):
            return PluginStorageLegacyImportReport(
                outcome: .alreadyImported,
                receipt: existingReceipt,
                importedKeys: [],
                preservedExistingKeys: [],
                skippedPreviouslyEvaluatedKeys: [],
                missingSourceKeys: []
            )
        case .needsImport(let keys):
            candidateKeys = keys
        }

        // Step 2: Read candidate entries from the read-only legacy source OUTSIDE target's storage lock.
        // FilePluginStorage forbids nested same-thread locks across sibling instances, so reading an
        // injected FilePluginStorage source here avoids lockFailed while still verifying source integrity.
        let stagedSourceValues = try readCandidateEntriesFromLegacySource(
            validated.source,
            candidateKeys: candidateKeys
        )

        // Step 3: Double-check under LOCK_EX inside a single atomic transaction so concurrent importers
        // serialize cleanly, pre-existing target entries stay untouched, and any error rolls back fully.
        return try transaction { tx in

            if let maxSchema = validated.maxSupportedSchemaVersion, tx.schemaVersion > maxSchema {

                throw FilePluginStorageError.unsupportedSchemaVersion(
                    found: tx.schemaVersion,
                    maxSupported: maxSchema
                )

            }

            let existingReceipt: PluginStorageLegacyImportReceipt?
            if let rawReceipt = try tx.data(forKey: Self.legacyImportReceiptKey) {

                existingReceipt = try LegacyImportValidation.decodeAndValidateReceipt(
                    from: rawReceipt,
                    expectedPluginID: pluginID,
                    currentStoreSchemaVersion: tx.schemaVersion,
                    limits: limits
                )

            } else {

                existingReceipt = nil

            }

            if let existingReceipt, existingReceipt.importVersion >= validated.importVersion {

                return PluginStorageLegacyImportReport(
                    outcome: .alreadyImported,
                    receipt: existingReceipt,
                    importedKeys: [],
                    preservedExistingKeys: [],
                    skippedPreviouslyEvaluatedKeys: [],
                    missingSourceKeys: []
                )

            }

            let effectivePriorEvaluated = Set(existingReceipt?.evaluatedKeys ?? [])
            var importedKeys            = Set<String>()
            var preservedExistingKeys   = Set<String>()
            var skippedEvaluatedKeys    = Set<String>()
            var missingSourceKeys       = Set<String>()

            for key in validated.sortedAllowlistedKeys {

                if effectivePriorEvaluated.contains(key) {

                    skippedEvaluatedKeys.insert(key)
                    continue

                }

                if try tx.contains(key: key) {

                    preservedExistingKeys.insert(key)
                    continue

                }

                guard let rawData = stagedSourceValues[key] else {

                    missingSourceKeys.insert(key)
                    continue

                }

                if let expectedKind = validated.schemaKinds[key] {

                    try PersistenceValidation.validateBackupValue(
                        rawData,
                        forKey: key,
                        kind: expectedKind,
                        limits: limits
                    )

                }

                if let validateEntry = validated.validateEntry {

                    try validateEntry(key, rawData)

                }

                try tx.setData(rawData, forKey: key)
                importedKeys.insert(key)

            }

            let cumulativeEvaluated = effectivePriorEvaluated
                .union(validated.sortedAllowlistedKeys)
                .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            let sortedImported = importedKeys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }

            let receipt = PluginStorageLegacyImportReceipt(
                formatVersion: PluginStorageLegacyImportReceipt.currentFormatVersion,
                pluginID: pluginID,
                importVersion: validated.importVersion,
                storeSchemaVersion: tx.schemaVersion,
                sourceIdentifier: validated.sourceIdentifier,
                evaluatedKeys: cumulativeEvaluated,
                importedKeys: sortedImported
            )

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let encodedReceipt: Data
            do {

                encodedReceipt = try encoder.encode(receipt)

            } catch {

                throw FilePluginStorageError.ioFailure(
                    operation: "encodeLegacyImportReceipt",
                    underlyingDescription: error.localizedDescription
                )

            }

            try tx.setData(encodedReceipt, forKey: Self.legacyImportReceiptKey)

            return PluginStorageLegacyImportReport(
                outcome: existingReceipt == nil ? .imported : .upgraded,
                receipt: receipt,
                importedKeys: importedKeys,
                preservedExistingKeys: preservedExistingKeys,
                skippedPreviouslyEvaluatedKeys: skippedEvaluatedKeys,
                missingSourceKeys: missingSourceKeys
            )

        }

    }

    private func readCandidateEntriesFromLegacySource(
        _ source: PluginStorageLegacySource,
        candidateKeys: [String]
    ) throws -> [String: Data] {

        switch source {
        case .userDefaults(let suiteName, let namespacePrefix):
            guard !candidateKeys.isEmpty else { return [:] }

            let defaults: UserDefaults
            if let suiteName {

                guard let resolved = UserDefaults(suiteName: suiteName) else {

                    throw FilePluginStorageError.invalidMigrationPlan(
                        reason: "Unable to resolve UserDefaults suite '\(suiteName)'."
                    )

                }
                defaults = resolved

            } else {

                defaults = .standard

            }

            // Query ONLY exact plugin-prefixed allowlisted keys; never call dictionaryRepresentation().
            var staged: [String: Data] = [:]
            staged.reserveCapacity(candidateKeys.count)
            let keyPrefix   = "\(namespacePrefix).\(pluginID)."
            var stagedBytes = 0

            for key in candidateKeys {

                guard let rawObject = defaults.object(forKey: keyPrefix + key) else { continue }
                guard let rawData = rawObject as? Data else {

                    throw FilePluginStorageError.corruptedStore(
                        reason: "Legacy UserDefaults entry for key '\(key)' is not encoded Data."
                    )

                }
                try Self.accumulateBoundedCandidate(
                    rawData,
                    forKey: key,
                    limits: limits,
                    stagedBytes: &stagedBytes,
                    staged: &staged
                )

            }

            return staged

        case .storage(let injected, _):
            if let fileSource = injected as? FilePluginStorage {

                // Always run readTransaction so corrupted FilePluginStorage sources fail closed rather
                // than collapsing to nil through the non-throwing PluginStorage.data(forKey:) shim.
                return try fileSource.readTransaction { snapshot in

                    var staged: [String: Data] = [:]
                    staged.reserveCapacity(candidateKeys.count)
                    var stagedBytes = 0

                    for key in candidateKeys {

                        if let rawData = try snapshot.data(forKey: key) {

                            try Self.accumulateBoundedCandidate(
                                rawData,
                                forKey: key,
                                limits: limits,
                                stagedBytes: &stagedBytes,
                                staged: &staged
                            )

                        }

                    }
                    return staged

                }

            }

            guard !candidateKeys.isEmpty else { return [:] }
            var staged: [String: Data] = [:]
            staged.reserveCapacity(candidateKeys.count)
            var stagedBytes = 0

            for key in candidateKeys {

                if let rawData = injected.data(forKey: key) {

                    try Self.accumulateBoundedCandidate(
                        rawData,
                        forKey: key,
                        limits: limits,
                        stagedBytes: &stagedBytes,
                        staged: &staged
                    )

                }

            }

            return staged
        }

    }

    private static func accumulateBoundedCandidate(
        _ rawData: Data,
        forKey key: String,
        limits: FilePluginStorageLimits,
        stagedBytes: inout Int,
        staged: inout [String: Data]
    ) throws {

        // Fail fast before collecting multiple oversized legacy entries into RAM.
        guard rawData.count <= limits.maxValueBytes else {

            throw FilePluginStorageError.valueSizeLimitExceeded(
                key: key,
                actualBytes: rawData.count,
                limitBytes: limits.maxValueBytes
            )

        }

        let (entryBytes, entryOverflow) = key.utf8.count.addingReportingOverflow(rawData.count)
        let (projected, sumOverflow)    = stagedBytes.addingReportingOverflow(entryBytes)
        guard !entryOverflow, !sumOverflow, projected <= limits.maxTotalPayloadBytes else {

            throw FilePluginStorageError.totalPayloadLimitExceeded(
                actualBytes: (entryOverflow || sumOverflow) ? Int.max : projected,
                limitBytes: limits.maxTotalPayloadBytes
            )

        }

        stagedBytes = projected
        staged[key] = rawData

    }

}

// MARK: - Private Validation Helpers

private struct ReceiptFormatProbe: Decodable {

    let formatVersion: Int

}

private struct ValidatedLegacyImportPlan: Sendable {

    let importVersion: Int
    let sortedAllowlistedKeys: [String]
    let schemaKinds: [String: BackupValueKind]
    let source: PluginStorageLegacySource
    let sourceIdentifier: String
    let maxSupportedSchemaVersion: Int?
    let validateEntry: (@Sendable (_ key: String, _ data: Data) throws -> Void)?

    init(
        plan: PluginStorageLegacyImportPlan,
        pluginID: String,
        limits: FilePluginStorageLimits
    ) throws {

        guard plan.importVersion >= 1 else {

            throw FilePluginStorageError.invalidMigrationPlan(
                reason: "Legacy importVersion must be >= 1; found \(plan.importVersion)."
            )

        }

        if let maxSchema = plan.maxSupportedSchemaVersion, maxSchema < 0 {

            throw FilePluginStorageError.invalidMigrationPlan(
                reason: "maxSupportedSchemaVersion must be non-negative; found \(maxSchema)."
            )

        }

        let resolvedSchemaKinds: [String: BackupValueKind]
        if let schema = plan.validationSchema {

            resolvedSchemaKinds = try PersistenceValidation.resolveBackupSchema(schema, limits: limits)

        } else {

            resolvedSchemaKinds = [:]

        }

        for key in plan.allowlistedKeys {

            try PersistenceValidation.validateKey(key, limits: limits)
            if key == FilePluginStorage.legacyImportReceiptKey {

                throw FilePluginStorageError.invalidKey(
                    key: key,
                    reason: "Reserved legacy import receipt key cannot be allowlisted."
                )

            }

        }

        for key in plan.excludedKeys {

            try PersistenceValidation.validateKey(key, limits: limits)

        }

        let resolvedSourceID: String
        switch plan.source {
        case .userDefaults(let suiteName, let namespacePrefix):
            try LegacyImportValidation.validateIdentifier(namespacePrefix, field: "namespacePrefix")
            if let suiteName {

                try LegacyImportValidation.validateSuiteName(suiteName)
                guard UserDefaults(suiteName: suiteName) != nil else {

                    throw FilePluginStorageError.invalidMigrationPlan(
                        reason: "Unable to resolve UserDefaults suite '\(suiteName)'."
                    )

                }

            }
            resolvedSourceID = "user_defaults"

        case .storage(let injected, let identifier):
            guard injected.pluginID == pluginID else {

                throw FilePluginStorageError.namespaceMismatch(
                    expected: pluginID,
                    found: injected.pluginID
                )

            }
            try LegacyImportValidation.validateIdentifier(identifier, field: "sourceIdentifier")
            resolvedSourceID = identifier
        }

        let effectiveKeys = plan.allowlistedKeys
            .subtracting(plan.excludedKeys)
            .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }

        self.importVersion             = plan.importVersion
        self.sortedAllowlistedKeys     = effectiveKeys
        self.schemaKinds               = resolvedSchemaKinds
        self.source                    = plan.source
        self.sourceIdentifier          = resolvedSourceID
        self.maxSupportedSchemaVersion = plan.maxSupportedSchemaVersion
        self.validateEntry             = plan.validateEntry

    }

}

private enum LegacyImportValidation {

    static func validateEnvironmentDirectoryPath(_ rawPath: String) throws -> URL {

        guard !rawPath.isEmpty, !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {

            throw FilePluginStorageError.invalidDirectory(
                reason: "Environment variable '\(MacHooSDK.dataDirectoryEnvironmentKey)' must not be empty."
            )

        }

        for scalar in rawPath.unicodeScalars {

            if scalar.value < 0x20 || scalar.value == 0x7F {

                throw FilePluginStorageError.invalidDirectory(
                    reason: "Environment variable '\(MacHooSDK.dataDirectoryEnvironmentKey)' contains ASCII control characters."
                )

            }

        }

        // Validate leading '/' BEFORE URL(fileURLWithPath:) so relative paths and leading whitespace
        // can never silently resolve against the process current working directory.
        guard rawPath.hasPrefix("/"), rawPath.utf8.count <= Int(PATH_MAX) else {

            throw FilePluginStorageError.invalidDirectory(
                reason: "Environment variable '\(MacHooSDK.dataDirectoryEnvironmentKey)' must be an absolute path within \(PATH_MAX) bytes."
            )

        }

        if rawPath.split(separator: "/").contains("..") {

            throw FilePluginStorageError.invalidDirectory(
                reason: "Environment variable '\(MacHooSDK.dataDirectoryEnvironmentKey)' must not contain '..' traversal segments."
            )

        }

        var trimmed = rawPath
        while trimmed.count > 1 && trimmed.hasSuffix("/") {

            trimmed.removeLast()

        }

        guard trimmed != "/" else {

            throw FilePluginStorageError.invalidDirectory(
                reason: "Filesystem root '/' cannot be used as '\(MacHooSDK.dataDirectoryEnvironmentKey)'."
            )

        }

        return URL(fileURLWithPath: rawPath, isDirectory: true)

    }

    private static let forbiddenGlobalSuites: Set<String> = [
        UserDefaults.globalDomain,
        "NSGlobalDomain",
        "Apple Global Domain",
        ".GlobalPreferences",
        "kCFPreferencesAnyApplication"
    ]

    static func validateSuiteName(_ suiteName: String) throws {

        try validateIdentifier(suiteName, field: "suiteName")
        let normalized = suiteName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !forbiddenGlobalSuites.contains(normalized) else {

            throw FilePluginStorageError.invalidMigrationPlan(
                reason: "Global preference domain '\(suiteName)' cannot be used as a legacy import suite."
            )

        }

    }

    static func validateIdentifier(_ value: String, field: String) throws {

        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.utf8.count <= 128
        else {

            throw FilePluginStorageError.invalidMigrationPlan(
                reason: "Legacy import \(field) must be non-empty and at most 128 UTF-8 bytes."
            )

        }

        for scalar in value.unicodeScalars {

            if scalar.value < 0x20 || scalar.value == 0x7F {

                throw FilePluginStorageError.invalidMigrationPlan(
                    reason: "Legacy import \(field) must not contain ASCII control characters."
                )

            }

        }

    }

    static func decodeAndValidateReceipt(
        from rawData: Data,
        expectedPluginID: String,
        currentStoreSchemaVersion: Int,
        limits: FilePluginStorageLimits
    ) throws -> PluginStorageLegacyImportReceipt {

        let decoder = JSONDecoder()
        let probe: ReceiptFormatProbe
        do {

            probe = try decoder.decode(ReceiptFormatProbe.self, from: rawData)

        } catch {

            throw FilePluginStorageError.corruptedStore(
                reason: "Legacy import receipt is malformed: \(error.localizedDescription)"
            )

        }

        if probe.formatVersion > PluginStorageLegacyImportReceipt.currentFormatVersion {

            throw FilePluginStorageError.unsupportedFormatVersion(
                found: probe.formatVersion,
                supported: PluginStorageLegacyImportReceipt.currentFormatVersion
            )

        }

        guard probe.formatVersion == PluginStorageLegacyImportReceipt.currentFormatVersion else {

            throw FilePluginStorageError.corruptedStore(
                reason: "Legacy import receipt formatVersion \(probe.formatVersion) is invalid."
            )

        }

        let receipt: PluginStorageLegacyImportReceipt
        do {

            receipt = try decoder.decode(PluginStorageLegacyImportReceipt.self, from: rawData)

        } catch {

            throw FilePluginStorageError.corruptedStore(
                reason: "Failed to decode legacy import receipt: \(error.localizedDescription)"
            )

        }

        guard receipt.pluginID == expectedPluginID else {

            throw FilePluginStorageError.namespaceMismatch(
                expected: expectedPluginID,
                found: receipt.pluginID
            )

        }

        guard receipt.importVersion >= 1 else {

            throw FilePluginStorageError.corruptedStore(
                reason: "Legacy import receipt importVersion \(receipt.importVersion) must be >= 1."
            )

        }

        guard receipt.storeSchemaVersion >= 0, receipt.storeSchemaVersion <= currentStoreSchemaVersion else {

            throw FilePluginStorageError.corruptedStore(
                reason: "Legacy import receipt storeSchemaVersion \(receipt.storeSchemaVersion) is incompatible with store schemaVersion \(currentStoreSchemaVersion)."
            )

        }

        do {

            try validateIdentifier(receipt.sourceIdentifier, field: "sourceIdentifier")

        } catch {

            throw FilePluginStorageError.corruptedStore(
                reason: "Legacy import receipt contains invalid sourceIdentifier."
            )

        }

        let evaluatedSet = try validateReceiptKeys(
            receipt.evaluatedKeys,
            label: "evaluatedKeys",
            limits: limits
        )
        let importedSet = try validateReceiptKeys(
            receipt.importedKeys,
            label: "importedKeys",
            limits: limits
        )

        guard importedSet.isSubset(of: evaluatedSet) else {

            throw FilePluginStorageError.corruptedStore(
                reason: "Legacy import receipt importedKeys must be a subset of evaluatedKeys."
            )

        }

        return receipt

    }

    private static func validateReceiptKeys(
        _ keys: [String],
        label: String,
        limits: FilePluginStorageLimits
    ) throws -> Set<String> {

        var unique = Set<String>()
        unique.reserveCapacity(keys.count)

        for key in keys {

            do {

                try PersistenceValidation.validateKey(key, limits: limits)

            } catch {

                throw FilePluginStorageError.corruptedStore(
                    reason: "Legacy import receipt \(label) contains invalid key '\(key)'."
                )

            }

            guard key != FilePluginStorage.legacyImportReceiptKey else {

                throw FilePluginStorageError.corruptedStore(
                    reason: "Legacy import receipt \(label) must not reference the reserved receipt key."
                )

            }

            guard unique.insert(key).inserted else {

                throw FilePluginStorageError.corruptedStore(
                    reason: "Legacy import receipt \(label) contains duplicate key '\(key)'."
                )

            }

        }

        return unique

    }

}
