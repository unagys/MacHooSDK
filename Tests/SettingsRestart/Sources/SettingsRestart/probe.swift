import Darwin
import Dispatch
import Foundation
import MacHooSDK

private struct ProbeError: Error, CustomStringConvertible { let description: String }
private enum InjectedAbort: Error { case migrationFailed }
private struct Prefs: Sendable, Equatable { var enabled = true, label = "Default", minutes = 25 }
private enum Stage: String {
    case seed, migrateEdit = "migrate-edit", restore, verify
    case failMigrate = "fail-migrate", failWrite = "fail-write", foreignOwner = "foreign-owner"
}

private enum Spec {
    static let ownerID = "dev.example.settings-restart", foreignID = "dev.example.foreign"
    static let localKey = "local_note", skippedKey = "enabled"
    static let markerEnv = "MACHOO_SETTINGS_RESTART_MARKER", markerFile = ".probe-marker"

    static func makeSchema() throws -> SettingsFormSchema<Prefs> {
        try SettingsFormSchema<Prefs>(
            surfaceID: "settings.restart", title: "Settings Restart", defaults: Prefs(),
            validateState: { $0.enabled && $0.minutes < 15 ? "Enabled sessions need at least 15 minutes." : nil }
        ) {
            SettingsSection(id: "general", title: "General") {
                SettingsField.toggle(key: skippedKey, title: "Enabled", binding: \.enabled)
                SettingsField.text(key: "label", title: "Label", binding: \.label, validation: .nonEmpty(maxLength: 64))
                SettingsField.stepper(key: "minutes", title: "Minutes", binding: \.minutes, in: 5...90, step: 5)
            }
        }
    }

    static func v1Migration() -> [PluginStorageMigration] {
        [PluginStorageMigration(targetVersion: 1, summary: "Migrate legacy keys") { tx in
            if let label: String = try tx.value(forKey: "legacy_label") {
                try tx.set(label, forKey: "label")
                try tx.removeValue(forKey: "legacy_label")
            }
            if let minutes: Int = try tx.value(forKey: "legacy_minutes") {
                try tx.set(((min(max(minutes, 5), 90) + 4) / 5) * 5, forKey: "minutes")
                try tx.removeValue(forKey: "legacy_minutes")
            }
        }]
    }
}

/// Runs each persistence operation in a fresh client so in-memory state cannot mask a lost commit.
@main
@MainActor
struct SettingsRestartProbe {
    static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("SettingsRestart failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.isEmpty {
            try runParent()
            print("SettingsRestart passed (migration, validation, selective restore, rollback and isolation).")
            return
        }
        guard args.count == 2, args[0] == "--stage", let stage = Stage(rawValue: args[1]) else {
            throw ProbeError(description: "Unexpected arguments: \(args.joined(separator: " "))")
        }
        try runStage(stage, in: try verifyChildWorkDir())
    }

    private static func runParent() throws {
        let fm = FileManager.default
        let exe = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .resolvingSymlinksInPath()
        try check(fm.isExecutableFile(atPath: exe.path), "Unable to locate probe executable.")

        let workDir = fm.temporaryDirectory.appendingPathComponent("machoo-settings-\(UUID().uuidString)")
        let storeDir = workDir.appendingPathComponent("store", isDirectory: true)
        let storeFile = storeDir.appendingPathComponent(FilePluginStorage.storeFileName)
        let marker = UUID().uuidString

        try fm.createDirectory(at: workDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            _ = chmod(storeDir.path, mode_t(0o700))
            _ = chmod(workDir.path, mode_t(0o700))
            try? fm.removeItem(at: workDir)
        }
        try fm.createDirectory(at: storeDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let markerFile = workDir.appendingPathComponent(Spec.markerFile).path
        try check(
            fm.createFile(atPath: markerFile, contents: Data(marker.utf8), attributes: [.posixPermissions: 0o600]),
            "Failed to create child marker file."
        )

        let spawn: (Stage) throws -> Void = { try runChild($0, exe: exe, cwd: workDir, marker: marker) }
        for stage: Stage in [.seed, .migrateEdit, .restore, .verify] { try spawn(stage) }
        let baseline = try Data(contentsOf: storeFile)

        let verifyIntact: (String) throws -> Void = { label in
            try check(try Data(contentsOf: storeFile) == baseline, "\(label) altered storage.json bytes.")
            try spawn(.verify)
        }

        // Failed migration must roll back without altering on-disk bytes.
        try spawn(.failMigrate)
        try verifyIntact("Failed migration")

        // Genuine read-only directory refusal must fail closed with no stray temp files or byte drift.
        try check(geteuid() != 0, "Run as a regular user to test the read-only directory.")
        try check(chmod(storeDir.path, mode_t(0o500)) == 0, "Failed to lock store directory read-only.")
        try spawn(.failWrite)
        try check(chmod(storeDir.path, mode_t(0o700)) == 0, "Failed to restore directory access.")
        let stray = try fm.contentsOfDirectory(atPath: storeDir.path).filter { $0.hasSuffix(".tmp") }
        try check(stray.isEmpty, "Stray temp files left after refused write: \(stray)")
        try verifyIntact("Refused disk write")

        // Foreign plugin namespace must be refused without mutating owner bytes.
        try spawn(.foreignOwner)
        try verifyIntact("Foreign namespace probe")
    }

    private static func runChild(_ stage: Stage, exe: URL, cwd: URL, marker: String) throws {
        let done = DispatchSemaphore(value: 0)
        let child = Process()
        child.executableURL = exe
        child.currentDirectoryURL = cwd
        child.arguments = ["--stage", stage.rawValue]
        child.environment = [Spec.markerEnv: marker]
        child.standardInput = FileHandle.nullDevice
        child.terminationHandler = { _ in done.signal() }

        try child.run()
        if done.wait(timeout: .now() + .seconds(15)) == .timedOut {
            if child.isRunning { child.terminate() }
            if done.wait(timeout: .now() + .seconds(2)) == .timedOut, child.isRunning {
                _ = kill(child.processIdentifier, SIGKILL)
                _ = done.wait(timeout: .now() + .seconds(2))
            }
            throw ProbeError(description: "Stage '\(stage.rawValue)' timed out.")
        }
        try check(
            child.terminationReason == .exit && child.terminationStatus == 0,
            "Stage '\(stage.rawValue)' exited \(child.terminationStatus) (reason \(child.terminationReason.rawValue))."
        )
    }

    private static func verifyChildWorkDir() throws -> URL {
        guard let expected = ProcessInfo.processInfo.environment[Spec.markerEnv], UUID(uuidString: expected) != nil else {
            throw ProbeError(description: "Missing \(Spec.markerEnv) marker.")
        }
        let workDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let markerURL = workDir.appendingPathComponent(Spec.markerFile)
        var info = stat()
        let isPrivateFile = lstat(markerURL.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
            && info.st_nlink == 1 && info.st_uid == geteuid()
        try check(isPrivateFile, "Child working directory lacks a private regular marker file.")
        try check(try Data(contentsOf: markerURL) == Data(expected.utf8), "Child marker mismatch.")
        return workDir
    }

    private static func runStage(_ stage: Stage, in workDir: URL) throws {
        let storeDir = workDir.appendingPathComponent("store", isDirectory: true)
        let backupURL = workDir.appendingPathComponent("backup.json")
        if stage == .foreignOwner {
            try expectError("Foreign owner") {
                _ = try FilePluginStorage(pluginID: Spec.foreignID, directory: storeDir)
            } match: {
                $0 as? FilePluginStorageError == .namespaceMismatch(expected: Spec.foreignID, found: Spec.ownerID)
            }
            return
        }
        let schema = try Spec.makeSchema()
        let storage = try FilePluginStorage(pluginID: Spec.ownerID, directory: storeDir)
        let openForm = { try SettingsForm(pluginID: Spec.ownerID, schema: schema, storage: storage) }

        switch stage {
        case .seed:
            try storage.transaction { tx in
                try tx.set("Legacy", forKey: "legacy_label")
                try tx.set(17, forKey: "legacy_minutes")
                try tx.set(true, forKey: Spec.skippedKey)
                try tx.set("keep-local", forKey: Spec.localKey)
            }
            let st = try storage.verifyIntegrity()
            try check(st.existsOnDisk && st.schemaVersion == 0 && st.keyCount == 4, "Seed status mismatch.")
        case .migrateEdit:
            let first = try storage.migrate(using: Spec.v1Migration())
            let again = try storage.migrate(using: Spec.v1Migration())
            try check(first.didMigrate && first.appliedVersions == [1] && first.finalVersion == 1, "Migrate failed.")
            try check(!again.didMigrate && again.finalVersion == 1, "Repeat migration was not idempotent.")
            let keys = try storage.readAllKeys()
            try check(!keys.contains("legacy_label") && !keys.contains("legacy_minutes"), "Legacy keys remained.")
            let form = try openForm()
            let migrated = Prefs(enabled: true, label: "Legacy", minutes: 20)
            try check(form.loadIssues.isEmpty && form.values == migrated, "Migrated hydration mismatch.")
            let before = try Data(contentsOf: storage.storeFileURL)
            try expectValidation(key: "label") { _ = try form.commit { $0.label = "   " } }
            try expectValidation(key: nil) { _ = try form.commit { $0.minutes = 10 } }
            try check(form.values == migrated, "Rejected edits mutated SettingsForm.values.")
            try check(try Data(contentsOf: storage.storeFileURL) == before, "Rejected edits changed the store.")
            try check(try form.commit { $0.label = "Focused"; $0.minutes = 45 } != nil, "Valid commit returned nil.")
            let backup = try storage.exportBackup(schema: schema.backupSchema)
            try backup.verifyIntegrity()
            try check(backup.entries[Spec.localKey] == nil, "Unrelated key leaked into backup.")
            try check(Set(backup.entries.keys) == schema.backupSchema.allKeys, "Exported backup keys mismatch.")
            try JSONEncoder().encode(backup).write(to: backupURL, options: .atomic)
        case .restore:
            let form = try openForm()
            let edited = Prefs(enabled: true, label: "Focused", minutes: 45)
            try check(form.loadIssues.isEmpty && form.values == edited, "Edited values did not persist across reopen.")
            _ = try form.commit { $0.enabled = false; $0.label = "Mutated"; $0.minutes = 60 }
            let backup = try JSONDecoder().decode(PluginStorageBackup.self, from: Data(contentsOf: backupURL))
            try backup.verifyIntegrity()
            let report = try storage.restoreBackup(
                backup, schema: schema.backupSchema, disabledKeys: [Spec.skippedKey], mode: .replaceSchemaKeys
            )
            let ok = report.restoredKeys == ["label", "minutes"]
                && report.skippedKeys == [Spec.skippedKey] && report.removedKeys.isEmpty
            try check(ok, "Unexpected selective restore report.")
        case .verify:
            let st = try storage.verifyIntegrity()
            let form = try openForm()
            let expected = Prefs(enabled: false, label: "Focused", minutes: 45)
            try check(st.schemaVersion == 1 && form.loadIssues.isEmpty && form.values == expected, "Reopen mismatch.")
            try check(try storage.readValue(forKey: Spec.localKey, as: String.self) == "keep-local", "Local key lost.")
        case .failMigrate:
            let failing = Spec.v1Migration() + [PluginStorageMigration(targetVersion: 2, summary: "Abort v2") { tx in
                try tx.set("BROKEN", forKey: "label")
                try tx.removeValue(forKey: Spec.localKey)
                throw InjectedAbort.migrationFailed
            }]
            try expectError("Failing v2 migration", { _ = try storage.migrate(using: failing) }) { $0 is InjectedAbort }
            try check(try storage.schemaVersion() == 1, "Failed migration advanced schemaVersion.")
        case .failWrite:
            let form = try openForm()
            let before = form.values
            try expectError("Read-only commit", { _ = try form.commit { $0.label = "Blocked"; $0.minutes = 75 } }) {
                switch $0 { case SettingsFormError.persistenceFailed: return true; default: return false }
            }
            try check(form.values == before, "Refused disk write mutated SettingsForm.values.")
        case .foreignOwner: break
        }
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw ProbeError(description: message) }
    }

    private static func expectValidation(key expected: String?, _ body: () throws -> Void) throws {
        try expectError("Validation(\(expected ?? "form"))", body) {
            switch $0 { case SettingsFormError.validationFailed(let k, _): return k == expected; default: return false }
        }
    }

    private static func expectError(_ label: String, _ body: () throws -> Void, match: (any Error) -> Bool) throws {
        do { try body() } catch {
            try check(match(error), "\(label) threw unexpected error: \(error)")
            return
        }
        throw ProbeError(description: "\(label) unexpectedly succeeded.")
    }
}
