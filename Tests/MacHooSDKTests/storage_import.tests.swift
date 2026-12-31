import Darwin
import Foundation
import MacHooSDK
import Testing

// MARK: - Test Fixtures & Isolated Helpers

private struct SampleLegacyPlugin: MacHooPlugin {

    let manifest: PluginManifest
    let backupSchema: PluginBackupSchema

    init(id: String = "com.example.importable", schema: PluginBackupSchema) {

        self.manifest = PluginManifest(
            id: id,
            name: "Importable Sample",
            version: "1.0.0",
            summary: "Sample plugin for legacy storage import tests",
            author: "Example"
        )
        self.backupSchema = schema

    }

}

private final class SpyPluginStorage: PluginStorage, @unchecked Sendable {

    let pluginID: String

    private let lock = NSLock()
    private var values: [String: Data]
    private var _readKeys: [String] = []
    private var _allKeysCallCount = 0
    private var _writeCount = 0
    private var _removeCount = 0
    private var _removeAllCount = 0

    init(pluginID: String, initialValues: [String: Data] = [:]) {

        self.pluginID = pluginID
        self.values   = initialValues

    }

    var readKeys: [String] { lock.withLock { _readKeys } }
    var allKeysCallCount: Int { lock.withLock { _allKeysCallCount } }
    var mutationCount: Int { lock.withLock { _writeCount + _removeCount + _removeAllCount } }

    func data(forKey key: String) -> Data? {

        lock.withLock {
            _readKeys.append(key)
            return values[key]
        }

    }

    func setData(_ data: Data?, forKey key: String) throws {

        lock.withLock {
            _writeCount += 1
            if let data {
                values[key] = data
            } else {
                values.removeValue(forKey: key)
            }
        }

    }

    func removeValue(forKey key: String) {

        lock.withLock {
            _removeCount += 1
            values.removeValue(forKey: key)
        }

    }

    func allKeys() -> Set<String> {

        lock.withLock {
            _allKeysCallCount += 1
            return Set(values.keys)
        }

    }

    func removeAll() {

        lock.withLock {
            _removeAllCount += 1
            values.removeAll()
        }

    }

    func snapshotValues() -> [String: Data] {

        lock.withLock { values }

    }

}

private func makeDisposableDirectory(prefix: String = "machoo-import") throws -> URL {

    let url = FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
        at: url,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
    )
    return url

}

private func removeDisposableDirectory(_ url: URL) {

    _ = chmod(url.path, 0o700)
    try? FileManager.default.removeItem(at: url)

}

private func makeDisposableSuiteName() -> String {

    "dev.machoo.tests.import.\(UUID().uuidString)"

}

private func removeDisposableSuite(_ suiteName: String) {

    UserDefaults().removePersistentDomain(forName: suiteName)

}

// MARK: - Legacy Storage Import Tests

@Suite("FilePluginStorage Environment Open & Legacy Import")
struct StorageLegacyImportTests {

    // MARK: - First-Time Migration & Disabled State

    @Test("Opens MACHOO_DATA_DIR, imports allowlisted UserDefaults keys including disabled state, and keeps legacy untouched")
    @MainActor
    func opensEnvironmentDirectoryAndMigratesAllowlistedUserDefaults() throws {

        let dir       = try makeDisposableDirectory()
        let suiteName = makeDisposableSuiteName()
        defer {
            removeDisposableDirectory(dir)
            removeDisposableSuite(suiteName)
        }

        let pluginID     = "com.example.feature"
        let siblingID    = "com.example.sibling"
        let legacyAlpha  = UserDefaultsPluginStorage(pluginID: pluginID, suiteName: suiteName)
        let legacyBeta   = UserDefaultsPluginStorage(pluginID: siblingID, suiteName: suiteName)
        let rawDefaults  = try #require(UserDefaults(suiteName: suiteName))

        // Persist an explicit disabled state (`enabled = false`), additional settings, and an unallowlisted key.
        try legacyAlpha.set(false, forKey: "enabled")
        try legacyAlpha.set(15, forKey: "threshold")
        try legacyAlpha.set("compact", forKey: "mode")
        try legacyAlpha.set(Data(), forKey: "empty_blob")
        try legacyAlpha.set("do-not-import", forKey: "machine_local_cache")

        // Seed sibling plugin and an unprefixed host/global-style key inside the same suite.
        try legacyBeta.set(true, forKey: "enabled")
        try legacyBeta.set(99, forKey: "threshold")
        rawDefaults.set(try JSONEncoder().encode("host-secret"), forKey: "global_host_key")

        let schema = PluginBackupSchema(
            boolKeys: ["enabled"],
            intKeys: ["threshold"],
            stringKeys: ["mode"],
            blobKeys: ["empty_blob"]
        )
        let dataDir = dir.appending(path: "plugin-data", directoryHint: .isDirectory)
        let env     = [MacHooSDK.dataDirectoryEnvironmentKey: dataDir.path]

        let resolved = try FilePluginStorage.openEnvironmentStorage(
            pluginID: pluginID,
            environment: env,
            importPlan: PluginStorageLegacyImportPlan(
                schema: schema,
                source: .userDefaults(suiteName: suiteName)
            )
        )

        let fileStorage = try #require(resolved.fileStorage)
        let report      = try #require(resolved.importReport)

        #expect(resolved.mode == .fileStorage(directoryURL: fileStorage.directoryURL))
        #expect(report.outcome == .imported)
        #expect(report.didCommitReceipt == true)
        #expect(report.importedKeys == ["enabled", "threshold", "mode", "empty_blob"])
        #expect(report.preservedExistingKeys.isEmpty)
        #expect(report.skippedPreviouslyEvaluatedKeys.isEmpty)
        #expect(report.missingSourceKeys.isEmpty)

        // Disabled state (`false`) and all allowlisted keys migrated faithfully.
        #expect(try fileStorage.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try fileStorage.readValue(forKey: "threshold", as: Int.self) == 15)
        #expect(try fileStorage.readValue(forKey: "mode", as: String.self) == "compact")
        #expect(try fileStorage.readValue(forKey: "empty_blob", as: Data.self) == Data())

        // Unallowlisted, sibling, and unprefixed keys were never imported.
        #expect(try fileStorage.readData(forKey: "machine_local_cache") == nil)
        #expect(try fileStorage.readData(forKey: "global_host_key") == nil)

        // Plugin schemaVersion stays 0 so plugin-owned migrations remain unaffected.
        #expect(try fileStorage.schemaVersion() == 0)

        // Receipt is persisted inside storage.json with no duplicate store file.
        let receipt = try #require(try fileStorage.legacyImportReceipt())
        #expect(receipt.formatVersion == PluginStorageLegacyImportReceipt.currentFormatVersion)
        #expect(receipt.pluginID == pluginID)
        #expect(receipt.importVersion == 1)
        #expect(receipt.storeSchemaVersion == 0)
        #expect(receipt.evaluatedKeys == ["empty_blob", "enabled", "mode", "threshold"])
        #expect(receipt.importedKeys == ["empty_blob", "enabled", "mode", "threshold"])

        let directoryEntries = Set(try FileManager.default.contentsOfDirectory(atPath: fileStorage.directoryURL.path))
        #expect(directoryEntries.isSubset(of: [FilePluginStorage.storeFileName, FilePluginStorage.lockFileName]))

        // Legacy UserDefaults storage remains completely untouched for rollback safety.
        #expect(try legacyAlpha.value(forKey: "enabled", as: Bool.self) == false)
        #expect(try legacyAlpha.value(forKey: "threshold", as: Int.self) == 15)
        #expect(try legacyAlpha.value(forKey: "machine_local_cache", as: String.self) == "do-not-import")
        #expect(try legacyBeta.value(forKey: "threshold", as: Int.self) == 99)

        // Directly consumable by MacHooOutOfProcessRunner without changing runner default.
        let plugin        = SampleLegacyPlugin(id: pluginID, schema: schema)
        let customRunner  = MacHooOutOfProcessRunner(plugin: plugin, storage: resolved.storage)
        let defaultRunner = MacHooOutOfProcessRunner(plugin: plugin)
        #expect(customRunner.storage is FilePluginStorage)
        #expect(defaultRunner.storage is UserDefaultsPluginStorage)

    }

    // MARK: - Pre-Existing Values & Disabled Keys Protection

    @Test("Preserves pre-existing target entries including disabled state and skips excluded keys")
    func preservesPreExistingValuesAndDisabledKeys() throws {

        let dir       = try makeDisposableDirectory()
        let suiteName = makeDisposableSuiteName()
        defer {
            removeDisposableDirectory(dir)
            removeDisposableSuite(suiteName)
        }

        let pluginID = "com.example.existing"
        let legacy   = UserDefaultsPluginStorage(pluginID: pluginID, suiteName: suiteName)
        try legacy.set(true, forKey: "enabled")
        try legacy.set("legacy-mode", forKey: "mode")
        try legacy.set(42, forKey: "threshold")
        try legacy.set(true, forKey: "excluded_flag")

        let target = try FilePluginStorage(pluginID: pluginID, directory: dir)
        try target.transaction { tx in
            // User already disabled the feature and chose a custom mode in the new store.
            try tx.set(false, forKey: "enabled")
            try tx.set("custom-mode", forKey: "mode")
        }

        let schema = PluginBackupSchema(
            boolKeys: ["enabled", "excluded_flag"],
            intKeys: ["threshold"],
            stringKeys: ["mode", "absent_in_source"]
        )

        let report = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                schema: schema,
                disabledKeys: ["excluded_flag"],
                source: .userDefaults(suiteName: suiteName)
            )
        )

        #expect(report.outcome == .imported)
        #expect(report.importedKeys == ["threshold"])
        #expect(report.preservedExistingKeys == ["enabled", "mode"])
        #expect(report.missingSourceKeys == ["absent_in_source"])

        // Pre-existing disabled state and mode stayed untouched.
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try target.readValue(forKey: "mode", as: String.self) == "custom-mode")
        #expect(try target.readValue(forKey: "threshold", as: Int.self) == 42)
        #expect(try target.readData(forKey: "excluded_flag") == nil)

        // Disabled key was not marked evaluated so a later version can opt it in.
        let receipt = try #require(try target.legacyImportReceipt())
        #expect(receipt.evaluatedKeys.contains("excluded_flag") == false)
        #expect(try legacy.value(forKey: "enabled", as: Bool.self) == true)

        // Upgrading to importVersion 2 without excluding `excluded_flag` imports it without touching `enabled`.
        let v2OptIn = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                schema: schema,
                importVersion: 2,
                source: .userDefaults(suiteName: suiteName)
            )
        )
        #expect(v2OptIn.outcome == .upgraded)
        #expect(v2OptIn.importedKeys == ["excluded_flag"])
        #expect(try target.readValue(forKey: "excluded_flag", as: Bool.self) == true)
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)

    }

    // MARK: - Idempotence & Anti-Resurrection

    @Test("Repeated import is idempotent, performs zero disk writes, skips source reads, and never resurrects deleted keys")
    func repeatedImportIsIdempotentAndProtectsEditsAndDeletions() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let pluginID = "com.example.idempotent"
        let spy      = SpyPluginStorage(
            pluginID: pluginID,
            initialValues: [
                "enabled": try JSONEncoder().encode(true),
                "label": try JSONEncoder().encode("legacy-label"),
                "unallowlisted": try JSONEncoder().encode("ignore")
            ]
        )

        let target = try FilePluginStorage(pluginID: pluginID, directory: dir)
        let plan   = PluginStorageLegacyImportPlan(
            allowlistedKeys: ["enabled", "label"],
            source: .storage(spy, identifier: "spy")
        )

        let first = try target.importLegacyStorage(using: plan)
        #expect(first.outcome == .imported)
        #expect(first.didCommitReceipt == true)
        #expect(spy.allKeysCallCount == 0)
        #expect(spy.mutationCount == 0)
        #expect(Set(spy.readKeys) == ["enabled", "label"])

        // User edits one key and deletes another in the new store while legacy keeps old values.
        try target.transaction { tx in
            try tx.set(false, forKey: "enabled")
            try tx.removeValue(forKey: "label")
        }
        let revisionAfterEdits = try target.verifyIntegrity().revision
        let readCountBefore    = spy.readKeys.count

        let repeated = try target.importLegacyStorage(using: plan)
        #expect(repeated.outcome == .alreadyImported)
        #expect(repeated.didCommitReceipt == false)
        #expect(repeated.importedKeys.isEmpty)
        #expect(try target.verifyIntegrity().revision == revisionAfterEdits)
        #expect(spy.readKeys.count == readCountBefore)
        #expect(spy.allKeysCallCount == 0)
        #expect(spy.mutationCount == 0)

        // Current entries and deletions remain protected.
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try target.readData(forKey: "label") == nil)

    }

    // MARK: - Missing vs Invalid MACHOO_DATA_DIR & Standalone Fallback

    @Test("Distinguishes absent MACHOO_DATA_DIR on standalone dev from invalid supplied locations failing closed")
    func missingVsInvalidEnvironmentDirectoryAndFallback() throws {

        let dir       = try makeDisposableDirectory()
        let suiteName = makeDisposableSuiteName()
        defer {
            removeDisposableDirectory(dir)
            removeDisposableSuite(suiteName)
        }

        let pluginID = "com.example.env"
        let plan     = PluginStorageLegacyImportPlan(
            allowlistedKeys: ["enabled"],
            source: .userDefaults(suiteName: suiteName)
        )

        // 1. Missing MACHOO_DATA_DIR: standalone dev returns nil from openFromEnvironment and falls back when opted in.
        #expect(try FilePluginStorage.openFromEnvironment(pluginID: pluginID, environment: [:], importPlan: plan) == nil)

        let fallback = try FilePluginStorage.openEnvironmentStorage(
            pluginID: pluginID,
            environment: [:],
            importPlan: plan,
            missingDirectoryPolicy: .fallbackToLegacySource
        )
        #expect(fallback.mode == .standaloneFallback)
        #expect(fallback.fileStorage == nil)
        #expect(fallback.importReport == nil)
        #expect(fallback.storage is UserDefaultsPluginStorage)
        #expect(fallback.storage.pluginID == pluginID)

        // Custom fallback storage must match pluginID.
        let customFallback = InMemoryPluginStorage(pluginID: pluginID)
        let customResolved = try FilePluginStorage.openEnvironmentStorage(
            pluginID: pluginID,
            environment: [:],
            importPlan: plan,
            missingDirectoryPolicy: .fallbackToStorage(customFallback)
        )
        #expect(customResolved.mode == .standaloneFallback)
        #expect(customResolved.storage is InMemoryPluginStorage)

        let wrongFallback = InMemoryPluginStorage(pluginID: "com.example.wrong")
        #expect(throws: FilePluginStorageError.namespaceMismatch(expected: pluginID, found: "com.example.wrong")) {
            _ = try FilePluginStorage.openEnvironmentStorage(
                pluginID: pluginID,
                environment: [:],
                importPlan: plan,
                missingDirectoryPolicy: .fallbackToStorage(wrongFallback)
            )
        }

        // failClosed policy rejects absent MACHOO_DATA_DIR explicitly.
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage.openEnvironmentStorage(
                pluginID: pluginID,
                environment: [:],
                importPlan: plan,
                missingDirectoryPolicy: .failClosed
            )
        }

        // 2. Invalid supplied MACHOO_DATA_DIR values MUST fail closed even with .fallbackToLegacySource.
        let regularFile = dir.appending(path: "not-a-dir.txt")
        try Data("file".utf8).write(to: regularFile)

        let realTargetDir = dir.appending(path: "real-target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: realTargetDir, withIntermediateDirectories: true)
        let symlinkDir = dir.appending(path: "symlink-dir")
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: realTargetDir)

        let readOnlyParent = dir.appending(path: "locked-parent", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: readOnlyParent, withIntermediateDirectories: true)
        #expect(chmod(readOnlyParent.path, 0o500) == 0)
        defer { _ = chmod(readOnlyParent.path, 0o700) }
        let unwritableChild = readOnlyParent.appending(path: "child", directoryHint: .isDirectory)

        let foreignDir = dir.appending(path: "foreign-plugin", directoryHint: .isDirectory)
        let foreign    = try FilePluginStorage(pluginID: "com.example.foreign", directory: foreignDir)
        try foreign.set("other", forKey: "enabled")

        let invalidLocations: [(String, String)] = [
            ("empty", ""),
            ("whitespace", "   \t "),
            ("leading-space", " \(dir.path)"),
            ("relative", "relative/plugin/data"),
            ("traversal", "\(dir.path)/sub/../escape"),
            ("root", "/"),
            ("root-slashes", "///"),
            ("control-char", "\(dir.path)/bad\nname"),
            ("regular-file", regularFile.path),
            ("symlink", symlinkDir.path),
            ("unwritable-parent", unwritableChild.path),
            ("foreign-namespace", foreignDir.path)
        ]

        for (label, rawPath) in invalidLocations {

            let env = [MacHooSDK.dataDirectoryEnvironmentKey: rawPath]
            #expect(throws: FilePluginStorageError.self, "Expected openFromEnvironment to fail closed for \(label)") {
                _ = try FilePluginStorage.openFromEnvironment(pluginID: pluginID, environment: env, importPlan: plan)
            }
            #expect(throws: FilePluginStorageError.self, "Expected openEnvironmentStorage to fail closed for \(label)") {
                _ = try FilePluginStorage.openEnvironmentStorage(
                    pluginID: pluginID,
                    environment: env,
                    importPlan: plan,
                    missingDirectoryPolicy: .fallbackToLegacySource
                )
            }

        }

    }

    // MARK: - Injected Sources & Configuration Validation

    @Test("Supports injected FilePluginStorage source without nested-lock errors and rejects invalid plans")
    func injectedFileSourceAndValidation() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let pluginID  = "com.example.injected"
        let sourceDir = dir.appending(path: "source", directoryHint: .isDirectory)
        let targetDir = dir.appending(path: "target", directoryHint: .isDirectory)

        let source = try FilePluginStorage(pluginID: pluginID, directory: sourceDir)
        try source.set(true, forKey: "enabled")
        try source.set("secret", forKey: "unlisted")

        let target = try FilePluginStorage(pluginID: pluginID, directory: targetDir)
        let report = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                allowlistedKeys: ["enabled"],
                source: .storage(source, identifier: "legacy_file")
            )
        )
        #expect(report.outcome == .imported)
        #expect(report.importedKeys == ["enabled"])
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == true)
        #expect(try target.readData(forKey: "unlisted") == nil)

        // Wrong pluginID on injected source fails closed with namespaceMismatch.
        let wrongSource = InMemoryPluginStorage(pluginID: "com.example.different")
        #expect(throws: FilePluginStorageError.namespaceMismatch(expected: pluginID, found: "com.example.different")) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["enabled"],
                    source: .storage(wrongSource)
                )
            )
        }

        // Self-import from the same canonical directory fails closed.
        #expect(throws: FilePluginStorageError.self) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["enabled"],
                    importVersion: 2,
                    source: .storage(target)
                )
            )
        }

        // Invalid importVersion, reserved receipt key, blank key, empty suite, and global domains all fail closed.
        #expect(throws: FilePluginStorageError.self) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(allowlistedKeys: ["enabled"], importVersion: 0)
            )
        }
        #expect(throws: FilePluginStorageError.self) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(allowlistedKeys: [FilePluginStorage.legacyImportReceiptKey])
            )
        }
        #expect(throws: MacHooError.invalidStorageKey("   ")) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(allowlistedKeys: ["   "])
            )
        }
        #expect(throws: FilePluginStorageError.self) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["enabled"],
                    source: .userDefaults(suiteName: "")
                )
            )
        }
        for globalDomain in [UserDefaults.globalDomain, "Apple Global Domain", ".GlobalPreferences"] {

            #expect(throws: FilePluginStorageError.self) {
                _ = try target.importLegacyStorage(
                    using: PluginStorageLegacyImportPlan(
                        allowlistedKeys: ["enabled"],
                        source: .userDefaults(suiteName: globalDomain)
                    )
                )
            }

        }

        // Empty allowlist (PluginBackupSchema.empty) commits an empty receipt and stays idempotent.
        let emptyDir    = dir.appending(path: "empty-allowlist", directoryHint: .isDirectory)
        let emptyTarget = try FilePluginStorage(pluginID: pluginID, directory: emptyDir)
        let emptyFirst  = try emptyTarget.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(schema: .empty, source: .storage(source))
        )
        #expect(emptyFirst.outcome == .imported)
        #expect(emptyFirst.importedKeys.isEmpty)
        let emptyRepeat = try emptyTarget.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(schema: .empty, source: .storage(source))
        )
        #expect(emptyRepeat.outcome == .alreadyImported)

    }

    // MARK: - Interruption & Atomic Rollback

    @Test("Rolls back staged entries and receipt atomically on mid-import interruption, allowing clean retry")
    func interruptionRollsBackAtomically() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let pluginID = "com.example.interrupt"
        let source   = InMemoryPluginStorage(pluginID: pluginID)
        try source.set(1, forKey: "a")
        try source.set(2, forKey: "b")
        try source.set(3, forKey: "c")

        let target = try FilePluginStorage(pluginID: pluginID, directory: dir)
        try target.set("keep", forKey: "existing")
        let bytesBefore = try Data(contentsOf: target.storeFileURL)
        let revBefore   = try target.verifyIntegrity().revision

        let interruptedPlan = PluginStorageLegacyImportPlan(
            allowlistedKeys: ["a", "b", "c"],
            source: .storage(source),
            validateEntry: { key, _ in
                if key == "b" {
                    throw CancellationError()
                }
            }
        )

        #expect(throws: CancellationError.self) {
            _ = try target.importLegacyStorage(using: interruptedPlan)
        }

        // Complete rollback: disk bytes, revision, and existing keys unchanged; no partial import or receipt.
        #expect(try Data(contentsOf: target.storeFileURL) == bytesBefore)
        #expect(try target.verifyIntegrity().revision == revBefore)
        #expect(try target.readValue(forKey: "existing", as: String.self) == "keep")
        #expect(try target.readData(forKey: "a") == nil)
        #expect(try target.readData(forKey: "b") == nil)
        #expect(try target.legacyImportReceipt() == nil)

        // Retry without interruption commits cleanly.
        let cleanReport = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                allowlistedKeys: ["a", "b", "c"],
                source: .storage(source)
            )
        )
        #expect(cleanReport.outcome == .imported)
        #expect(cleanReport.importedKeys == ["a", "b", "c"])
        #expect(try target.readValue(forKey: "existing", as: String.self) == "keep")
        #expect(try target.readValue(forKey: "a", as: Int.self) == 1)
        #expect(try target.readValue(forKey: "b", as: Int.self) == 2)
        #expect(try target.readValue(forKey: "c", as: Int.self) == 3)

    }

    // MARK: - Quota & Write Failure Rollback

    @Test("Rolls back atomically on value, key-count, total-payload, file-size, and read-only storage failures")
    func quotaAndWriteFailuresRollBackAtomically() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let pluginID = "com.example.quota"

        // 1. maxValueBytes exceeded after earlier key staged.
        do {
            let subDir = dir.appending(path: "value-limit", directoryHint: .isDirectory)
            let limits = FilePluginStorageLimits(
                maxKeyBytes: 64,
                maxValueBytes: 16,
                maxKeyCount: 8,
                maxTotalPayloadBytes: 256,
                maxFileBytes: 4_096
            )
            let source = InMemoryPluginStorage(pluginID: pluginID)
            try source.setData(Data(repeating: 0x01, count: 4), forKey: "a_small")
            try source.setData(Data(repeating: 0x02, count: 32), forKey: "b_huge")

            let target = try FilePluginStorage(pluginID: pluginID, directory: subDir, limits: limits)
            try target.setData(Data([0xAA]), forKey: "pre")

            #expect(throws: FilePluginStorageError.valueSizeLimitExceeded(key: "b_huge", actualBytes: 32, limitBytes: 16)) {
                _ = try target.importLegacyStorage(
                    using: PluginStorageLegacyImportPlan(
                        allowlistedKeys: ["a_small", "b_huge"],
                        source: .storage(source)
                    )
                )
            }
            #expect(try target.readData(forKey: "pre") == Data([0xAA]))
            #expect(try target.readData(forKey: "a_small") == nil)
            #expect(try target.legacyImportReceipt() == nil)
        }

        // 2. maxKeyCount exceeded (including receipt slot).
        do {
            let subDir = dir.appending(path: "count-limit", directoryHint: .isDirectory)
            let limits = FilePluginStorageLimits(
                maxKeyBytes: 64,
                maxValueBytes: 512,
                maxKeyCount: 2,
                maxTotalPayloadBytes: 1_024,
                maxFileBytes: 4_096
            )
            let source = InMemoryPluginStorage(pluginID: pluginID)
            try source.set(1, forKey: "a")
            try source.set(2, forKey: "b")

            let target = try FilePluginStorage(pluginID: pluginID, directory: subDir, limits: limits)
            #expect(throws: FilePluginStorageError.keyCountLimitExceeded(actualCount: 3, limitCount: 2)) {
                _ = try target.importLegacyStorage(
                    using: PluginStorageLegacyImportPlan(
                        allowlistedKeys: ["a", "b"],
                        source: .storage(source)
                    )
                )
            }
            #expect(try target.readAllKeys().isEmpty)
            #expect(try target.verifyIntegrity().existsOnDisk == false)
        }

        // 3. maxTotalPayloadBytes exceeded across imported keys + receipt.
        do {
            let subDir = dir.appending(path: "payload-limit", directoryHint: .isDirectory)
            let limits = FilePluginStorageLimits(
                maxKeyBytes: 64,
                maxValueBytes: 256,
                maxKeyCount: 8,
                maxTotalPayloadBytes: 256,
                maxFileBytes: 4_096
            )
            let source = InMemoryPluginStorage(pluginID: pluginID)
            try source.setData(Data(repeating: 0x11, count: 140), forKey: "a")
            try source.setData(Data(repeating: 0x22, count: 140), forKey: "b")

            let target = try FilePluginStorage(pluginID: pluginID, directory: subDir, limits: limits)
            #expect(throws: FilePluginStorageError.self) {
                _ = try target.importLegacyStorage(
                    using: PluginStorageLegacyImportPlan(
                        allowlistedKeys: ["a", "b"],
                        source: .storage(source)
                    )
                )
            }
            #expect(try target.verifyIntegrity().existsOnDisk == false)
        }

        // 4. maxFileBytes exceeded at serialized envelope commit.
        do {
            let subDir = dir.appending(path: "file-limit", directoryHint: .isDirectory)
            let limits = FilePluginStorageLimits(
                maxKeyBytes: 64,
                maxValueBytes: 300,
                maxKeyCount: 8,
                maxTotalPayloadBytes: 350,
                maxFileBytes: 380
            )
            let source = InMemoryPluginStorage(pluginID: pluginID)
            try source.setData(Data(repeating: 0x33, count: 120), forKey: "a")

            let target = try FilePluginStorage(pluginID: pluginID, directory: subDir, limits: limits)
            #expect(throws: FilePluginStorageError.self) {
                _ = try target.importLegacyStorage(
                    using: PluginStorageLegacyImportPlan(
                        allowlistedKeys: ["a"],
                        source: .storage(source)
                    )
                )
            }
            #expect(try target.verifyIntegrity().existsOnDisk == false)
        }

        // 5. Read-only directory prevents commit cleanly without leaking temp files.
        do {
            let subDir = dir.appending(path: "readonly-target", directoryHint: .isDirectory)
            let target = try FilePluginStorage(pluginID: pluginID, directory: subDir)
            try target.set("durable", forKey: "existing")

            #expect(chmod(subDir.path, 0o500) == 0)
            defer { _ = chmod(subDir.path, 0o700) }

            let source = InMemoryPluginStorage(pluginID: pluginID)
            try source.set("new-val", forKey: "a")

            #expect(throws: FilePluginStorageError.self) {
                _ = try target.importLegacyStorage(
                    using: PluginStorageLegacyImportPlan(
                        allowlistedKeys: ["a"],
                        source: .storage(source)
                    )
                )
            }
            #expect(try target.readValue(forKey: "existing", as: String.self) == "durable")
            let files = try FileManager.default.contentsOfDirectory(atPath: subDir.path)
            #expect(files.allSatisfy { !$0.hasSuffix(".tmp") })
        }

    }

    // MARK: - Corrupt Source & Corrupt Target Protection

    @Test("Fails closed on corrupt target store, corrupt receipt, corrupt UserDefaults entry, and corrupt file source")
    func corruptSourceAndTargetFailClosed() throws {

        let dir       = try makeDisposableDirectory()
        let suiteName = makeDisposableSuiteName()
        defer {
            removeDisposableDirectory(dir)
            removeDisposableSuite(suiteName)
        }

        let pluginID = "com.example.corrupt"

        // 1. Corrupt target store (truncated, invalid JSON, tampered checksum) fails closed untouched.
        let corruptTargetDir = dir.appending(path: "corrupt-target", directoryHint: .isDirectory)
        let seeded           = try FilePluginStorage(pluginID: pluginID, directory: corruptTargetDir)
        try seeded.set("gold", forKey: "existing")
        let corruptBytes = Data("{corrupt-target".utf8)
        try corruptBytes.write(to: seeded.storeFileURL, options: .atomic)

        let env = [MacHooSDK.dataDirectoryEnvironmentKey: corruptTargetDir.path]
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage.openFromEnvironment(pluginID: pluginID, environment: env)
        }
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage.openEnvironmentStorage(
                pluginID: pluginID,
                environment: env,
                importPlan: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["existing"],
                    source: .userDefaults(suiteName: suiteName)
                )
            )
        }
        #expect(try Data(contentsOf: seeded.storeFileURL) == corruptBytes)

        // 2. Corrupt receipt inside an otherwise valid target store fails closed without overwriting entries.
        let badReceiptDir = dir.appending(path: "corrupt-receipt", directoryHint: .isDirectory)
        let badReceipt    = try FilePluginStorage(pluginID: pluginID, directory: badReceiptDir)
        try badReceipt.transaction { tx in
            try tx.set("protected", forKey: "mode")
            try tx.setData(Data("{broken-receipt".utf8), forKey: FilePluginStorage.legacyImportReceiptKey)
        }
        let source = InMemoryPluginStorage(pluginID: pluginID)
        try source.set("legacy", forKey: "extra")

        #expect(throws: FilePluginStorageError.self) {
            _ = try badReceipt.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(allowlistedKeys: ["mode", "extra"], source: .storage(source))
            )
        }
        #expect(try badReceipt.readValue(forKey: "mode", as: String.self) == "protected")
        #expect(try badReceipt.readData(forKey: "extra") == nil)

        // Receipt with mismatched pluginID fails closed with namespaceMismatch.
        let wrongPluginReceipt = PluginStorageLegacyImportReceipt(
            formatVersion: 1,
            pluginID: "com.example.other",
            importVersion: 1,
            storeSchemaVersion: 0,
            sourceIdentifier: "injected",
            evaluatedKeys: ["mode"],
            importedKeys: []
        )
        try badReceipt.set(wrongPluginReceipt, forKey: FilePluginStorage.legacyImportReceiptKey)
        #expect(throws: FilePluginStorageError.namespaceMismatch(expected: pluginID, found: "com.example.other")) {
            _ = try badReceipt.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(allowlistedKeys: ["mode"], source: .storage(source))
            )
        }

        // Receipt claiming a higher storeSchemaVersion than the store itself fails closed as corrupted.
        let futureStoreSchemaReceipt = PluginStorageLegacyImportReceipt(
            formatVersion: 1,
            pluginID: pluginID,
            importVersion: 1,
            storeSchemaVersion: 5,
            sourceIdentifier: "injected",
            evaluatedKeys: ["mode"],
            importedKeys: []
        )
        try badReceipt.set(futureStoreSchemaReceipt, forKey: FilePluginStorage.legacyImportReceiptKey)
        #expect(throws: FilePluginStorageError.self) {
            _ = try badReceipt.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(allowlistedKeys: ["mode"], source: .storage(source))
            )
        }

        // 3. Corrupt UserDefaults entry (non-Data plist value under plugin key) fails closed.
        let badDefaultsDir = dir.appending(path: "bad-defaults", directoryHint: .isDirectory)
        let rawDefaults    = try #require(UserDefaults(suiteName: suiteName))
        rawDefaults.set("plain-string-not-data", forKey: "dev.machoo.plugin.\(pluginID).enabled")
        let badDefaultsTarget = try FilePluginStorage(pluginID: pluginID, directory: badDefaultsDir)
        #expect(throws: FilePluginStorageError.self) {
            _ = try badDefaultsTarget.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["enabled"],
                    source: .userDefaults(suiteName: suiteName)
                )
            )
        }
        #expect(try badDefaultsTarget.verifyIntegrity().existsOnDisk == false)

        // 4. Corrupt typed JSON bytes in source fail schema validation and roll back earlier keys.
        let badJSONDir = dir.appending(path: "bad-json", directoryHint: .isDirectory)
        let badSource  = InMemoryPluginStorage(pluginID: pluginID)
        try badSource.set("valid", forKey: "a_name")
        try badSource.setData(Data("not-a-bool".utf8), forKey: "b_enabled")
        let badJSONTarget = try FilePluginStorage(pluginID: pluginID, directory: badJSONDir)
        let typedSchema   = PluginBackupSchema(boolKeys: ["b_enabled"], stringKeys: ["a_name"])

        #expect(throws: FilePluginStorageError.backupValueTypeMismatch(key: "b_enabled", expectedType: "Bool")) {
            _ = try badJSONTarget.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(schema: typedSchema, source: .storage(badSource))
            )
        }
        #expect(try badJSONTarget.verifyIntegrity().existsOnDisk == false)

        // Pre-existing valid target key shields against stale corrupt legacy entry for that same key.
        try badJSONTarget.set(false, forKey: "b_enabled")
        let shielded = try badJSONTarget.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(schema: typedSchema, source: .storage(badSource))
        )
        #expect(shielded.importedKeys == ["a_name"])
        #expect(shielded.preservedExistingKeys == ["b_enabled"])
        #expect(try badJSONTarget.readValue(forKey: "b_enabled", as: Bool.self) == false)

        // 5. Corrupt injected FilePluginStorage source fails closed without committing a receipt.
        let badFileSourceDir = dir.appending(path: "corrupt-file-source", directoryHint: .isDirectory)
        let badFileTargetDir = dir.appending(path: "corrupt-file-target", directoryHint: .isDirectory)
        let fileSource       = try FilePluginStorage(pluginID: pluginID, directory: badFileSourceDir)
        try fileSource.set(true, forKey: "enabled")
        try Data("truncated-junk".utf8).write(to: fileSource.storeFileURL, options: .atomic)

        let fileTarget = try FilePluginStorage(pluginID: pluginID, directory: badFileTargetDir)
        #expect(throws: FilePluginStorageError.self) {
            _ = try fileTarget.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["enabled"],
                    source: .storage(fileSource, identifier: "file")
                )
            )
        }
        #expect(try fileTarget.verifyIntegrity().existsOnDisk == false)

    }

    // MARK: - Upgrade & Schema/Backup Interoperability

    @Test("Upgrades importVersion without resurrecting deleted v1 keys and preserves schema migrations and backup/restore")
    func upgradeAndSchemaMigrationCompatibility() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let pluginID = "com.example.upgrade"
        let source   = InMemoryPluginStorage(pluginID: pluginID)
        try source.set(true, forKey: "enabled")
        try source.set("legacy-mode", forKey: "mode")
        try source.set(true, forKey: "sound")

        let target = try FilePluginStorage(pluginID: pluginID, directory: dir)

        // Import v1 evaluates ["enabled", "mode"].
        let v1Report = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                allowlistedKeys: ["enabled", "mode"],
                importVersion: 1,
                source: .storage(source)
            )
        )
        #expect(v1Report.outcome == .imported)
        #expect(v1Report.importedKeys == ["enabled", "mode"])

        // User edits `enabled`, deletes `mode`, and plugin runs its own v1 schema migration.
        try target.transaction { tx in
            try tx.set(false, forKey: "enabled")
            try tx.removeValue(forKey: "mode")
        }
        let migReport = try target.migrate(using: [
            PluginStorageMigration(targetVersion: 1, summary: "Add v1 marker") { tx in
                try tx.set("v1-migrated", forKey: "schema_tag")
            }
        ])
        #expect(migReport.finalVersion == 1)

        // Upgrade import to v2 adding newly allowlisted key "sound".
        let v2Report = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                allowlistedKeys: ["enabled", "mode", "sound"],
                importVersion: 2,
                source: .storage(source)
            )
        )
        #expect(v2Report.outcome == .upgraded)
        #expect(v2Report.didCommitReceipt == true)
        #expect(v2Report.importedKeys == ["sound"])
        #expect(v2Report.skippedPreviouslyEvaluatedKeys == ["enabled", "mode"])

        // Current entries and deleted v1 keys remain strictly protected; new v2 key is imported.
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try target.readData(forKey: "mode") == nil)
        #expect(try target.readValue(forKey: "sound", as: Bool.self) == true)
        #expect(try target.readValue(forKey: "schema_tag", as: String.self) == "v1-migrated")
        #expect(try target.schemaVersion() == 1)

        let receipt = try #require(try target.legacyImportReceipt())
        #expect(receipt.importVersion == 2)
        #expect(receipt.storeSchemaVersion == 1)
        #expect(receipt.evaluatedKeys == ["enabled", "mode", "sound"])

        // Schema-filtered backup export omits the receipt, and replaceSchemaKeys restore preserves the receipt.
        let backupSchema = PluginBackupSchema(boolKeys: ["enabled", "sound"])
        let backup       = try target.exportBackup(schema: backupSchema)
        #expect(backup.entries[FilePluginStorage.legacyImportReceiptKey] == nil)

        try target.set(true, forKey: "enabled")
        _ = try target.restoreBackup(backup, schema: backupSchema, mode: .replaceSchemaKeys)
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try target.legacyImportReceipt() == receipt)

    }

    @Test("A preference reset cannot export, replace or remove the local migration receipt")
    func resetNeverResurrectsLegacyPreferences() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let pluginID = "com.example.reset"
        let source   = InMemoryPluginStorage(pluginID: pluginID)
        try source.set(false, forKey: "enabled")
        try source.set("legacy", forKey: "mode")
        let schema = PluginBackupSchema(boolKeys: ["enabled"], stringKeys: ["mode"])
        let plan   = PluginStorageLegacyImportPlan(schema: schema, source: .storage(source))
        let target = try FilePluginStorage(pluginID: pluginID, directory: dir)
        let receipt = try target.importLegacyStorage(using: plan).receipt

        let reserved = PluginBackupSchema(blobKeys: [FilePluginStorage.legacyImportReceiptKey])
        let empty    = try PluginStorageBackup(pluginID: pluginID, schemaVersion: 0, entries: [:])
        #expect(throws: FilePluginStorageError.self) { try target.exportBackup(schema: reserved) }
        #expect(throws: FilePluginStorageError.self) {

            try target.restoreBackup(empty, schema: reserved, mode: .replaceSchemaKeys)

        }
        try #require(try target.legacyImportReceipt() == receipt)

        // Reset the appearance preference without touching the user's disabled state or local history.
        try target.set("local", forKey: "history")
        try target.restoreBackup(empty, schema: schema, disabledKeys: ["enabled"], mode: .replaceSchemaKeys)
        let reopened = try FilePluginStorage(pluginID: pluginID, directory: dir)
        #expect(try reopened.importLegacyStorage(using: plan).outcome == .alreadyImported)
        #expect(try reopened.legacyImportReceipt() == receipt)
        #expect(try reopened.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try reopened.readData(forKey: "mode") == nil)
        #expect(try reopened.readValue(forKey: "history", as: String.self) == "local")
        #expect(try source.value(forKey: "mode", as: String.self) == "legacy")

    }

    // MARK: - Rollback Scenarios

    @Test("Protects current entries across legacy rollback/re-upgrade, lower importVersion rollback, and future schema/format rejection")
    func rollbackScenarios() throws {

        let dir       = try makeDisposableDirectory()
        let suiteName = makeDisposableSuiteName()
        defer {
            removeDisposableDirectory(dir)
            removeDisposableSuite(suiteName)
        }

        let pluginID = "com.example.rollback"
        let legacy   = UserDefaultsPluginStorage(pluginID: pluginID, suiteName: suiteName)
        try legacy.set(true, forKey: "enabled")
        try legacy.set("old", forKey: "mode")
        try legacy.set(true, forKey: "sound")

        let target = try FilePluginStorage(pluginID: pluginID, directory: dir)
        _ = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                allowlistedKeys: ["enabled", "mode", "sound"],
                importVersion: 2,
                source: .userDefaults(suiteName: suiteName)
            )
        )
        try target.set(false, forKey: "enabled")
        try target.set("modern", forKey: "mode")

        // Rollback A: User temporarily rolled back to a legacy UserDefaults runner that modified legacy defaults.
        // Re-upgrading back to FilePluginStorage sees the committed receipt and protects current new entries.
        try legacy.set(true, forKey: "enabled")
        try legacy.set("rolled-back-legacy", forKey: "mode")

        let revBefore = try target.verifyIntegrity().revision
        let reUpgrade = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                allowlistedKeys: ["enabled", "mode", "sound"],
                importVersion: 2,
                source: .userDefaults(suiteName: suiteName)
            )
        )
        #expect(reUpgrade.outcome == .alreadyImported)
        #expect(try target.verifyIntegrity().revision == revBefore)
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try target.readValue(forKey: "mode", as: String.self) == "modern")

        // Rollback B: Extension binary rolls back from importVersion 2 to importVersion 1 (same receipt format).
        // Must stay no-op, never downgrade receipt, and preserve all v2 entries untouched.
        let lowerVersionReport = try target.importLegacyStorage(
            using: PluginStorageLegacyImportPlan(
                allowlistedKeys: ["enabled", "mode"],
                importVersion: 1,
                source: .userDefaults(suiteName: suiteName)
            )
        )
        #expect(lowerVersionReport.outcome == .alreadyImported)
        #expect(lowerVersionReport.didCommitReceipt == false)
        #expect(lowerVersionReport.receipt.importVersion == 2)
        #expect(try target.verifyIntegrity().revision == revBefore)
        #expect(try target.readValue(forKey: "sound", as: Bool.self) == true)

        // Rollback C1: Store schemaVersion advanced to 2; rolled-back caller declaring maxSupportedSchemaVersion: 1 fails closed.
        try target.migrate(using: [
            PluginStorageMigration(targetVersion: 1) { _ in },
            PluginStorageMigration(targetVersion: 2) { _ in }
        ])
        #expect(throws: FilePluginStorageError.unsupportedSchemaVersion(found: 2, maxSupported: 1)) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["enabled"],
                    importVersion: 1,
                    source: .userDefaults(suiteName: suiteName),
                    maxSupportedSchemaVersion: 1
                )
            )
        }
        #expect(try target.readValue(forKey: "mode", as: String.self) == "modern")

        // Rollback C2: Future receipt formatVersion (e.g. 99 with unknown shape) fails closed with unsupportedFormatVersion.
        let futureReceiptJSON = Data("{\"formatVersion\":99,\"futureField\":true}".utf8)
        try target.setData(futureReceiptJSON, forKey: FilePluginStorage.legacyImportReceiptKey)
        #expect(throws: FilePluginStorageError.unsupportedFormatVersion(found: 99, supported: 1)) {
            _ = try target.importLegacyStorage(
                using: PluginStorageLegacyImportPlan(
                    allowlistedKeys: ["enabled"],
                    importVersion: 1,
                    source: .userDefaults(suiteName: suiteName)
                )
            )
        }
        #expect(try target.readValue(forKey: "mode", as: String.self) == "modern")

    }

    // MARK: - Concurrent Import & Writer Protection

    @Test("Serializes concurrent imports so exactly one commits and concurrent new entries are preserved")
    func concurrentImportsAreSerializedAndProtectNewEntries() async throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let pluginID = "com.example.concurrent"
        let source   = InMemoryPluginStorage(pluginID: pluginID)
        try source.set(true, forKey: "enabled")
        try source.set(20, forKey: "threshold")
        try source.set("legacy", forKey: "mode")

        // Seed one pre-existing key so concurrent importers must never overwrite it.
        let initial = try FilePluginStorage(pluginID: pluginID, directory: dir)
        try initial.set("new-override", forKey: "mode")

        let env = [MacHooSDK.dataDirectoryEnvironmentKey: dir.path]

        let outcomes = try await withThrowingTaskGroup(of: PluginStorageLegacyImportOutcome?.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    let result = try FilePluginStorage.openFromEnvironment(
                        pluginID: pluginID,
                        environment: env,
                        importPlan: PluginStorageLegacyImportPlan(
                            allowlistedKeys: ["enabled", "threshold", "mode"],
                            source: .storage(source)
                        )
                    )
                    guard let report = result?.importReport else {
                        throw FilePluginStorageError.corruptedStore(reason: "Missing import report.")
                    }
                    return report.outcome
                }
            }
            group.addTask {
                let concurrentWriter = try FilePluginStorage(pluginID: pluginID, directory: dir)
                try concurrentWriter.set("live-value", forKey: "concurrent_new_key")
                return nil
            }

            var collected: [PluginStorageLegacyImportOutcome] = []
            for try await outcome in group {
                if let outcome {
                    collected.append(outcome)
                }
            }
            return collected
        }

        #expect(outcomes.count == 12)
        #expect(outcomes.filter { $0 == .imported }.count == 1)
        #expect(outcomes.filter { $0 == .alreadyImported }.count == 11)

        let verified = try FilePluginStorage(pluginID: pluginID, directory: dir)
        _ = try verified.verifyIntegrity()
        #expect(try verified.readValue(forKey: "enabled", as: Bool.self) == true)
        #expect(try verified.readValue(forKey: "threshold", as: Int.self) == 20)
        #expect(try verified.readValue(forKey: "mode", as: String.self) == "new-override")
        #expect(try verified.readValue(forKey: "concurrent_new_key", as: String.self) == "live-value")
        let receipt = try #require(try verified.legacyImportReceipt())
        #expect(receipt.importVersion == 1)
        #expect(receipt.importedKeys == ["enabled", "threshold"])

    }

}
