import Foundation
import MacHooSDK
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
    var onDeactivate: (() -> Void)?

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
        onDeactivate?()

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
