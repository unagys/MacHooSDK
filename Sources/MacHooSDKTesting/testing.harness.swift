import Foundation
import MacHooSDK

/// Coordinates `MacHooRegistry`, an isolated `InMemoryStorageVault`, and outbound action recording for plugin tests.
///
/// Use this harness to exercise full plugin registration, activation, action routing, and
/// in-place hot-swap flows without launching a host application.
@MainActor
public final class PluginTestHarness {

    // MARK: - Properties

    /// Underlying `MacHooRegistry` instance driven by the harness.
    public let registry: MacHooRegistry

    /// Shared in-memory storage vault partitioned by plugin identifier across hot-swaps.
    public let storageVault: InMemoryStorageVault

    /// Controllable `MockHostCapabilities` double injected into every loaded plugin.
    public let capabilities: MockHostCapabilities

    /// Returns the chronological log of outbound `PluginAction` values dispatched to the host.
    public var receivedOutboundActions: [PluginAction] {

        actionBox.actions

    }

    private let actionBox: ActionBox

    // MARK: - Lifecycle

    /// Creates a plugin test harness with isolated in-memory storage and mock host capabilities.
    ///
    /// - Parameters:
    ///   - environment: Simulated host display, cutout, and accessibility metadata.
    ///   - capabilities: Controllable host capabilities double injected into loaded plugins.
    public init(
        environment: HostEnvironmentInfo = .default,
        capabilities: MockHostCapabilities = MockHostCapabilities()
    ) {

        let vault = InMemoryStorageVault()
        // HACK: Capture a tiny reference box instead of `self` in `onOutboundAction` because Swift's
        // two-phase initialization forbids capturing `self` while constructing `registry` — and
        // keeping `box` blind to `self` avoids a retain cycle without an ugly IUO `registry!`.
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

    // MARK: - Plugin Operations

    /// Performs a live in-place hot-swap of an already loaded plugin and returns the swap summary.
    ///
    /// - Parameters:
    ///   - pluginID: Identifier of the currently loaded plugin to replace.
    ///   - replacement: New plugin instance that receives any captured reload state.
    ///
    /// - Returns: A `PluginHotSwapResult` summarizing state transfer and activation outcome.
    ///
    /// - Throws: Any validation, lookup, or activation error thrown by `MacHooRegistry.hotSwap(pluginID:with:)`.
    @discardableResult
    public func hotSwap(
        pluginID: String,
        with replacement: any MacHooPlugin
    ) async throws -> PluginHotSwapResult {

        try await registry.hotSwap(pluginID: pluginID, with: replacement)

    }

    /// Registers and immediately enables a plugin, returning its validated manifest.
    ///
    /// - Parameters:
    ///   - plugin: Plugin instance to register and activate inside `registry`.
    ///
    /// - Returns: The validated `PluginManifest` declared by `plugin`.
    ///
    /// - Throws: Any manifest validation, duplicate-registration, or activation error.
    @discardableResult
    public func load(_ plugin: any MacHooPlugin) async throws -> PluginManifest {

        try registry.register(plugin)
        try await registry.enable(pluginID: plugin.manifest.id)

        return plugin.manifest

    }

    /// Sends a `PluginAction` directly to an active plugin in the harness.
    ///
    /// - Parameters:
    ///   - actionID: Plugin-scoped command or action identifier to invoke.
    ///   - pluginID: Target plugin identifier registered in `registry`.
    ///   - activityID: Optional activity identifier associated with the interaction, or `nil`.
    ///   - parameters: Optional string key-value payload forwarded with the action.
    ///
    /// - Throws: Any routing or execution error thrown by the target plugin.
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

    /// Deactivates all loaded plugins and clears all recorded outbound actions.
    public func tearDown() async {

        await registry.tearDownAll()
        actionBox.actions.removeAll()

    }

}

// MARK: - Support Types

@MainActor
private final class ActionBox {

    var actions: [PluginAction] = []

}
