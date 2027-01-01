import Foundation
@testable import MacHooSDK
import MacHooSDKTesting
import SwiftUI
import Testing

// MARK: - Fixtures

/// Records lifecycle calls, routed actions, and controlled activation failures for `MacHooRegistry` tests.
@MainActor
private final class SpyPlugin: MacHooPlugin {

    let manifest: PluginManifest
    let commands: [PluginCommand]
    let shortcuts: [ShortcutDescriptor]
    let settingsPage: SettingsPage?

    var activateCount                 = 0
    var deactivateCount               = 0
    var receivedActions: [PluginAction] = []
    var shouldFailActivation          = false
    var publishBeforeFailing          = false
    var onDeactivate: (() async -> Void)?
    var onRestore: (() async -> Void)?
    var onActivate: (() async -> Void)?
    var lastContext: (any MacHooHostContext)?
    var reloadValue: Data?

    init(
        id: String,
        name: String = "Spy",
        category: PluginCategory = .utilities,
        includeCapabilities: Bool = false
    ) {

        self.manifest = PluginManifest(
            id: id,
            name: name,
            version: "1.0.0",
            summary: "Test spy plugin.",
            category: category
        )

        if includeCapabilities {

            let shortcut      = ShortcutDescriptor(id: "ping", title: "Ping", key: "k", modifiers: [.command])
            self.shortcuts    = [shortcut]
            self.commands     = [PluginCommand(id: "ping", title: "Ping", defaultShortcut: shortcut)]
            self.settingsPage = SettingsPage(id: id, title: name, category: category) {
                Text(name)
            }

        } else {

            self.shortcuts    = []
            self.commands     = []
            self.settingsPage = nil

        }

    }

    func activate(in context: any MacHooHostContext) async throws {

        activateCount += 1
        lastContext = context
        await onActivate?()

        if publishBeforeFailing || !shouldFailActivation {

            try context.publish(
                NotchActivity(
                    id: "main",
                    pluginID: manifest.id,
                    content: NotchContent(title: manifest.name)
                )
            )

        }

        if shouldFailActivation {

            throw SampleActivationFailure()

        }

    }

    func deactivate() async {

        deactivateCount += 1
        reloadValue = nil
        await onDeactivate?()

    }

    func captureReloadState() -> Data? { reloadValue }

    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        reloadValue = data
        await onRestore?()

    }

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        receivedActions.append(action)

        if action.actionID == "relay" {

            try await context.dispatch(
                PluginAction(pluginID: manifest.id, actionID: "relayed", parameters: action.parameters)
            )

        }

    }

}

/// Represents a sentinel error thrown by `SpyPlugin` during simulated activation failures.
private struct SampleActivationFailure: Error, Equatable {}

// MARK: - Tests

/// Verifies `MacHooRegistry` registration, lifecycle transitions, rollback, action routing, and teardown ordering.
@Suite("MacHooRegistry Lifecycle")
@MainActor
struct MacHooRegistryTests {

    @Test("Register, enable, idempotent enable, disable, and unregister enforce lifecycle guarantees")
    func fullLifecycleTransitions() async throws {

        let registry = MacHooRegistry()
        let plugin   = SpyPlugin(id: "com.example.lifecycle", name: "Lifecycle", includeCapabilities: true)

        try registry.register(plugin)
        #expect(registry.state(for: plugin.manifest.id) == .registered)
        #expect(!registry.isEnabled(pluginID: plugin.manifest.id))
        #expect(registry.allCommands().isEmpty)
        #expect(registry.allCommands(includeDisabled: true).count == 1)

        try await registry.enable(pluginID: plugin.manifest.id)
        #expect(registry.isEnabled(pluginID: plugin.manifest.id))
        #expect(plugin.activateCount == 1)
        #expect(registry.activities(for: plugin.manifest.id).count == 1)
        #expect(registry.allCommands().count == 1)
        #expect(registry.allShortcuts().count == 1)
        #expect(registry.allSettingsPages().count == 1)

        // Idempotency guard: enabling an active plugin must not re-run `activate(in:)` and
        // duplicate subscriptions or published host state.
        try await registry.enable(pluginID: plugin.manifest.id)
        #expect(plugin.activateCount == 1)

        try await registry.disable(pluginID: plugin.manifest.id)
        #expect(registry.state(for: plugin.manifest.id) == .registered)
        #expect(plugin.deactivateCount == 1)
        #expect(registry.activities(for: plugin.manifest.id).isEmpty)

        // Same contract in reverse: disabling an idle plugin must not double-fire `deactivate()`.
        try await registry.disable(pluginID: plugin.manifest.id)
        #expect(plugin.deactivateCount == 1)

        try await registry.enable(pluginID: plugin.manifest.id)
        try await registry.unregister(pluginID: plugin.manifest.id)
        #expect(plugin.deactivateCount == 2)
        #expect(registry.plugin(id: plugin.manifest.id) == nil)
        #expect(registry.activeActivities.isEmpty)

    }

    @Test("Duplicate plugin ID registration is rejected without mutating existing entry")
    func duplicatePluginIDRejected() throws {

        let registry = MacHooRegistry()
        let first    = SpyPlugin(id: "com.example.dup", name: "First")
        let second   = SpyPlugin(id: "com.example.dup", name: "Second")

        try registry.register(first)

        #expect(throws: MacHooError.duplicatePluginID("com.example.dup")) {
            try registry.register(second)
        }
        #expect(registry.manifest(for: "com.example.dup")?.name == "First")

    }

    @Test("Failed activation rolls back partially published activities and marks plugin failed")
    func failedActivationRollback() async throws {

        // Publish an activity before throwing so rollback actually has orphaned state to scrub;
        // leaving zombie activities behind after a failed `activate(in:)` is how ghost pills happen.
        let registry                = MacHooRegistry()
        let plugin                  = SpyPlugin(id: "com.example.flaky")
        plugin.shouldFailActivation = true
        plugin.publishBeforeFailing = true

        try registry.register(plugin)

        await #expect(throws: SampleActivationFailure.self) {
            try await registry.enable(pluginID: plugin.manifest.id)
        }

        #expect(registry.state(for: plugin.manifest.id) == .failed)
        #expect(registry.activities(for: plugin.manifest.id).isEmpty)

        // A `.failed` plugin is not permanently bricked; retrying once the fault clears must recover.
        plugin.shouldFailActivation = false
        try await registry.enable(pluginID: plugin.manifest.id)
        #expect(registry.state(for: plugin.manifest.id) == .active)
        #expect(registry.activities(for: plugin.manifest.id).count == 1)

    }

    @Test("First native load checks identity and leaves a failed start retryable")
    func firstLoadRetry() async throws {

        let registry = MacHooRegistry()
        let id = "com.example.load"
        let other = SpyPlugin(id: "com.example.other")
        await #expect(throws: MacHooError.pluginIDMismatch(expected: id, actual: other.manifest.id)) {
            try await registry.installOrSwap(pluginID: id, with: other)
        }
        #expect(other.activateCount == 0)
        let first = SpyPlugin(id: id)
        first.shouldFailActivation = true
        await #expect(throws: SampleActivationFailure.self) {
            try await registry.installOrSwap(pluginID: id, with: first)
        }
        #expect(registry.pluginInfos.isEmpty)
        let retry = SpyPlugin(id: id)
        let result = try await registry.installOrSwap(pluginID: id, with: retry)
        #expect(result.activeActivityCount == 1)
        #expect(retry.activateCount == 1)
        #expect(registry.pluginInfos.map(\.id) == [id])
        await registry.tearDownAll()

    }

    @Test("A failed native update restores the old instance, activity, state and actions")
    func rollbackAfterFailedSwap() async throws {

        let registry = MacHooRegistry()
        let id = "com.example.counter"
        let current = SpyPlugin(id: id, name: "Working", includeCapabilities: true)
        let rejected = SpyPlugin(id: id, name: "Rejected")
        rejected.publishBeforeFailing = true
        rejected.shouldFailActivation = true
        try registry.register(current)
        try await registry.enable(pluginID: id)
        current.reloadValue = Data([7])
        let old = try #require(current.lastContext)

        await #expect(throws: SampleActivationFailure.self) {
            try await registry.hotSwap(pluginID: id, with: rejected)
        }

        #expect(registry.reloadGeneration == 0)
        #expect(registry.isEnabled(pluginID: id))
        #expect(current.reloadValue == Data([7]))
        #expect(registry.allSettingsPages().first?.page.title == "Working")
        #expect(rejected.deactivateCount == 1)
        old.dismissAllActivities()
        rejected.lastContext?.dismissAllActivities()
        #expect(registry.activity(pluginID: id, id: "main")?.content?.title == "Working")
        try await registry.sendAction(PluginAction(pluginID: id, actionID: "ping"))
        #expect(current.receivedActions.count == 1)
        await registry.tearDownAll()

    }

    @Test("Old contexts cannot publish, dismiss, or relay after an update or a disable and re-enable")
    func retiredContextsCannotChangeNewInstance() async throws {

        let registry = MacHooRegistry()
        let id = "com.example.retired"
        let first = SpyPlugin(id: id, name: "First")
        let second = SpyPlugin(id: id, name: "Second")
        try registry.register(first)
        try await registry.enable(pluginID: id)
        let old = try #require(first.lastContext)
        try await registry.hotSwap(pluginID: id, with: second)
        let disabled = try #require(second.lastContext)
        try await registry.disable(pluginID: id)
        try await registry.enable(pluginID: id)

        for stale in [old, disabled] {
            stale.dismissActivity(id: "main")
            #expect(stale.activeActivities().isEmpty)
            #expect(throws: MacHooError.pluginNotActive(id)) {
                try stale.publish(NotchActivity(id: "main", pluginID: id, content: NotchContent(title: "Late")))
            }
            await #expect(throws: MacHooError.pluginNotActive(id)) {
                try await stale.dispatch(PluginAction(pluginID: id, actionID: "late"))
            }
        }
        #expect(registry.activity(pluginID: id, id: "main")?.content?.title == "Second")
        await registry.tearDownAll()

    }

    @Test("A disable during replacement activation wins over both promotion and rollback")
    func disableDuringSwap() async throws {

        let registry = MacHooRegistry()
        let id = "com.example.disable"
        let original = SpyPlugin(id: id)
        let replacement = SpyPlugin(id: id)
        try registry.register(original)
        try await registry.enable(pluginID: id)
        replacement.onActivate = { try? await registry.disable(pluginID: id) }
        await #expect(throws: CancellationError.self) {
            try await registry.hotSwap(pluginID: id, with: replacement)
        }
        #expect(registry.state(for: id) == .registered)
        #expect(registry.reloadGeneration == 0)
        #expect(registry.activeActivities.isEmpty)
        #expect(original.activateCount == 1)
        #expect(replacement.deactivateCount == 1)
        await registry.tearDownAll()

    }

    @Test("Removing and re-registering during activation keeps the successor intact")
    func reregisterDuringActivation() async throws {

        let caps = MockHostCapabilities()
        let registry = MacHooRegistry(capabilities: caps)
        let id = "com.example.successor"
        let first = SpyPlugin(id: id)
        let successor = SpyPlugin(id: id, name: "Successor")
        let old = SleepAssertionState(assertionID: "shared", mode: .system, reason: "Original")
        let new = SleepAssertionState(assertionID: "shared", mode: .system, reason: "Successor")
        successor.onActivate = { try? await caps.sleepAssertion.acquireAssertion(new) }
        successor.onDeactivate = { try? await caps.sleepAssertion.releaseAssertion(id: "shared") }
        first.onDeactivate = { [unowned first] in
            try? await first.lastContext?.capabilities.sleepAssertion.releaseAssertion(id: "shared")
        }
        first.onActivate = {
            try? await caps.sleepAssertion.acquireAssertion(old)
            try? await registry.unregister(pluginID: id)
            try? registry.register(successor)
            await #expect(throws: MacHooError.reloadStateInvalid(reason: "Cleanup is pending for \(id).")) {
                try await registry.enable(pluginID: id)
            }
            #expect(successor.activateCount == 0)
        }
        try registry.register(first)
        await #expect(throws: CancellationError.self) {
            try await registry.enable(pluginID: id)
        }
        #expect(caps.sleepAssertion.activeAssertion == nil)
        try await registry.enable(pluginID: id)
        #expect(caps.sleepAssertion.activeAssertion == new)
        #expect(caps.acquiredSleepAssertions == [old, new])
        #expect(registry.isEnabled(pluginID: id))
        #expect(registry.activity(pluginID: id, id: "main")?.content?.title == "Successor")
        #expect(successor.deactivateCount == 0)
        await registry.tearDownAll()
        #expect(caps.sleepAssertion.activeAssertion == nil)

    }

    @Test("A restore callback can ensure its own plugin is enabled without waiting on itself")
    func enableDuringRestore() async throws {

        let registry = MacHooRegistry()
        let id = "com.example.restore"
        let original = SpyPlugin(id: id)
        let next = SpyPlugin(id: id)
        try registry.register(original)
        try await registry.enable(pluginID: id)
        original.reloadValue = Data([2])
        var returned = false
        next.onRestore = {
            do {
                try await registry.enable(pluginID: id)
                returned = true
            } catch {
                Issue.record("Reentrant enable during restore failed")
            }
        }
        try await registry.hotSwap(pluginID: id, with: next)
        #expect(returned)
        #expect(next.activateCount == 1)
        await registry.tearDownAll()

    }

    @Test("Cancelling the owning update restores the working version")
    func cancelledUpdate() async throws {

        let registry = MacHooRegistry()
        let id = "com.example.cancelled"
        let original = SpyPlugin(id: id, name: "Working")
        let next = SpyPlugin(id: id)
        try registry.register(original)
        try await registry.enable(pluginID: id)
        let (started, signal) = AsyncStream.makeStream(of: Bool.self)
        let (resumed, completion) = AsyncStream.makeStream(of: Bool.self)
        next.onActivate = {
            signal.finish()
            for await _ in resumed {}
        }
        let swap = Task { @MainActor in try await registry.hotSwap(pluginID: id, with: next) }
        for await _ in started {}
        swap.cancel()
        completion.finish()
        await #expect(throws: CancellationError.self) { try await swap.value }
        #expect(next.deactivateCount == 1)
        #expect(registry.reloadGeneration == 0)
        #expect(registry.activity(pluginID: id, id: "main")?.content?.title == "Working")
        await registry.tearDownAll()

    }

    @Test("A retiring activation can still release resources but cannot recycle its own instance")
    func cleanupDuringUnregister() async throws {

        let caps = MockHostCapabilities()
        let registry = MacHooRegistry(capabilities: caps)
        let id = "com.example.cleanup"
        let plugin = SpyPlugin(id: id)
        let assertion = SleepAssertionState(assertionID: "owned", mode: .system, reason: "Test")
        plugin.onActivate = { [unowned plugin] in
            try? await plugin.lastContext?.capabilities.sleepAssertion.acquireAssertion(assertion)
            try? await registry.unregister(pluginID: id)
            plugin.onActivate = nil
            #expect(throws: MacHooError.duplicatePluginID(id)) { try registry.register(plugin) }
        }
        plugin.onDeactivate = { [unowned plugin] in
            try? await plugin.lastContext?.capabilities.sleepAssertion.releaseAssertion(id: "owned")
        }
        try registry.register(plugin)
        await #expect(throws: CancellationError.self) { try await registry.enable(pluginID: id) }
        #expect(caps.acquiredSleepAssertions == [assertion])
        #expect(caps.releasedSleepAssertionIDs == ["owned"])
        #expect(registry.pluginInfos.isEmpty)
        try registry.register(plugin)
        await registry.tearDownAll()

    }

    @Test("Failure of the recovery activation is visible and leaves a retryable original")
    func failedRecoveryIsRetryable() async throws {

        let registry = MacHooRegistry()
        let id = "com.example.retry"
        let current = SpyPlugin(id: id, name: "Original")
        let replacement = SpyPlugin(id: id)
        try registry.register(current)
        try await registry.enable(pluginID: id)
        current.shouldFailActivation = true
        replacement.shouldFailActivation = true
        do {
            try await registry.hotSwap(pluginID: id, with: replacement)
            Issue.record("An update with two failed activations succeeded")
        } catch MacHooError.reloadStateInvalid(let reason) {
            #expect(reason.contains("Recovery also failed"))
        }
        #expect(registry.manifest(for: id)?.name == "Original")
        #expect(registry.state(for: id) == .failed)
        #expect(registry.reloadGeneration == 0)
        #expect(registry.activeActivities.isEmpty)
        let retry = SpyPlugin(id: id)
        let recovered = try await registry.installOrSwap(pluginID: id, with: retry)
        #expect(recovered.activeActivityCount == 1)
        #expect(recovered.generation == 1)
        #expect(retry.activateCount == 1)
        #expect(registry.isEnabled(pluginID: id))
        await registry.tearDownAll()

    }

    @Test("Action routing requires an active plugin and relays outbound actions to the host")
    func actionRoutingAndOutboundDispatch() async throws {

        let harness = PluginTestHarness()
        let plugin  = SpyPlugin(id: "com.example.actions")
        try harness.registry.register(plugin)

        await #expect(throws: MacHooError.pluginNotActive("com.example.actions")) {
            try await harness.send(actionID: "relay", to: "com.example.actions")
        }

        await #expect(throws: MacHooError.pluginNotFound("com.example.missing")) {
            try await harness.send(actionID: "relay", to: "com.example.missing")
        }

        try await harness.registry.enable(pluginID: plugin.manifest.id)
        try await harness.send(actionID: "relay", to: plugin.manifest.id, parameters: ["mode": "fast"])

        #expect(plugin.receivedActions.count == 1)
        #expect(
            harness.receivedOutboundActions == [
                PluginAction(pluginID: plugin.manifest.id, actionID: "relayed", parameters: ["mode": "fast"])
            ]
        )

    }

    @Test("tearDownAll deactivates active plugins in reverse registration order")
    func tearDownOrderAndCategoryQuery() async throws {

        let registry = MacHooRegistry()
        let alpha    = SpyPlugin(id: "com.example.alpha", category: .developer)
        let beta     = SpyPlugin(id: "com.example.beta", category: .media)
        let gamma    = SpyPlugin(id: "com.example.gamma", category: .developer)

        var deactivationOrder: [String] = []
        alpha.onDeactivate = { deactivationOrder.append("alpha") }
        beta.onDeactivate  = { deactivationOrder.append("beta") }
        gamma.onDeactivate = { deactivationOrder.append("gamma") }

        try registry.register(alpha)
        try registry.register(beta)
        try registry.register(gamma)

        // `gamma` stays registered-only; `tearDownAll()` must reverse-deactivate active plugins
        // (`beta` before `alpha`) without calling `deactivate()` on one that never activated.
        try await registry.enable(pluginID: alpha.manifest.id)
        try await registry.enable(pluginID: beta.manifest.id)

        #expect(registry.plugins(in: .developer).map(\.id) == ["com.example.alpha", "com.example.gamma"])

        await registry.tearDownAll()
        #expect(deactivationOrder == ["beta", "alpha"])
        #expect(registry.pluginInfos.isEmpty)
        #expect(registry.activeActivities.isEmpty)

    }

    @Test("Concurrent enable calls coalesce into a single activate invocation")
    func concurrentEnableCoalesces() async throws {

        /// Yields during `activate(in:)` to exercise concurrent `enable(pluginID:)` coalescing.
        @MainActor
        final class SlowPlugin: MacHooPlugin {

            let manifest = PluginManifest(
                id: "com.example.slow",
                name: "Slow",
                version: "1.0.0",
                summary: "Delays activation briefly."
            )

            var activateCount = 0

            func activate(in context: any MacHooHostContext) async throws {

                activateCount += 1
                // HACK: Force a `@MainActor` suspension point so the second `enable(pluginID:)`
                // actually lands while `activationTask` is in flight instead of hitting `.active`.
                await Task.yield()
                try context.publish(
                    NotchActivity(
                        id: "ready",
                        pluginID: manifest.id,
                        content: NotchContent(title: "Ready")
                    )
                )

            }

        }

        let registry = MacHooRegistry()
        let plugin   = SlowPlugin()
        try registry.register(plugin)

        async let first: Void  = registry.enable(pluginID: plugin.manifest.id)
        async let second: Void = registry.enable(pluginID: plugin.manifest.id)
        try await first
        try await second

        #expect(plugin.activateCount == 1)
        #expect(registry.isEnabled(pluginID: plugin.manifest.id))
        #expect(registry.activities(for: plugin.manifest.id).count == 1)

    }

}
