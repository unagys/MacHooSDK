import Foundation
import MacHooSDK

/// Minimal public reference plugin demonstrating live hot-reload state preservation in under 40 lines.
@MainActor
public final class HelloActivityPlugin: MacHooPlugin {

    public let manifest = PluginManifest(
        id: "dev.machoo.example.hello",
        name: "Hello Activity",
        version: "1.0.0",
        summary: "Minimal open-source reference plugin for MacHooSDK.",
        category: .utilities,
        symbolName: "hand.wave"
    )

    public private(set) var tapCount = 0

    public init() {}

    public func activate(in context: any MacHooHostContext) async throws {

        try publish(in: context)

    }

    public func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        if action.actionID == "wave" {

            tapCount += 1
            try publish(in: context)

        }

    }

    public func captureReloadState() -> Data? {

        try? JSONEncoder().encode(["tapCount": tapCount])

    }

    public func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        if let decoded = try? JSONDecoder().decode([String: Int].self, from: data),
           let restored = decoded["tapCount"]
        {

            tapCount = restored
            try? publish(in: context)

        }

    }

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
