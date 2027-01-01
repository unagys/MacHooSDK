import FocusPulseExtension
import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

/// Regression tests covering async stay-awake teardown races, denied grant adoption on hot swap,
/// assertion ID serialization across sessions, and unbound/failing Settings persistence.
@Suite("FocusPulse Lifecycle Regressions")
@MainActor
struct FocusPulseLifecycleRegressionTests {

    @Test("Compensates a suspended stay-awake acquisition that completes after deactivation")
    func suspendedAcquireCompensatedAfterDisable() async throws {

        let capabilities = MockHostCapabilities()
        let entered      = AsyncStream.makeStream(of: Bool.self)
        let resume       = AsyncStream.makeStream(of: Bool.self)
        let original     = capabilities.backing.onAcquireSleepAssertion

        capabilities.backing.onAcquireSleepAssertion = { assertion in
            entered.continuation.yield(true)
            for await _ in resume.stream { break }
            try await original?(assertion)
        }

        let harness = PluginTestHarness(capabilities: capabilities)
        let plugin  = FocusPulsePlugin()
        let id      = try await harness.load(plugin).id

        let work = Task { @MainActor in
            try await harness.send(actionID: "toggleStayAwake", to: id)
        }
        for await _ in entered.stream { break }

        // Deactivate while acquisition is suspended inside the provider hook.
        try await harness.registry.disable(pluginID: id)
        #expect(plugin.state.phase == .idle)

        // Resume late success after deactivation.
        resume.continuation.yield(true)
        _ = await work.result

        #expect(!plugin.state.telemetry.stayAwakeActive)
        #expect(plugin.state.phase == .idle)
        #expect(capabilities.releasedSleepAssertionIDs.contains(FocusPulseServiceClient.stayAwakeAssertionID))
        #expect(capabilities.backing.activeAssertion == nil)
        #expect(harness.registry.activities(for: id).isEmpty)
        #expect(plugin.state.feedback.actionID == "deactivate")

        let stored = try harness.registry.storage(for: id)?.value(
            forKey: FocusPulseSettings.StorageKey.runtimeSnapshot,
            as: FocusPulseReloadSnapshot.self
        )
        #expect(stored?.stayAwakeRequested == false)

        await harness.tearDown()

    }

    @Test("Serializes assertion ID reuse so stale late cleanup cannot release a newer session assertion")
    func lateCleanupCannotReleaseNewerSessionAssertion() async throws {

        @MainActor
        final class HookState {

            var callCount = 0
            var eventLog: [String] = []

        }

        let hookState    = HookState()
        let capabilities = MockHostCapabilities()
        let firstEntered = AsyncStream.makeStream(of: Bool.self)
        let firstResume  = AsyncStream.makeStream(of: Bool.self)
        let origAcquire  = capabilities.backing.onAcquireSleepAssertion
        let origRelease  = capabilities.backing.onReleaseSleepAssertion

        capabilities.backing.onAcquireSleepAssertion = { assertion in
            hookState.callCount += 1
            let call = hookState.callCount
            hookState.eventLog.append("acquire:\(call):start")
            if call == 1 {

                firstEntered.continuation.yield(true)
                for await _ in firstResume.stream { break }

            }
            try await origAcquire?(assertion)
            hookState.eventLog.append("acquire:\(call):done")
        }

        capabilities.backing.onReleaseSleepAssertion = { assertionID in
            hookState.eventLog.append("release:\(assertionID)")
            try await origRelease?(assertionID)
        }

        let harness = PluginTestHarness(capabilities: capabilities)
        let plugin  = FocusPulsePlugin()
        let id      = try await harness.load(plugin).id

        let staleAcquire = Task { @MainActor in
            try await harness.send(actionID: "toggleStayAwake", to: id)
        }
        for await _ in firstEntered.stream { break }

        // Disable session 1 and immediately re-enable session 2 while session 1 acquire is suspended.
        try await harness.registry.disable(pluginID: id)
        try await harness.registry.enable(pluginID: id)

        // Start session 2's acquire on the same assertion ID; it must serialize behind session 1 cleanup.
        let freshAcquire = Task { @MainActor in
            try await harness.send(actionID: "toggleStayAwake", to: id)
        }
        await Task.yield()

        // Unblock session 1; its compensating release must complete BEFORE session 2 acquires.
        firstResume.continuation.yield(true)
        _ = await staleAcquire.result
        try await freshAcquire.value

        #expect(plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.backing.activeAssertion?.assertionID == FocusPulseServiceClient.stayAwakeAssertionID)

        let releaseIndex = hookState.eventLog.firstIndex(of: "release:\(FocusPulseServiceClient.stayAwakeAssertionID)")
        let secondAcquireStart = hookState.eventLog.firstIndex(of: "acquire:2:start")
        let unwrappedRelease = try #require(releaseIndex)
        let unwrappedSecond  = try #require(secondAcquireStart)
        #expect(unwrappedRelease < unwrappedSecond)

        await harness.tearDown()

    }

    @Test("Does not adopt a denied stay-awake assertion after hot swap or disable/enable")
    func deniedStayAwakeNotAdoptedAfterHotSwapOrReenable() async throws {

        let capabilities = MockHostCapabilities()
        capabilities.backing.onAcquireSleepAssertion = { _ in
            throw FocusPulseServiceError.permissionDenied(
                permission: .systemEvents,
                reason: "Simulated denial"
            )
        }

        let harness = PluginTestHarness(capabilities: capabilities)
        let plugin  = FocusPulsePlugin()
        let id      = try await harness.load(plugin).id

        try await harness.send(actionID: "toggleStayAwake", to: id)
        #expect(plugin.state.phase == .denied)
        #expect(!plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.acquiredSleepAssertions.isEmpty)

        // Pinned SDK optimistically populated activeAssertion before throwing; hot swap must NOT adopt it.
        let replacement = FocusPulsePlugin()
        try await harness.hotSwap(pluginID: id, with: replacement)
        #expect(capabilities.acquiredSleepAssertions.isEmpty)
        #expect(!replacement.state.telemetry.stayAwakeActive)

        // Disable + enable must also refuse to adopt the unconfirmed assertion.
        try await harness.registry.disable(pluginID: id)
        try await harness.registry.enable(pluginID: id)
        #expect(!replacement.state.telemetry.stayAwakeActive)

        await harness.tearDown()

    }

    @Test("Rejects settings apply while disabled and preserves previously persisted values")
    func disabledSettingsApplyFailsExplicitly() async throws {

        let harness = PluginTestHarness()
        let plugin  = FocusPulsePlugin()
        let id      = try await harness.load(plugin).id

        var draft = plugin.state.settings
        draft.sessionLabel = "First"
        _ = try plugin.applySettingsDraft(draft).get()

        try await harness.registry.disable(pluginID: id)

        draft.sessionLabel = "Second"
        let disabledResult = plugin.applySettingsDraft(draft)
        if case .success = disabledResult {

            Issue.record("applySettingsDraft must fail when plugin is disabled/unbound.")

        }
        #expect(plugin.state.settings.sessionLabel == "First")

        try await harness.registry.enable(pluginID: id)
        #expect(plugin.state.settings.sessionLabel == "First")

        await harness.tearDown()

    }

}
