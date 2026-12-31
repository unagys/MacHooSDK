import Foundation
import MacHooSDK

/// Demonstrates a minimal `MacHooPlugin` with live hot-reload state preservation.
@MainActor
public final class HelloActivityPlugin: MacHooPlugin {

    // MARK: - Properties

    /// Static metadata identifying this reference example plugin.
    public let manifest = PluginManifest(
        id: "dev.machoo.example.hello",
        name: "Hello Activity",
        version: "1.0.0",
        summary: "Minimal open-source reference plugin for MacHooSDK.",
        category: .utilities,
        symbolName: "hand.wave"
    )

    /// Tracks the total number of times the `"wave"` action has been triggered.
    public private(set) var tapCount = 0

    // MARK: - Lifecycle

    /// Creates a new `HelloActivityPlugin` instance with `tapCount` initialized to `0`.
    public init() {}

    // MARK: - MacHooPlugin Conformance

    /// Publishes the initial greeting activity when the host enables the plugin.
    ///
    /// - Parameters:
    ///   - context: Host context scoped to `manifest.id`.
    ///
    /// - Throws: Any validation or transport error thrown by `MacHooHostContext.publish(_:)`.
    public func activate(in context: any MacHooHostContext) async throws {

        try publish(in: context)

    }

    /// Increments `tapCount` and refreshes the greeting activity when receiving the `"wave"` action.
    ///
    /// - Parameters:
    ///   - action: Action routed from the notch button, command palette, or IPC client.
    ///   - context: Host context used to republish the updated activity.
    ///
    /// - Throws: Any validation or transport error thrown by `MacHooHostContext.publish(_:)`.
    public func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        if action.actionID == "wave" {

            tapCount += 1
            try publish(in: context)

        }

    }

    // MARK: - Hot Reload

    /// Serializes `tapCount` as JSON bytes before an impending live hot-reload swap.
    ///
    /// - Returns: Encoded JSON data containing `tapCount`, or `nil` if encoding fails.
    public func captureReloadState() -> Data? {

        try? JSONEncoder().encode(["tapCount": tapCount])

    }

    /// Restores `tapCount` from a previously captured reload payload and republishes the activity.
    ///
    /// - Parameters:
    ///   - data: JSON bytes produced by `captureReloadState()` on the preceding plugin instance.
    ///   - context: Active host context used to push the restored state immediately.
    public func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        // Swallowing decode errors keeps schema tweaks during rapid hot-reload iteration from
        // breaking startup; we fall back cleanly to `tapCount == 0`.
        if let decoded = try? JSONDecoder().decode([String: Int].self, from: data),
           let restored = decoded["tapCount"]
        {

            tapCount = restored
            // `MacHooOutOfProcessRunner.start()` calls `activate(in:)` *before* `restoreReloadState`,
            // so republishing here overwrites the initial `"Ready"` activity with the restored count.
            try? publish(in: context)

        }

    }

    // MARK: - Private Helpers

    private func publish(in context: any MacHooHostContext) throws {

        try context.publish(
            NotchActivity(
                id: "greeting",
                pluginID: manifest.id,
                cameraCutoutLayout: .flankCamera,
                content: NotchContent(
                    title: "Hello, Mac!",
                    subtitle: tapCount == 0 ? "Ready" : "Waved \(tapCount)×",
                    symbolName: "hand.wave",
                    badgeText: tapCount == 0 ? "Hi" : "\(tapCount)",
                    actions: [NotchContentAction(id: "wave", title: "Wave", role: .primary)]
                )
            )
        )

    }

}
