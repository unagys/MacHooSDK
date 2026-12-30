import Foundation
import MacHooSDK

/// Test harness pairing `MacHooRegistry` with a shared `InMemoryStorageVault` and outbound action recording.
@MainActor
public final class PluginTestHarness {

    /// Underlying registry under test.
    public let registry: MacHooRegistry

    /// Shared in-memory vault partitioned by plugin identifier.
    public let storageVault: InMemoryStorageVault

    /// Controllable host capabilities injected into every loaded plugin.
    public let capabilities: MockHostCapabilities

    /// Chronological list of outbound actions dispatched by plugins to the host.
    public var receivedOutboundActions: [PluginAction] {

        actionBox.actions

    }

    private let actionBox: ActionBox

    /// Creates a plugin test harness.
    public init(
        environment: HostEnvironmentInfo = .default,
        capabilities: MockHostCapabilities = MockHostCapabilities()
    ) {

        let vault = InMemoryStorageVault()
        let box   = ActionBox()

        self.storageVault = vault
        self.capabilities = capabilities
        self.actionBox    = box
        self.registry     = MacHooRegistry(
            environment: environment,
            capabilities: capabilities,
            storageFactory: { vault.storage(for: $0) },
            onOutboundAction: { action in
                box.actions.append(action)
            }
        )

    }

    /// Performs a live in-place hot-swap of an already loaded plugin and returns the swap summary.
    @discardableResult
    public func hotSwap(
        pluginID: String,
        with replacement: any MacHooPlugin
    ) async throws -> PluginHotSwapResult {

        try await registry.hotSwap(pluginID: pluginID, with: replacement)

    }

    /// Registers and immediately enables `plugin`, returning its validated manifest.
    @discardableResult
    public func load(_ plugin: any MacHooPlugin) async throws -> PluginManifest {

        try registry.register(plugin)
        try await registry.enable(pluginID: plugin.manifest.id)

        return plugin.manifest

    }

    /// Sends an action directly to an active plugin in the harness.
    public func send(
        actionID: String,
        to pluginID: String,
        activityID: String? = nil,
        parameters: [String: String] = [:]
    ) async throws {

        let action = PluginAction(
            pluginID: pluginID,
            actionID: actionID,
            activityID: activityID,
            parameters: parameters
        )
        try await registry.sendAction(action)

    }

    /// Tears down all loaded plugins and clears recorded outbound actions.
    public func tearDown() async {

        await registry.tearDownAll()
        actionBox.actions.removeAll()

    }

}

@MainActor
private final class ActionBox {

    var actions: [PluginAction] = []

}
