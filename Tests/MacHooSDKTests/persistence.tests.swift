import Darwin
import Foundation
import MacHooSDK
import Testing

// MARK: - Test Fixtures

private struct SampleSettingsPayload: Codable, Equatable, Sendable {

    let focusMinutes: Int
    let accentHex: String
    let labels: [String]

}

private enum SimulatedFailure: Error, Equatable {

    case abortTransaction
    case interruptedStep(Int)

}

private func makeDisposableDirectory(prefix: String = "machoo-persist") throws -> URL {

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

    // Restore owner write/execute bits first in case a storage-failure test locked down permissions.
    _ = chmod(url.path, 0o700)
    try? FileManager.default.removeItem(at: url)

}

private func posixPermissions(at url: URL) throws -> Int {

    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let raw        = try #require(attributes[.posixPermissions] as? NSNumber)
    return raw.intValue & 0o777

}

// MARK: - FilePluginStorage Persistence Tests

/// Exercises `FilePluginStorage` end-to-end on disposable temporary directories across protocol
/// compatibility, namespace validation, transactions, concurrency, corruption, migrations, failures,
/// and schema-filtered backup/restore.
@Suite("FilePluginStorage Persistence, Transactions, Migrations & Backup")
struct FilePluginStoragePersistenceTests {

    // MARK: - Legacy Protocol & Encoding Compatibility

    @Test("Preserves PluginStorage legacy encoding, binary blobs, and cross-instance persistence")
    func legacyProtocolAndEncodingCompatibility() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let alphaDir = dir.appending(path: "alpha", directoryHint: .isDirectory)
        let betaDir  = dir.appending(path: "beta", directoryHint: .isDirectory)
        let alpha    = try FilePluginStorage(pluginID: "com.example.alpha", directory: alphaDir)
        let beta     = try FilePluginStorage(pluginID: "com.example.beta", directory: betaDir)

        let payload  = SampleSettingsPayload(focusMinutes: 25, accentHex: "#0A84FF", labels: ["deep", "quiet"])
        let rawBytes = Data([0x00, 0xFF, 0x10, 0x89, 0x50, 0x4E, 0x47])

        try alpha.set(true, forKey: "enabled")
        try alpha.set(42, forKey: "count")
        try alpha.set(3.25, forKey: "ratio")
        try alpha.set("focus", forKey: "label")
        try alpha.set(["a", "b"], forKey: "tags")
        try alpha.set(payload, forKey: "payload")
        try alpha.setData(rawBytes, forKey: "binary_blob")
        try alpha.setData(Data(), forKey: "empty_blob")
        try beta.set("beta-only", forKey: "label")

        // Reopen from a brand-new instance to prove durable on-disk persistence and legacy JSON encoding.
        let reopened: any PluginStorage = try FilePluginStorage(pluginID: "com.example.alpha", directory: alphaDir)

        #expect(reopened.pluginID == "com.example.alpha")
        #expect(reopened.contains(key: "enabled"))
        #expect(try reopened.value(forKey: "enabled", as: Bool.self) == true)
        #expect(try reopened.value(forKey: "count", as: Int.self) == 42)
        #expect(try reopened.value(forKey: "ratio", as: Double.self) == 3.25)
        #expect(try reopened.value(forKey: "label", as: String.self) == "focus")
        #expect(try reopened.value(forKey: "tags", as: [String].self) == ["a", "b"])
        #expect(try reopened.value(forKey: "payload", as: SampleSettingsPayload.self) == payload)
        #expect(reopened.data(forKey: "binary_blob") == rawBytes)
        #expect(reopened.data(forKey: "empty_blob") == Data())
        #expect(try reopened.value(forKey: "missing", default: 99) == 99)

        // Raw JSON bytes must stay identical to standard Foundation JSONEncoder output.
        let expectedJSON = try JSONEncoder().encode(42)
        #expect(reopened.data(forKey: "count") == expectedJSON)

        // Removal and full clear stay strictly inside the owning isolated directory.
        reopened.removeValue(forKey: "label")
        #expect(reopened.contains(key: "label") == false)
        #expect(try beta.value(forKey: "label", as: String.self) == "beta-only")

        reopened.removeAll()
        #expect(reopened.allKeys().isEmpty)
        #expect(try beta.value(forKey: "label", as: String.self) == "beta-only")

        // Permissions on created directory (0700) and files (0600) must stay user-private.
        #expect(try posixPermissions(at: alphaDir) == 0o700)
        #expect(try posixPermissions(at: alpha.storeFileURL) == 0o600)
        let lockURL = alpha.directoryURL.appending(path: FilePluginStorage.lockFileName)
        #expect(try posixPermissions(at: lockURL) == 0o600)

    }

    // MARK: - Invalid Namespace & Directory Isolation

    @Test("Rejects invalid plugin namespaces, namespace mismatches, path traversal, and symlinks")
    func invalidNamespaceAndDirectoryValidation() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let invalidNamespaces = [
            "",
            "   ",
            "single",
            "Com.Example.Upper",
            "com.example..empty",
            ".com.example.leading",
            "com.example.trailing.",
            "com.example.bad-",
            "com.example/-bad",
            "com.example/../../escape",
            "com.example.space id",
            "com.example.a\u{0301}",
            "com." + String(repeating: "a", count: 130)
        ]

        for candidate in invalidNamespaces {

            let isolated = dir.appending(path: "ns-\(UUID().uuidString)", directoryHint: .isDirectory)
            #expect(throws: FilePluginStorageError.self) {
                _ = try FilePluginStorage(pluginID: candidate, directory: isolated)
            }

        }

        // Reject non-file URLs, root directory, and path traversal components.
        let httpURL = try #require(URL(string: "https://example.com/storage"))
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(pluginID: "com.example.valid", directory: httpURL)
        }
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(pluginID: "com.example.valid", directory: URL(fileURLWithPath: "/"))
        }
        let traversalURL = URL(fileURLWithPath: dir.path + "/sub/../escaped")
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(pluginID: "com.example.valid", directory: traversalURL)
        }

        // Reject a regular file at the directory path.
        let regularFile = dir.appending(path: "not-a-directory")
        try Data("occupied".utf8).write(to: regularFile)
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(pluginID: "com.example.valid", directory: regularFile)
        }

        // Reject a symlink directory.
        let realTarget = dir.appending(path: "real-target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: realTarget, withIntermediateDirectories: true)
        let symlinkDir = dir.appending(path: "symlink-dir")
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: realTarget)
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(pluginID: "com.example.valid", directory: symlinkDir)
        }

        // Reject opening an existing store directory under a different pluginID namespace.
        let sharedDir = dir.appending(path: "owned-by-alpha", directoryHint: .isDirectory)
        let alpha     = try FilePluginStorage(pluginID: "com.example.alpha", directory: sharedDir)
        try alpha.set("alpha-value", forKey: "label")

        do {

            _ = try FilePluginStorage(pluginID: "com.example.beta", directory: sharedDir)
            Issue.record("Expected namespaceMismatch error when opening another plugin's store directory.")

        } catch let error as FilePluginStorageError {

            #expect(error == .namespaceMismatch(expected: "com.example.beta", found: "com.example.alpha"))

        }

        // Reject invalid storage limits.
        let badLimits = FilePluginStorageLimits(maxKeyBytes: 0)
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(
                pluginID: "com.example.valid",
                directory: dir.appending(path: "bad-limits", directoryHint: .isDirectory),
                limits: badLimits
            )
        }

    }

    // MARK: - Transactions & Rollback

    @Test("Nested same-directory access fails promptly and leaves the enclosing transaction intact")
    func nestedTransaction() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }
        let owner = try FilePluginStorage(pluginID: "com.example.owner", directory: dir)
        let peer = try FilePluginStorage(pluginID: owner.pluginID, directory: dir)
        try owner.transaction { tx in

            #expect(throws: FilePluginStorageError.self) { try peer.readAllKeys() }
            try tx.set("ok", forKey: "status")

        }
        #expect(try peer.readValue(forKey: "status", as: String.self) == "ok")

    }

    @Test("Rolls back staged transaction mutations on thrown error, cancellation, or limit violation")
    func transactionCommitAndRollback() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let limits = FilePluginStorageLimits(
            maxKeyBytes: 32,
            maxValueBytes: 64,
            maxKeyCount: 4,
            maxTotalPayloadBytes: 128,
            maxFileBytes: 2_048
        )
        let storage = try FilePluginStorage(pluginID: "com.example.tx", directory: dir, limits: limits)

        let committedValue: Int = try storage.transaction { tx in
            try tx.set(10, forKey: "counter")
            try tx.set("initial", forKey: "state")
            // Read-your-own-writes inside the transaction must see staged values.
            let staged = try tx.value(forKey: "counter", as: Int.self)
            #expect(staged == 10)
            return staged ?? 0
        }
        #expect(committedValue == 10)

        let baselineStatus = try storage.verifyIntegrity()
        #expect(baselineStatus.revision == 1)

        // Read-only and no-op transactions must not increment revision or rewrite disk.
        let snapshotState = try storage.readTransaction { snapshot in
            try snapshot.value(forKey: "state", as: String.self)
        }
        #expect(snapshotState == "initial")

        try storage.transaction { tx in
            try tx.set(10, forKey: "counter")
        }
        #expect(try storage.verifyIntegrity().revision == 1)

        // Throwing a caller error after mutating keys rolls back completely.
        #expect(throws: SimulatedFailure.abortTransaction) {
            try storage.transaction { tx in
                try tx.set(999, forKey: "counter")
                try tx.set("mutated", forKey: "state")
                try tx.set("extra", forKey: "new_key")
                throw SimulatedFailure.abortTransaction
            }
        }

        // Throwing CancellationError mid-transaction rolls back completely.
        #expect(throws: CancellationError.self) {
            try storage.transaction { tx in
                tx.removeAll()
                throw CancellationError()
            }
        }

        // Hitting a size bound after mutating an earlier key rolls back the entire transaction.
        #expect(throws: FilePluginStorageError.self) {
            try storage.transaction { tx in
                try tx.set(777, forKey: "counter")
                try tx.setData(Data(repeating: 0xAB, count: 65), forKey: "too_big")
            }
        }

        let afterStatus = try storage.verifyIntegrity()
        #expect(afterStatus.revision == 1)
        #expect(try storage.readValue(forKey: "counter", as: Int.self) == 10)
        #expect(try storage.readValue(forKey: "state", as: String.self) == "initial")
        #expect(try storage.readData(forKey: "new_key") == nil)

    }

    // MARK: - Concurrency Serialization (Cross-Instance & Cross-Process)

    @Test("Serializes concurrent transactions across multiple instances without lost updates")
    func concurrentCrossInstanceTransactions() async throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let instanceCount        = 6
        let incrementsPerWorker  = 20
        let expectedFinalCounter = instanceCount * incrementsPerWorker

        let seed = try FilePluginStorage(pluginID: "com.example.concurrent", directory: dir)
        try seed.set(0, forKey: "counter")

        try await withThrowingTaskGroup(of: Void.self) { group in

            for workerIndex in 0..<instanceCount {

                group.addTask {
                    // Each task opens its own independent FilePluginStorage instance on the same directory.
                    let instance = try FilePluginStorage(pluginID: "com.example.concurrent", directory: dir)
                    for step in 0..<incrementsPerWorker {

                        try instance.transaction { tx in
                            let current = try tx.value(forKey: "counter", default: 0)
                            try tx.set(current + 1, forKey: "counter")
                            try tx.set("w\(workerIndex)-s\(step)", forKey: "worker_\(workerIndex)")
                        }

                    }
                }

            }

            try await group.waitForAll()

        }

        let verifier = try FilePluginStorage(pluginID: "com.example.concurrent", directory: dir)
        let status   = try verifier.verifyIntegrity()
        #expect(try verifier.readValue(forKey: "counter", as: Int.self) == expectedFinalCounter)
        #expect(status.revision == UInt64(1 + expectedFinalCounter))
        #expect(status.keyCount == 1 + instanceCount)

    }

    @Test("Serializes transactions across OS processes via flock mutual exclusion")
    func concurrentCrossProcessSerialization() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let storage = try FilePluginStorage(pluginID: "com.example.xproc", directory: dir)
        try storage.set("seed", forKey: "phase")

        let lockPath = storage.directoryURL.appending(path: FilePluginStorage.lockFileName).path

        // Direction 1: While an external process holds LOCK_EX on the lock file, a Swift transaction
        // must wait until the external process releases the lock.
        let holder   = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        holder.arguments = [
            "-c",
            """
            import fcntl, os, sys
            fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX)
            sys.stdout.write("LOCKED\\n")
            sys.stdout.flush()
            sys.stdin.readline()
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
            """,
            lockPath
        ]
        let childStdout = Pipe()
        let childStdin  = Pipe()
        holder.standardOutput = childStdout
        holder.standardInput  = childStdin
        try holder.run()
        defer {
            if holder.isRunning { holder.terminate() }
            holder.waitUntilExit()
        }

        // Wait until the child confirms it owns LOCK_EX.
        let readyData = childStdout.fileHandleForReading.readData(ofLength: 7)
        #expect(String(decoding: readyData, as: UTF8.self) == "LOCKED\n")

        let acquiredLock = DispatchSemaphore(value: 0)
        let txDone       = DispatchSemaphore(value: 0)
        let txQueue      = DispatchQueue(label: "dev.machoo.tests.xproc.writer")

        txQueue.async {
            try? storage.transaction { tx in
                acquiredLock.signal()
                try tx.set("after-child", forKey: "phase")
            }
            txDone.signal()
        }

        // Transaction must stay blocked while the external process holds LOCK_EX.
        let enteredEarly = acquiredLock.wait(timeout: .now() + .milliseconds(150))
        #expect(enteredEarly == .timedOut)

        // Release the external process lock and confirm the Swift transaction immediately completes.
        childStdin.fileHandleForWriting.write(Data("GO\n".utf8))
        childStdin.fileHandleForWriting.closeFile()
        holder.waitUntilExit()
        #expect(holder.terminationStatus == 0)

        let finished = txDone.wait(timeout: .now() + .seconds(5))
        #expect(finished == .success)
        #expect(try storage.readValue(forKey: "phase", as: String.self) == "after-child")

        // Direction 2: While a Swift transaction holds the lock, an external non-blocking LOCK_EX
        // attempt must fail with EWOULDBLOCK.
        let childBlocked: Bool = try storage.transaction { _ in
            let probe = Process()
            probe.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            probe.arguments = [
                "-c",
                """
                import fcntl, os, sys
                fd = os.open(sys.argv[1], os.O_RDWR)
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    sys.exit(0)
                except BlockingIOError:
                    sys.exit(42)
                finally:
                    os.close(fd)
                """,
                lockPath
            ]
            try probe.run()
            probe.waitUntilExit()
            return probe.terminationStatus == 42
        }
        #expect(childBlocked == true)

    }

    // MARK: - Bounded Key & Size Enforcement

    @Test("Enforces key, value, count, total payload, and pre-read file size limits")
    func boundedKeyAndSizeChecks() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let limits = FilePluginStorageLimits(
            maxKeyBytes: 16,
            maxValueBytes: 32,
            maxKeyCount: 2,
            maxTotalPayloadBytes: 64,
            maxFileBytes: 512
        )
        let storage = try FilePluginStorage(pluginID: "com.example.bounds", directory: dir, limits: limits)

        // Blank keys throw MacHooError.invalidStorageKey (preserving legacy PluginStorage contract).
        #expect(throws: MacHooError.invalidStorageKey("   ")) {
            try storage.setData(Data("x".utf8), forKey: "   ")
        }

        // Control characters in keys are rejected before I/O.
        #expect(throws: FilePluginStorageError.self) {
            try storage.setData(Data("x".utf8), forKey: "bad\nkey")
        }
        #expect(throws: FilePluginStorageError.self) {
            _ = try storage.readData(forKey: "bad\0key")
        }

        // Oversized key rejected before read and write.
        let longKey = String(repeating: "k", count: 17)
        #expect(throws: FilePluginStorageError.self) {
            try storage.setData(Data("x".utf8), forKey: longKey)
        }
        #expect(throws: FilePluginStorageError.self) {
            _ = try storage.readData(forKey: longKey)
        }
        // Non-throwing read returns nil cleanly for invalid/oversized key.
        #expect(storage.data(forKey: longKey) == nil)

        // Oversized value rejected before write.
        #expect(throws: FilePluginStorageError.self) {
            try storage.setData(Data(repeating: 0x01, count: 33), forKey: "k1")
        }

        // Key count limit enforced (maxKeyCount == 2).
        try storage.setData(Data(repeating: 0x01, count: 10), forKey: "k1")
        try storage.setData(Data(repeating: 0x02, count: 10), forKey: "k2")
        #expect(throws: FilePluginStorageError.self) {
            try storage.setData(Data(repeating: 0x03, count: 10), forKey: "k3")
        }

        // Total payload limit enforced across entries (k1 + k2 + keys > 64).
        #expect(throws: FilePluginStorageError.self) {
            try storage.transaction { tx in
                try tx.setData(Data(repeating: 0x01, count: 32), forKey: "k1")
                try tx.setData(Data(repeating: 0x02, count: 32), forKey: "k2")
            }
        }

        // Pre-read fstat check rejects an oversized file on disk before decoding.
        let oversized = Data(repeating: 0x20, count: 1_024)
        try oversized.write(to: storage.storeFileURL, options: .atomic)

        do {

            _ = try storage.readData(forKey: "k1")
            Issue.record("Expected fileSizeLimitExceeded before reading oversized file.")

        } catch let error as FilePluginStorageError {

            #expect(error == .fileSizeLimitExceeded(actualBytes: 1_024, limitBytes: 512))

        }

        // Non-throwing read must not overwrite or wipe the oversized file.
        #expect(storage.data(forKey: "k1") == nil)
        #expect(try Data(contentsOf: storage.storeFileURL) == oversized)

        // Write-side maxFileBytes check rejects serialized envelopes exceeding maxFileBytes
        // before creating temp files or mutating committed state.
        let tightDir    = dir.appending(path: "tight-file-limit", directoryHint: .isDirectory)
        let tightLimits = FilePluginStorageLimits(
            maxKeyBytes: 32,
            maxValueBytes: 128,
            maxKeyCount: 4,
            maxTotalPayloadBytes: 256,
            maxFileBytes: 256
        )
        let tightStorage = try FilePluginStorage(pluginID: "com.example.tight", directory: tightDir, limits: tightLimits)
        try tightStorage.set("ok", forKey: "a")
        #expect(throws: FilePluginStorageError.self) {
            try tightStorage.setData(Data(repeating: 0x5A, count: 120), forKey: "b")
        }
        #expect(try tightStorage.readValue(forKey: "a", as: String.self) == "ok")
        #expect(try tightStorage.readData(forKey: "b") == nil)

    }

    // MARK: - Corruption Protection & No Silent Destructive Resets

    @Test("Detects truncated, malformed, tampered, and unsupported stores without silent reset")
    func corruptionProtectionWithoutSilentReset() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let storage = try FilePluginStorage(pluginID: "com.example.corrupt", directory: dir)
        try storage.set("gold", forKey: "treasure")

        let validBytes = try Data(contentsOf: storage.storeFileURL)
        let validJSON  = try #require(String(data: validBytes, encoding: .utf8))

        let tamperedValueJSON = validJSON.replacingOccurrences(
            of: Data("\"gold\"".utf8).base64EncodedString(),
            with: Data("\"lead\"".utf8).base64EncodedString()
        )
        let futureFormatJSON = validJSON.replacingOccurrences(
            of: "\"formatVersion\":1",
            with: "\"formatVersion\":99"
        )
        let badBase64JSON = validJSON.replacingOccurrences(
            of: Data("\"gold\"".utf8).base64EncodedString(),
            with: "!!!not-base64!!!"
        )

        let corruptPayloads: [(String, Data)] = [
            ("empty-truncated", Data()),
            ("invalid-json", Data("{corrupt".utf8)),
            ("tampered-checksum", Data(tamperedValueJSON.utf8)),
            ("future-format", Data(futureFormatJSON.utf8)),
            ("invalid-base64", Data(badBase64JSON.utf8))
        ]

        for (label, badPayload) in corruptPayloads {

            try badPayload.write(to: storage.storeFileURL, options: .atomic)

            // Reopening succeeds without destructively resetting the corrupt file.
            let reopened = try FilePluginStorage(pluginID: "com.example.corrupt", directory: dir)

            // Every non-throwing PluginStorage method fails closed and leaves bytes untouched.
            #expect(reopened.data(forKey: "treasure") == nil, "Expected nil for \(label)")
            #expect(reopened.allKeys().isEmpty, "Expected empty keys for \(label)")
            reopened.removeValue(forKey: "treasure")
            reopened.removeAll()
            #expect(try Data(contentsOf: reopened.storeFileURL) == badPayload, "Non-throwing API altered file for \(label)")

            // Every throwing API surfaces a structured FilePluginStorageError and leaves bytes untouched.
            #expect(throws: FilePluginStorageError.self) { _ = try reopened.verifyIntegrity() }
            #expect(throws: FilePluginStorageError.self) { _ = try reopened.readData(forKey: "treasure") }
            #expect(throws: FilePluginStorageError.self) { try reopened.setData(Data("new".utf8), forKey: "k") }
            let protocolHandle: any PluginStorage = reopened
            #expect(throws: MacHooError.self) { try protocolHandle.set("new", forKey: "k") }
            #expect(throws: FilePluginStorageError.self) { try reopened.transaction { try $0.set(1, forKey: "k") } }
            #expect(throws: FilePluginStorageError.self) { try reopened.removeValueThrowing(forKey: "treasure") }
            #expect(throws: FilePluginStorageError.self) { try reopened.removeAllThrowing() }
            #expect(throws: FilePluginStorageError.self) {
                _ = try reopened.exportBackup(schema: PluginBackupSchema(stringKeys: ["treasure"]))
            }
            #expect(try Data(contentsOf: reopened.storeFileURL) == badPayload, "Throwing API altered file for \(label)")

        }

    }

    // MARK: - Idempotent Versioned Migrations & Interrupted Migrations

    @Test("Executes versioned migrations idempotently and rolls back cleanly on interruption")
    func versionedRepeatedAndInterruptedMigrations() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let storage = try FilePluginStorage(pluginID: "com.example.migrate", directory: dir)
        try storage.set("legacy-name", forKey: "old_label")
        try storage.set(5, forKey: "retries")

        // Invalid migration plans (non-positive, duplicate, out-of-order) are rejected up front.
        #expect(throws: FilePluginStorageError.self) {
            try storage.migrate(using: [PluginStorageMigration(targetVersion: 0) { _ in }])
        }
        #expect(throws: FilePluginStorageError.self) {
            try storage.migrate(using: [
                PluginStorageMigration(targetVersion: 1) { _ in },
                PluginStorageMigration(targetVersion: 1) { _ in }
            ])
        }
        #expect(throws: FilePluginStorageError.self) {
            try storage.migrate(using: [
                PluginStorageMigration(targetVersion: 2) { _ in },
                PluginStorageMigration(targetVersion: 1) { _ in }
            ])
        }

        // Simulate an interrupted migration: v1 mutates data, v2 mutates data then throws CancellationError.
        let interruptedPlan = [
            PluginStorageMigration(targetVersion: 1, summary: "Rename old_label -> label") { tx in
                if let legacy = try tx.value(forKey: "old_label", as: String.self) {

                    try tx.set(legacy, forKey: "label")
                    try tx.removeValue(forKey: "old_label")

                }
            },
            PluginStorageMigration(targetVersion: 2, summary: "Interrupted step") { tx in
                try tx.set(true, forKey: "v2_started")
                throw CancellationError()
            }
        ]

        #expect(throws: CancellationError.self) {
            try storage.migrate(using: interruptedPlan)
        }

        // Full rollback: version stays 0 and legacy data is completely intact.
        #expect(try storage.schemaVersion() == 0)
        #expect(try storage.readValue(forKey: "old_label", as: String.self) == "legacy-name")
        #expect(try storage.readData(forKey: "label") == nil)
        #expect(try storage.readData(forKey: "v2_started") == nil)

        // Simulate a stale crash-abandoned temp file alongside the committed v0 store.
        let staleTemp = storage.directoryURL.appending(path: ".\(FilePluginStorage.storeFileName).\(UUID()).tmp")
        let unrelated = storage.directoryURL.appending(path: ".\(FilePluginStorage.storeFileName).notes.tmp")
        try Data("other plugin file".utf8).write(to: unrelated)
        try Data("partial-crash-garbage".utf8).write(to: staleTemp)

        // Run valid v1 + v2 migrations and count exact executions.
        final class CounterBox: @unchecked Sendable {

            let lock = NSLock()
            var v1Runs = 0
            var v2Runs = 0

        }
        let runs = CounterBox()

        let cleanPlan = [
            PluginStorageMigration(targetVersion: 1, summary: "Rename old_label -> label") { tx in
                runs.lock.withLock { runs.v1Runs += 1 }
                if let legacy = try tx.value(forKey: "old_label", as: String.self) {

                    try tx.set(legacy, forKey: "label")
                    try tx.removeValue(forKey: "old_label")

                }
            },
            PluginStorageMigration(targetVersion: 2, summary: "Double retry budget") { tx in
                runs.lock.withLock { runs.v2Runs += 1 }
                let retries = try tx.value(forKey: "retries", default: 1)
                try tx.set(retries * 2, forKey: "retries")
            }
        ]

        let firstReport = try storage.migrate(using: cleanPlan)
        #expect(firstReport == PluginStorageMigrationReport(initialVersion: 0, finalVersion: 2, appliedVersions: [1, 2]))
        #expect(firstReport.didMigrate == true)
        #expect(runs.v1Runs == 1)
        #expect(runs.v2Runs == 1)
        #expect(try storage.schemaVersion() == 2)
        #expect(try storage.readValue(forKey: "label", as: String.self) == "legacy-name")
        #expect(try storage.readValue(forKey: "retries", as: Int.self) == 10)
        #expect(try storage.readData(forKey: "old_label") == nil)
        // Stale temp file must have been swept cleanly on commit.
        #expect(FileManager.default.fileExists(atPath: staleTemp.path) == false)
        #expect(try Data(contentsOf: unrelated) == Data("other plugin file".utf8))

        let revisionAfterMigration = try storage.verifyIntegrity().revision

        // Repeated migration call must be a strict no-op (idempotent).
        let repeatedReport = try storage.migrate(using: cleanPlan)
        #expect(repeatedReport == PluginStorageMigrationReport(initialVersion: 2, finalVersion: 2, appliedVersions: []))
        #expect(repeatedReport.didMigrate == false)
        #expect(runs.v1Runs == 1)
        #expect(runs.v2Runs == 1)
        #expect(try storage.verifyIntegrity().revision == revisionAfterMigration)

        // Downgrade guard: passing a plan whose max targetVersion < committed schemaVersion must fail.
        #expect(throws: FilePluginStorageError.unsupportedSchemaVersion(found: 2, maxSupported: 1)) {
            try storage.migrate(using: [cleanPlan[0]])
        }

        // Interrupted upgrade from v2 -> v3 preserves v2 state cleanly without re-running v1 or v2.
        let v3Interrupted = cleanPlan + [
            PluginStorageMigration(targetVersion: 3, summary: "Failing v3") { tx in
                try tx.set("partial-v3", forKey: "label")
                throw SimulatedFailure.interruptedStep(3)
            }
        ]
        #expect(throws: SimulatedFailure.interruptedStep(3)) {
            try storage.migrate(using: v3Interrupted)
        }
        #expect(runs.v1Runs == 1)
        #expect(runs.v2Runs == 1)
        #expect(try storage.schemaVersion() == 2)
        #expect(try storage.readValue(forKey: "label", as: String.self) == "legacy-name")

        // Clearing entries preserves schemaVersion rather than silently resetting migrations back to 0.
        try storage.removeAllThrowing()
        #expect(try storage.schemaVersion() == 2)

    }

    // MARK: - Storage Failures (Read-Only & Symlink Replacement)

    @Test("Handles unwritable storage directories and symlink replacement without losing committed state")
    func storageFailureHandling() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        // Failure 1: Cannot create a nested isolated directory inside a read-only parent.
        let lockedParent = dir.appending(path: "locked-parent", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lockedParent, withIntermediateDirectories: true)
        #expect(chmod(lockedParent.path, 0o500) == 0)
        defer { _ = chmod(lockedParent.path, 0o700) }

        let unreachableChild = lockedParent.appending(path: "child", directoryHint: .isDirectory)
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(pluginID: "com.example.fail", directory: unreachableChild)
        }

        // Failure 2: Committed store becomes read-only -> writes fail cleanly while reads succeed
        // and no temporary files are left behind.
        let writableDir = dir.appending(path: "goes-readonly", directoryHint: .isDirectory)
        let storage     = try FilePluginStorage(pluginID: "com.example.readonly", directory: writableDir)
        try storage.set("durable", forKey: "status")

        #expect(chmod(writableDir.path, 0o500) == 0)
        defer { _ = chmod(writableDir.path, 0o700) }

        #expect(throws: FilePluginStorageError.self) {
            try storage.setData(Data("\"updated\"".utf8), forKey: "status")
        }
        #expect(throws: FilePluginStorageError.self) {
            try storage.transaction { tx in
                try tx.set("mutated", forKey: "status")
            }
        }

        // Committed value remains readable and intact; zero leaked temp files.
        #expect(try storage.readValue(forKey: "status", as: String.self) == "durable")
        let entries = try FileManager.default.contentsOfDirectory(atPath: writableDir.path)
        #expect(entries.allSatisfy { !$0.hasSuffix(".tmp") })

        // Failure 3: Replacing storage.json with a symlink must be rejected via O_NOFOLLOW.
        let symlinkHostDir = dir.appending(path: "symlink-store", directoryHint: .isDirectory)
        let decoyFile      = dir.appending(path: "decoy.json")
        try Data("{}".utf8).write(to: decoyFile)
        try FileManager.default.createDirectory(at: symlinkHostDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkHostDir.appending(path: FilePluginStorage.storeFileName),
            withDestinationURL: decoyFile
        )
        #expect(throws: FilePluginStorageError.self) {
            _ = try FilePluginStorage(pluginID: "com.example.symlink", directory: symlinkHostDir)
        }

    }

    // MARK: - Schema-Filtered Backup, Restore & Disabled Keys

    @Test("Restoration rejects incompatible versions before deleting any key")
    func restoreRequiresMatchingSchema() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }
        let store = try FilePluginStorage(pluginID: "com.example.version", directory: dir)
        try store.migrate(using: [.init(targetVersion: 2) { tx in

            try tx.set("keep", forKey: "mode")

        }])
        let schema = PluginBackupSchema(stringKeys: ["mode"])
        let before = try Data(contentsOf: store.storeFileURL)
        for version in [0, 1, 3] {

            let backup = try PluginStorageBackup(pluginID: store.pluginID, schemaVersion: version, entries: [:])
            #expect(throws: FilePluginStorageError.backupSchemaMismatch(expected: 2, found: version)) {

                try store.restoreBackup(backup, schema: schema, mode: .replaceSchemaKeys)

            }
            #expect(try Data(contentsOf: store.storeFileURL) == before)

        }
        #expect(throws: FilePluginStorageError.unsupportedSchemaVersion(found: 2, maxSupported: 0)) {

            try store.migrate(using: [])

        }

    }

    @Test("An existing storage handle never redirects writes after its directory is moved")
    func movedDirectory() throws {

        let root = try makeDisposableDirectory()
        defer { removeDisposableDirectory(root) }
        let path = root.appending(path: "original")
        let moved = root.appending(path: "archive")
        let store = try FilePluginStorage(pluginID: "com.example.directory", directory: path)
        try store.set("previous", forKey: "choice")
        try FileManager.default.moveItem(at: path, to: moved)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        let movedError = FilePluginStorageError.invalidDirectory(reason: "Storage moved. Reopen the extension directory.")
        #expect(throws: movedError) { try store.setData(Data([1]), forKey: "choice") }
        let wrapped = MacHooError.storageCodingFailed(key: "choice", underlyingDescription: movedError.localizedDescription)
        #expect(throws: wrapped) { try store.set("wrong", forKey: "choice") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: path.path).isEmpty)
        let original = try FilePluginStorage(pluginID: store.pluginID, directory: moved)
        #expect(try original.readValue(forKey: "choice", as: String.self) == "previous")

    }

    @Test("Filters backup and restore by PluginBackupSchema and disabled keys while preserving local state")
    func schemaFilteredBackupRestoreAndDisabledKeys() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let sourceDir = dir.appending(path: "source", directoryHint: .isDirectory)
        let targetDir = dir.appending(path: "target", directoryHint: .isDirectory)
        let source    = try FilePluginStorage(pluginID: "com.example.backup", directory: sourceDir)
        let target    = try FilePluginStorage(pluginID: "com.example.backup", directory: targetDir)

        let schema = PluginBackupSchema(
            boolKeys: ["enabled", "sync_disabled_flag"],
            intKeys: ["threshold"],
            doubleKeys: ["interval"],
            stringKeys: ["mode"],
            stringListKeys: ["pinned"],
            blobKeys: ["custom_blob"]
        )
        let disabledKeys: Set<String> = ["sync_disabled_flag"]

        let blobData = Data([0xDE, 0xAD, 0xBE, 0xEF])
        try source.transaction { tx in
            try tx.set(true, forKey: "enabled")
            try tx.set(true, forKey: "sync_disabled_flag")
            try tx.set(25, forKey: "threshold")
            try tx.set(1.5, forKey: "interval")
            try tx.set("compact", forKey: "mode")
            try tx.set(["one", "two"], forKey: "pinned")
            try tx.setData(blobData, forKey: "custom_blob")
            // Local/ephemeral key absent from PluginBackupSchema must never be exported.
            try tx.set("machine-local-cache", forKey: "device_cache_id")
        }

        // Export with disabledKeys omits BOTH unlisted keys AND disabled schema keys.
        let backup = try source.exportBackup(schema: schema, disabledKeys: disabledKeys)
        try backup.verifyIntegrity()
        #expect(Set(backup.entries.keys) == ["enabled", "threshold", "interval", "mode", "pinned", "custom_blob"])
        #expect(backup.entries["device_cache_id"] == nil)
        #expect(backup.entries["sync_disabled_flag"] == nil)

        // Codable JSON round-trip preserves integrity checksum cleanly.
        let encodedBackup = try JSONEncoder().encode(backup)
        let decodedBackup = try JSONDecoder().decode(PluginStorageBackup.self, from: encodedBackup)
        try decodedBackup.verifyIntegrity()
        #expect(decodedBackup == backup)

        // Tampering with serialized backup JSON fails integrity verification before touching storage.
        let backupText   = try #require(String(data: encodedBackup, encoding: .utf8))
        let tamperedText = backupText.replacingOccurrences(
            of: Data("\"compact\"".utf8).base64EncodedString(),
            with: Data("\"tampered\"".utf8).base64EncodedString()
        )
        let tamperedBackup = try JSONDecoder().decode(PluginStorageBackup.self, from: Data(tamperedText.utf8))
        #expect(throws: FilePluginStorageError.self) {
            try target.restoreBackup(tamperedBackup, schema: schema)
        }

        // Seed target with existing local key, existing disabled key, and an enabled key that will be replaced.
        try target.transaction { tx in
            try tx.set("target-local-value", forKey: "device_cache_id")
            try tx.set(false, forKey: "sync_disabled_flag")
            try tx.set(false, forKey: "enabled")
            try tx.set("stale-mode", forKey: "mode")
        }

        // Export a FULL backup (without disabledKeys) so the backup payload itself carries sync_disabled_flag,
        // then restore onto target WITH disabledKeys: ["sync_disabled_flag"] to verify restore skips it.
        let fullBackup = try source.exportBackup(schema: schema)
        #expect(fullBackup.entries["sync_disabled_flag"] != nil)

        let mergeReport = try target.restoreBackup(
            fullBackup,
            schema: schema,
            disabledKeys: disabledKeys,
            mode: .merge
        )
        #expect(mergeReport.restoredKeys == ["enabled", "threshold", "interval", "mode", "pinned", "custom_blob"])
        #expect(mergeReport.skippedKeys == ["sync_disabled_flag"])
        #expect(mergeReport.removedKeys.isEmpty)

        // Disabled key and unlisted local key on target must remain untouched.
        #expect(try target.readValue(forKey: "sync_disabled_flag", as: Bool.self) == false)
        #expect(try target.readValue(forKey: "device_cache_id", as: String.self) == "target-local-value")
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == true)
        #expect(try target.readValue(forKey: "threshold", as: Int.self) == 25)
        #expect(try target.readValue(forKey: "interval", as: Double.self) == 1.5)
        #expect(try target.readValue(forKey: "mode", as: String.self) == "compact")
        #expect(try target.readValue(forKey: "pinned", as: [String].self) == ["one", "two"])
        #expect(try target.readData(forKey: "custom_blob") == blobData)

        // Repeated restore is idempotent.
        let repeatReport = try target.restoreBackup(
            fullBackup,
            schema: schema,
            disabledKeys: disabledKeys,
            mode: .merge
        )
        #expect(repeatReport.restoredKeys == mergeReport.restoredKeys)

        // replaceSchemaKeys removes enabled schema keys missing from the backup while strictly
        // preserving disabled keys and non-schema local keys.
        let partialBackup = try PluginStorageBackup(
            pluginID: "com.example.backup",
            schemaVersion: 0,
            entries: [
                "enabled": try JSONEncoder().encode(false),
                "sync_disabled_flag": try JSONEncoder().encode(true),
                "unlisted_foreign_key": try JSONEncoder().encode("ignore-me")
            ]
        )
        let replaceReport = try target.restoreBackup(
            partialBackup,
            schema: schema,
            disabledKeys: disabledKeys,
            mode: .replaceSchemaKeys
        )
        #expect(replaceReport.restoredKeys == ["enabled"])
        #expect(replaceReport.skippedKeys == ["sync_disabled_flag", "unlisted_foreign_key"])
        #expect(replaceReport.removedKeys == ["threshold", "interval", "mode", "pinned", "custom_blob"])
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)
        #expect(try target.readData(forKey: "threshold") == nil)
        #expect(try target.readData(forKey: "unlisted_foreign_key") == nil)
        // Disabled key and unlisted local key survive replaceSchemaKeys untouched.
        #expect(try target.readValue(forKey: "sync_disabled_flag", as: Bool.self) == false)
        #expect(try target.readValue(forKey: "device_cache_id", as: String.self) == "target-local-value")

        // Cross-namespace backup restore is rejected.
        let foreignBackup = try PluginStorageBackup(
            pluginID: "com.example.other",
            schemaVersion: 0,
            entries: ["enabled": try JSONEncoder().encode(true)]
        )
        #expect(throws: FilePluginStorageError.namespaceMismatch(expected: "com.example.backup", found: "com.example.other")) {
            try target.restoreBackup(foreignBackup, schema: schema)
        }

        // Wrong-typed payload in backup fails atomically without modifying target.
        let wrongTypeBackup = try PluginStorageBackup(
            pluginID: "com.example.backup",
            schemaVersion: 0,
            entries: [
                "enabled": try JSONEncoder().encode(true),
                "threshold": try JSONEncoder().encode("not-an-int")
            ]
        )
        #expect(throws: FilePluginStorageError.backupValueTypeMismatch(key: "threshold", expectedType: "Int")) {
            try target.restoreBackup(wrongTypeBackup, schema: schema)
        }
        #expect(try target.readValue(forKey: "enabled", as: Bool.self) == false)

        // Conflicting schema categories are rejected.
        let conflictingSchema = PluginBackupSchema(boolKeys: ["dup"], intKeys: ["dup"])
        #expect(throws: FilePluginStorageError.self) {
            _ = try target.exportBackup(schema: conflictingSchema)
        }

        // Export fails explicitly when an enabled schema key holds wrong-typed data, yet succeeds
        // cleanly when that key is disabled via disabledKeys.
        try target.set("not-a-bool", forKey: "sync_disabled_flag")
        #expect(throws: FilePluginStorageError.backupValueTypeMismatch(key: "sync_disabled_flag", expectedType: "Bool")) {
            _ = try target.exportBackup(schema: schema)
        }
        let filteredExport = try target.exportBackup(schema: schema, disabledKeys: disabledKeys)
        #expect(filteredExport.entries["sync_disabled_flag"] == nil)
        #expect(filteredExport.entries["enabled"] != nil)

    }

    @Test("Keeps unwritten directories clean on no-op reads/removals and canonicalizes path aliases")
    func unwrittenNoOpsAndCanonicalPathAliasing() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let emptyDir = dir.appending(path: "empty", directoryHint: .isDirectory)
        let storage  = try FilePluginStorage(pluginID: "com.example.clean", directory: emptyDir)

        #expect(storage.data(forKey: "missing") == nil)
        #expect(storage.allKeys().isEmpty)
        storage.removeValue(forKey: "missing")
        storage.removeAll()
        try storage.setData(nil, forKey: "missing")

        let status = try storage.verifyIntegrity()
        #expect(status.existsOnDisk == false)
        #expect(status.revision == 0)
        #expect(status.schemaVersion == 0)
        #expect(FileManager.default.fileExists(atPath: storage.storeFileURL.path) == false)

        // Two instances opened via symlinked macOS /var vs canonical /private/var resolve to the
        // exact same canonical directoryURL.
        if storage.directoryURL.path.hasPrefix("/private/var/") {

            let aliasPath  = String(storage.directoryURL.path.dropFirst("/private".count))
            let aliasURL   = URL(fileURLWithPath: aliasPath, isDirectory: true)
            let aliased    = try FilePluginStorage(pluginID: "com.example.clean", directory: aliasURL)
            #expect(aliased.directoryURL == storage.directoryURL)

        }

    }

    @Test("Restores backups deterministically near maxTotalPayloadBytes when keys swap size with growth and shrink")
    func restoreBackupNearTotalPayloadLimitOrdersShrinkBeforeGrowth() throws {

        let dir = try makeDisposableDirectory()
        defer { removeDisposableDirectory(dir) }

        let limits = FilePluginStorageLimits(
            maxKeyBytes: 32,
            maxValueBytes: 128,
            maxKeyCount: 8,
            maxTotalPayloadBytes: 128,
            maxFileBytes: 2_048
        )
        let schema = PluginBackupSchema(
            stringKeys: ["k0", "k1", "k2", "k3", "k4"]
        )

        // Repeat across 10 independent swaps where 4 keys grow and 1 key shrinks heavily so randomized
        // Swift Dictionary iteration order would fail with overwhelming probability (~1 - 0.2^10)
        // unless restoreBackup deterministically orders shrinking writes before growing writes.
        let bigPayload   = String(repeating: "Z", count: 80) // JSON 82 bytes + 2 byte key = 84 bytes
        let midPayload   = String(repeating: "M", count: 20) // JSON 22 bytes + 2 byte key = 24 bytes
        let tinyPayload  = "t"                               // JSON 3 bytes  + 2 byte key = 5 bytes

        for iteration in 0..<10 {

            let iterDir = dir.appending(path: "swap-\(iteration)", directoryHint: .isDirectory)
            let store   = try FilePluginStorage(pluginID: "com.example.swap", directory: iterDir, limits: limits)

            // Initial state: k0 is big (84 B), k1..k4 are tiny (4 * 5 = 20 B) -> total = 104 B <= 128 B.
            try store.transaction { tx in
                try tx.set(bigPayload, forKey: "k0")
                try tx.set(tinyPayload, forKey: "k1")
                try tx.set(tinyPayload, forKey: "k2")
                try tx.set(tinyPayload, forKey: "k3")
                try tx.set(tinyPayload, forKey: "k4")
            }

            // Target backup: k0 shrinks to tiny (5 B), k1..k4 each grow to mid (4 * 24 = 96 B) -> total = 101 B <= 128 B.
            // If ANY k1..k4 write executes before k0 shrinks, 104 + 19 = 123 (ok for 1st), 2nd hits 142 > 128 -> FAIL!
            let swapBackup = try PluginStorageBackup(
                pluginID: "com.example.swap",
                schemaVersion: 0,
                entries: [
                    "k0": try JSONEncoder().encode(tinyPayload),
                    "k1": try JSONEncoder().encode(midPayload),
                    "k2": try JSONEncoder().encode(midPayload),
                    "k3": try JSONEncoder().encode(midPayload),
                    "k4": try JSONEncoder().encode(midPayload)
                ]
            )

            let mode: PluginStorageRestoreMode = (iteration % 2 == 0) ? .merge : .replaceSchemaKeys
            let report = try store.restoreBackup(swapBackup, schema: schema, mode: mode)
            #expect(report.restoredKeys == ["k0", "k1", "k2", "k3", "k4"])
            #expect(try store.readValue(forKey: "k0", as: String.self) == tinyPayload)
            #expect(try store.readValue(forKey: "k4", as: String.self) == midPayload)

        }

        // Genuinely oversized backup (final total > 128 B) must still fail eagerly without mutating storage.
        let overDir   = dir.appending(path: "oversized-restore", directoryHint: .isDirectory)
        let overStore = try FilePluginStorage(pluginID: "com.example.swap", directory: overDir, limits: limits)
        try overStore.set(tinyPayload, forKey: "k0")

        let oversizedBackup = try PluginStorageBackup(
            pluginID: "com.example.swap",
            schemaVersion: 0,
            entries: [
                "k0": try JSONEncoder().encode(bigPayload),
                "k1": try JSONEncoder().encode(bigPayload)
            ]
        )
        #expect(throws: FilePluginStorageError.self) {
            try overStore.restoreBackup(oversizedBackup, schema: schema, mode: .merge)
        }
        #expect(try overStore.readValue(forKey: "k0", as: String.self) == tinyPayload)
        #expect(try overStore.readData(forKey: "k1") == nil)

    }

}
