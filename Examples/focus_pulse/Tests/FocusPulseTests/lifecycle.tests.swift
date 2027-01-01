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

    @Test("Preserves a confirmed stay-awake grant across recovery and releases it cleanly on disable")
    func recoverWhileHoldingPreservesConfirmedGrantAndReleasesOnDisable() async throws {

        let capabilities = MockHostCapabilities()
        let harness      = PluginTestHarness(capabilities: capabilities)
        let plugin       = FocusPulsePlugin()
        let id           = try await harness.load(plugin).id

        try await harness.send(actionID: "toggleStayAwake", to: id)
        #expect(plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.backing.activeAssertion != nil)

        try await harness.send(actionID: "recover", to: id)
        #expect(plugin.state.telemetry.stayAwakeActive == (capabilities.backing.activeAssertion != nil))
        #expect(plugin.state.telemetry.stayAwakeActive)

        try await harness.registry.disable(pluginID: id)
        #expect(capabilities.releasedSleepAssertionIDs.contains(FocusPulseServiceClient.stayAwakeAssertionID))
        #expect(capabilities.backing.activeAssertion == nil)
        #expect(!plugin.state.telemetry.stayAwakeActive)

        await harness.tearDown()

    }

    @Test("Ignores recovery and queued UI actions during suspended disable without rebinding context or subscriptions")
    func recoverDuringSuspendedDisableDoesNotRebindContextOrSubscriptions() async throws {

        let capabilities = MockHostCapabilities()
        let entered      = AsyncStream.makeStream(of: Bool.self)
        let resume       = AsyncStream.makeStream(of: Bool.self)
        let original     = capabilities.backing.onReleaseSleepAssertion

        capabilities.backing.onReleaseSleepAssertion = { assertionID in
            entered.continuation.yield(true)
            for await _ in resume.stream { break }
            try await original?(assertionID)
        }

        let harness = PluginTestHarness(capabilities: capabilities)
        let plugin  = FocusPulsePlugin()
        let id      = try await harness.load(plugin).id

        try await harness.send(actionID: "toggleStayAwake", to: id)
        #expect(plugin.state.telemetry.stayAwakeActive)

        let disableWork = Task { @MainActor in
            try await harness.registry.disable(pluginID: id)
        }
        for await _ in entered.stream { break }

        // Deliver recovery while `deactivate()` is suspended inside `releaseAssertion`.
        try? await harness.send(actionID: "recover", to: id)
        try? await harness.send(actionID: "pulse", to: id)

        resume.continuation.yield(true)
        try await disableWork.value

        #expect(plugin.state.phase == .idle)
        #expect(plugin.state.activeSubscriptionCount == 0)
        #expect(!plugin.state.isStorageBound)
        #expect(capabilities.backing.onFocusChanged.listenerCount == 0)
        #expect(capabilities.backing.onActiveAppChanged.listenerCount == 0)
        #expect(capabilities.backing.onBatteryChanged.listenerCount == 0)
        #expect(capabilities.backing.onDisplaySleepChanged.listenerCount == 0)

        if case .success = plugin.applySettingsDraft(plugin.state.settings) {

            Issue.record("applySettingsDraft must not succeed after disable completes.")

        }

        await harness.tearDown()

    }

    @Test("Serializes concurrent toggleStayAwake intent inside FIFO so a duplicate acquire throw cannot orphan the first grant")
    func concurrentToggleStayAwakeNeverOrphansAssertionWhenSecondDuplicateHookThrows() async throws {

        @MainActor
        final class HookState {

            var acquireCalls = 0

        }

        let hookState    = HookState()
        let capabilities = MockHostCapabilities()
        let firstEntered = AsyncStream.makeStream(of: Bool.self)
        let firstResume  = AsyncStream.makeStream(of: Bool.self)
        let origAcquire  = capabilities.backing.onAcquireSleepAssertion

        capabilities.backing.onAcquireSleepAssertion = { assertion in
            hookState.acquireCalls += 1
            if hookState.acquireCalls == 1 {

                firstEntered.continuation.yield(true)
                for await _ in firstResume.stream { break }
                try await origAcquire?(assertion)

            } else {

                throw FocusPulseServiceError.capabilityUnavailable(
                    capability: "SleepAssertion",
                    reason: "Duplicate assertion acquisition rejected"
                )

            }
        }

        let harness = PluginTestHarness(capabilities: capabilities)
        let plugin  = FocusPulsePlugin()
        let id      = try await harness.load(plugin).id

        let firstToggle = Task { @MainActor in
            try await harness.send(actionID: "toggleStayAwake", to: id)
        }
        for await _ in firstEntered.stream { break }

        // Fire second toggle while first acquire is suspended.
        let secondToggle = Task { @MainActor in
            try await harness.send(actionID: "toggleStayAwake", to: id)
        }
        await Task.yield()

        firstResume.continuation.yield(true)
        try await firstToggle.value
        try await secondToggle.value

        // Toggle #1 acquired and Toggle #2 evaluated intent inside FIFO and released cleanly — no duplicate acquire, no orphan!
        #expect(hookState.acquireCalls == 1)
        #expect(plugin.state.telemetry.stayAwakeActive == (capabilities.backing.activeAssertion != nil))
        #expect(!plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.backing.activeAssertion == nil)
        #expect(capabilities.releasedSleepAssertionIDs.contains(FocusPulseServiceClient.stayAwakeAssertionID))

        try await harness.registry.disable(pluginID: id)
        #expect(capabilities.backing.activeAssertion == nil)

        await harness.tearDown()

    }

    @Test("Preserves stay-awake ownership if a release call throws so subsequent disable still releases the assertion")
    func failedReleasePreservesOwnershipUntilDisableReleases() async throws {

        @MainActor
        final class ReleaseState {

            var shouldFailNextRelease = true

        }

        let releaseState = ReleaseState()
        let capabilities = MockHostCapabilities()
        let origRelease  = capabilities.backing.onReleaseSleepAssertion

        capabilities.backing.onReleaseSleepAssertion = { assertionID in
            if releaseState.shouldFailNextRelease {

                releaseState.shouldFailNextRelease = false
                throw FocusPulseServiceError.capabilityUnavailable(
                    capability: "SleepAssertion",
                    reason: "Transient release timeout"
                )

            }
            try await origRelease?(assertionID)
        }

        let harness = PluginTestHarness(capabilities: capabilities)
        let plugin  = FocusPulsePlugin()
        let id      = try await harness.load(plugin).id

        try await harness.send(actionID: "toggleStayAwake", to: id)
        #expect(plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.backing.activeAssertion != nil)

        // Release fails transiently — hook did not release yet, so ownership must remain intact.
        try await harness.send(actionID: "toggleStayAwake", to: id)
        #expect(plugin.state.phase == .error)
        #expect(plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.releasedSleepAssertionIDs.isEmpty)

        // Subsequent disable must still release the held assertion once the transport recovers.
        try await harness.registry.disable(pluginID: id)
        #expect(capabilities.backing.activeAssertion == nil)
        #expect(capabilities.releasedSleepAssertionIDs.contains(FocusPulseServiceClient.stayAwakeAssertionID))

        await harness.tearDown()

    }

    @Test("Fences queued UI action callbacks scheduled right before disable so stale tasks never rebind or mutate")
    func queuedUIActionScheduledBeforeDisableIsFenced() async throws {

        let capabilities = MockHostCapabilities()
        let harness      = PluginTestHarness(capabilities: capabilities)
        let plugin       = FocusPulsePlugin()
        let id           = try await harness.load(plugin).id

        // Queue UI callbacks synchronously right before disabling (simulating a button tap racing teardown).
        plugin.enqueueUIAction("recover")
        plugin.enqueueUIAction("pulse")
        try await harness.registry.disable(pluginID: id)

        // Yield to let the queued main-actor Tasks execute after disable completed.
        await Task.yield()
        try await Task.sleep(for: .milliseconds(15))

        #expect(plugin.state.phase == .idle)
        #expect(plugin.state.pulseCount == 0)
        #expect(plugin.state.activeSubscriptionCount == 0)
        #expect(!plugin.state.isStorageBound)
        #expect(capabilities.backing.onFocusChanged.listenerCount == 0)
        if case .success = plugin.applySettingsDraft(plugin.state.settings) {

            Issue.record("applySettingsDraft must remain disabled after fenced UI callbacks drain.")

        }

        await harness.tearDown()

    }

}
