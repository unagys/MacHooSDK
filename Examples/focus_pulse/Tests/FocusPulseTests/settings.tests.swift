import FocusPulseExtension
import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

/// Verifies Settings validation rules, `PluginStorage` persistence, corruption recovery,
/// native `SettingsPage` mounting, and state restoration across reloads.
@Suite("FocusPulse Settings")
@MainActor
struct FocusPulseSettingsTests {

    @Test("Rejects invalid settings drafts without corrupting stored values")
    func rejectsInvalidDraftsAndPreservesStorage() async throws {

        let harness  = PluginTestHarness()
        let plugin   = FocusPulsePlugin()
        let manifest = try await harness.load(plugin)

        let validInitial = FocusPulseSettings(
            sessionLabel: "Design Review",
            targetMinutes: 40,
            cooldownMinutes: 10,
            cadence: .steady,
            autoPauseOnLowPower: true,
            hapticsEnabled: true,
            accentHex: "#0A84FF"
        )
        let saved = plugin.applySettingsDraft(validInitial)
        if case .failure(let error) = saved {

            Issue.record("Expected valid draft to save, got: \(error.localizedDescription)")

        }

        // Cross-field and format violations: empty label, target out of range, cooldown >= target, bad hex.
        let invalidDraft = FocusPulseSettings(
            sessionLabel: "   ",
            targetMinutes: 3,
            cooldownMinutes: 10,
            cadence: .deep,
            autoPauseOnLowPower: false,
            hapticsEnabled: false,
            accentHex: "blue"
        )
        let result = plugin.applySettingsDraft(invalidDraft)
        switch result {
        case .success:
            Issue.record("Invalid draft should have been rejected.")
        case .failure(let error):
            let codes = Set(error.issues.map(\.id))
            #expect(codes.contains("sessionLabel.empty"))
            #expect(codes.contains("targetMinutes.outOfRange"))
            #expect(codes.contains("cooldownMinutes.exceedsTarget"))
            #expect(codes.contains("accentHex.invalidHex"))
        }

        // Previously persisted valid settings must remain completely untouched.
        #expect(plugin.state.settings == validInitial)
        #expect(plugin.state.feedback.outcome == .failed)
        let storage = try #require(harness.registry.storage(for: manifest.id))
        #expect(try storage.value(forKey: FocusPulseSettings.StorageKey.sessionLabel, as: String.self) == "Design Review")
        #expect(try storage.value(forKey: FocusPulseSettings.StorageKey.targetMinutes, as: Int.self) == 40)

        await harness.tearDown()

    }

    @Test("Persists keys matching backupSchema, restores across disable/enable and hotSwap, and recovers from corrupt storage")
    func persistenceRestorationAndCorruptionRecovery() async throws {

        let harness  = PluginTestHarness()
        let plugin   = FocusPulsePlugin()
        let manifest = try await harness.load(plugin)

        // Mount native SettingsPage cleanly.
        #expect(plugin.settingsPage?.makeView() != nil)

        // Apply settings with unnormalized whitespace and lowercase hex.
        let draft = FocusPulseSettings(
            sessionLabel: "  Writing Sprint  ",
            targetMinutes: 45,
            cooldownMinutes: 5,
            cadence: .deep,
            autoPauseOnLowPower: false,
            hapticsEnabled: true,
            accentHex: "ff9f0a"
        )
        let applyResult = plugin.applySettingsDraft(draft)
        if case .success(let normalized) = applyResult {

            #expect(normalized.sessionLabel == "Writing Sprint")
            #expect(normalized.accentHex == "#FF9F0A")

        } else {

            Issue.record("Normalized draft should succeed.")

        }

        try await harness.send(actionID: "pulse", to: manifest.id)
        try await harness.send(actionID: "pulse", to: manifest.id)
        #expect(plugin.state.pulseCount == 2)

        let storage = try #require(harness.registry.storage(for: manifest.id))
        #expect(storage.allKeys().isSubset(of: plugin.backupSchema.allKeys))

        // Disable and re-enable must rehydrate persisted settings and session count.
        try await harness.registry.disable(pluginID: manifest.id)
        try await harness.registry.enable(pluginID: manifest.id)
        #expect(plugin.state.settings.sessionLabel == "Writing Sprint")
        #expect(plugin.state.settings.targetMinutes == 45)
        #expect(plugin.state.settings.accentHex == "#FF9F0A")
        #expect(plugin.state.pulseCount == 2)
        #expect(plugin.state.didRestoreState)

        // Hot-swap into a brand-new plugin instance preserves both storage and reload state.
        let replacement = FocusPulsePlugin()
        let swapResult  = try await harness.hotSwap(pluginID: manifest.id, with: replacement)
        #expect(swapResult.restoredState)
        #expect(replacement.state.settings.sessionLabel == "Writing Sprint")
        #expect(replacement.state.pulseCount == 2)
        #expect(replacement.state.selectedCadence == .deep)

        // Corrupt storage recovers gracefully to defaults instead of crashing activation.
        try await harness.registry.disable(pluginID: manifest.id)
        try storage.setData(Data("not-valid-json".utf8), forKey: FocusPulseSettings.StorageKey.targetMinutes)
        storage.removeValue(forKey: FocusPulseSettings.StorageKey.runtimeSnapshot)

        try await harness.registry.enable(pluginID: manifest.id)
        #expect(replacement.state.settings == .default)
        #expect(!replacement.state.didRestoreSessionSnapshot)
        #expect(replacement.state.pulseCount == 0)
        #expect(replacement.state.feedback.message.contains("Recovered default settings"))

        await harness.tearDown()

    }

    @Test("Fails reset while disabled and propagates storage write errors on apply and reset without mutating UI state")
    func failsDisabledResetAndPropagatesStorageWriteFailures() async throws {

        let storage = FaultInjectingPluginStorage(pluginID: FocusPulsePlugin.pluginID)
        let registry = MacHooRegistry(
            environment: HostEnvironmentInfo(surfaceKind: .dynamicIsland, cameraCutout: .standardPill),
            capabilities: MockHostCapabilities(),
            storageFactory: { _ in storage }
        )
        let plugin = FocusPulsePlugin()
        try registry.register(plugin)
        try await registry.enable(pluginID: plugin.manifest.id)

        let saved = FocusPulseSettings(
            sessionLabel: "Focus Anchor",
            targetMinutes: 35,
            cooldownMinutes: 5,
            cadence: .deep,
            autoPauseOnLowPower: true,
            hapticsEnabled: true,
            accentHex: "#30D158"
        )
        if case .failure(let error) = plugin.applySettingsDraft(saved) {

            Issue.record("Expected initial save to succeed, got: \(error.localizedDescription)")

        }

        // 1. Disabled reset must fail explicitly and preserve saved state and storage.
        try await registry.disable(pluginID: plugin.manifest.id)
        #expect(!plugin.state.isStorageBound)

        let disabledReset = plugin.resetSettingsToDefault()
        switch disabledReset {
        case .success:
            Issue.record("Expected resetSettingsToDefault to fail while plugin is disabled.")
        case .failure(let error):
            #expect(error.issues.contains { $0.code == "pluginInactive" })
        }
        #expect(plugin.state.settings == saved)
        #expect(try storage.value(forKey: FocusPulseSettings.StorageKey.sessionLabel, as: String.self) == "Focus Anchor")

        // 2. Re-enable and inject storage write failure: both apply and reset must fail before committing UI state.
        try await registry.enable(pluginID: plugin.manifest.id)
        #expect(plugin.state.isStorageBound)
        storage.failWrites = true

        let candidateDraft = FocusPulseSettings(
            sessionLabel: "Unsaved Draft",
            targetMinutes: 50,
            cooldownMinutes: 10,
            cadence: .calm,
            autoPauseOnLowPower: false,
            hapticsEnabled: false,
            accentHex: "#FF9F0A"
        )
        let failingApply = plugin.applySettingsDraft(candidateDraft)
        switch failingApply {
        case .success:
            Issue.record("Expected applySettingsDraft to propagate storage write failure.")
        case .failure(let error):
            #expect(error.issues.contains { $0.code == "storageError" })
        }
        #expect(plugin.state.settings == saved)
        #expect(plugin.state.selectedCadence == .deep)
        #expect(plugin.state.feedback.outcome == .failed)

        let failingReset = plugin.resetSettingsToDefault()
        switch failingReset {
        case .success:
            Issue.record("Expected resetSettingsToDefault to propagate storage write failure.")
        case .failure(let error):
            #expect(error.issues.contains { $0.code == "storageError" })
        }
        #expect(plugin.state.settings == saved)
        #expect(plugin.state.selectedCadence == .deep)
        #expect(plugin.state.feedback.outcome == .failed)
        #expect(try storage.value(forKey: FocusPulseSettings.StorageKey.sessionLabel, as: String.self) == "Focus Anchor")

        // 3. Clearing the storage fault allows reset to persist and commit defaults cleanly.
        storage.failWrites = false
        let recoveredReset = plugin.resetSettingsToDefault()
        if case .failure(let error) = recoveredReset {

            Issue.record("Expected resetSettingsToDefault to succeed once storage recovers, got: \(error.localizedDescription)")

        }
        #expect(plugin.state.settings == .default)
        #expect(plugin.state.selectedCadence == FocusPulseSettings.default.cadence)

        await registry.tearDownAll()

    }

}

private final class FaultInjectingPluginStorage: PluginStorage, @unchecked Sendable {

    let pluginID: String
    private let lock = NSLock()
    private var entries: [String: Data] = [:]
    var failWrites = false

    init(pluginID: String) {

        self.pluginID = pluginID

    }

    func data(forKey key: String) -> Data? {

        lock.withLock { entries[key] }

    }

    func setData(_ data: Data?, forKey key: String) throws {

        try lock.withLock {

            if failWrites {

                throw FocusPulseServiceError.capabilityUnavailable(
                    capability: "PluginStorage",
                    reason: "Simulated disk write failure."
                )

            }

            if let data {

                entries[key] = data

            } else {

                entries.removeValue(forKey: key)

            }

        }

    }

    func removeValue(forKey key: String) {

        lock.withLock { _ = entries.removeValue(forKey: key) }

    }

    func allKeys() -> Set<String> {

        lock.withLock { Set(entries.keys) }

    }

    func removeAll() {

        lock.withLock { entries.removeAll() }

    }

}
