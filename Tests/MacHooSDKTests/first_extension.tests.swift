import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

// MARK: - Walkthrough Example Plugin

// Matches the `BatteryWatchPlugin` sample in `docs/first_extension.md` verbatim.
@MainActor
public final class BatteryWatchPlugin: MacHooPlugin {

    public let manifest = PluginManifest(
        id: "dev.machoo.ext.battery-watch",
        name: "Battery Watch",
        version: "0.1.0",
        summary: "Shows live battery charge in an expanded panel.",
        requiredPermissions: [.ipc, .systemEvents, .expandedPanel]
    )

    private var services: MacHooServices?
    private var surfaceTask: Task<Void, Never>?

    public init() {}

    public func activate(in context: any MacHooHostContext) async throws {

        if services != nil { await deactivate() }
        let services = MacHooServices(context: context, permissions: manifest.requiredPermissions)
        self.services = services

        var batterySub: MacHooSubscription?
        let refresh: @MainActor () -> Void = { [weak self, weak services] in

            guard let self, let services else { return }
            let allowed = (try? services.require(.systemEvents)) != nil
                && (try? services.require(.expandedPanel)) != nil
            if allowed, batterySub != nil { return }
            batterySub?.disconnect()
            batterySub = nil
            guard allowed else {

                self.updateSurface {

                    try? await services.surfaces.dismissSurface(id: "battery", kind: .expandedPanel)

                }
                return

            }
            batterySub = services.power.battery.observe { [weak self, weak services] sample in

                guard let self, let services, let sample else { return }
                let card = MacHooGlassCard {

                    MacHooText("\(sample.percentage)%", style: .headline)
                    MacHooProgress(
                        Double(sample.percentage) / 100,
                        label: sample.isCharging ? "Charging" : "On Battery"
                    )

                }
                self.updateSurface {

                    try? await services.show(.expandedPanel, id: "battery", title: "Battery", node: card)

                }

            }

        }
        services.permission(.expandedPanel).changes.connect { _ in refresh() }
        services.permission(.systemEvents).observe { _ in refresh() }

    }

    public func deactivate() async {

        surfaceTask?.cancel()
        surfaceTask = nil
        let active = services
        services = nil
        active?.lifetime.disconnect()
        try? await active?.surfaces.dismissSurface(id: "battery", kind: .expandedPanel)

    }

    private func updateSurface(_ work: @escaping @MainActor () async -> Void) {

        surfaceTask?.cancel()
        surfaceTask = Task { @MainActor in

            guard !Task.isCancelled else { return }
            await work()

        }

    }

}

// MARK: - Regression Suite

/// Verifies the `docs/first_extension.md` walkthrough example strictly through public SDK and testing APIs.
@Suite("First Extension Walkthrough")
@MainActor
struct FirstExtensionTests {

    // MARK: - Tests

    @Test("Enforces systemEvents grant, updates declarative UI on battery events, handles revocation, and cleans up on teardown")
    func grantEventUpdateRevocationAndTeardown() async throws {

        let harness = PluginTestHarness()
        let plugin  = BatteryWatchPlugin()

        // 1. Start with `.systemEvents` denied: no battery listener or surface should appear.
        harness.capabilities.simulatePermissions([.ipc, .expandedPanel])
        try await harness.load(plugin)

        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 0)
        harness.capabilities.simulateBattery(.init(percentage: 42, isCharging: false))
        await settleMainActor()
        #expect(harness.capabilities.publishedSurfaces.isEmpty)

        // 2. Grant `.systemEvents`: listener attaches and battery event publishes a validated declarative panel.
        harness.capabilities.simulatePermissions([.ipc, .systemEvents, .expandedPanel])
        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 1)

        harness.capabilities.simulateBattery(.init(percentage: 64, isCharging: true))
        try await waitUntil { harness.capabilities.publishedSurfaces.count == 1 }

        let initialSurface = try #require(
            harness.capabilities.publishedSurfaces.first { $0.surfaceID == "battery" && $0.kind == .expandedPanel }
        )
        try initialSurface.validate()
        #expect(initialSurface.pluginID == plugin.manifest.id)
        #expect(initialSurface.title == "Battery")
        #expect(initialSurface.cameraCutoutLayout == .belowCamera)
        #expect(initialSurface.node == expectedCard(percentage: 64, isCharging: true))

        // 3. Subsequent typed battery event updates the existing declarative surface in place.
        harness.capabilities.simulateBattery(.init(percentage: 22, isCharging: false))
        try await waitUntil {
            harness.capabilities.publishedSurfaces.first?.node == self.expectedCard(percentage: 22, isCharging: false)
        }
        #expect(harness.capabilities.publishedSurfaces.count == 1)

        // 4. Revoke `.systemEvents`: listener detaches, stale surface is dismissed, and further events are ignored.
        harness.capabilities.simulatePermissions([.ipc, .expandedPanel])
        try await waitUntil { harness.capabilities.publishedSurfaces.isEmpty }
        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 0)

        harness.capabilities.simulateBattery(.init(percentage: 15, isCharging: false))
        await settleMainActor()
        #expect(harness.capabilities.publishedSurfaces.isEmpty)

        // 5. Re-grant `.systemEvents`: resubscribes cleanly and publishes fresh updates.
        harness.capabilities.simulatePermissions([.ipc, .systemEvents, .expandedPanel])
        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 1)
        harness.capabilities.simulateBattery(.init(percentage: 85, isCharging: true))
        try await waitUntil {
            harness.capabilities.publishedSurfaces.first?.node == self.expectedCard(percentage: 85, isCharging: true)
        }

        // 6. Teardown removes surfaces, detaches all listeners, and ignores post-teardown events.
        await harness.tearDown()
        #expect(harness.registry.pluginInfos.isEmpty)
        #expect(harness.capabilities.publishedSurfaces.isEmpty)
        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 0)
        #expect(harness.capabilities.permissionReport?.changes.listenerCount == 0)

        harness.capabilities.simulateBattery(.init(percentage: 10, isCharging: false))
        harness.capabilities.simulatePermissions([.ipc, .systemEvents, .expandedPanel])
        await settleMainActor()
        #expect(harness.capabilities.publishedSurfaces.isEmpty)
        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 0)

    }

    @Test("Supports unknown older-host permissions without duplicating listeners and enforces expandedPanel grant")
    func unknownPermissionsAndSurfaceGrantEnforcement() async throws {

        let plugin  = BatteryWatchPlugin()
        let context = MockHostContext(pluginID: plugin.manifest.id)
        let mock    = context.mockCapabilities

        // Older hosts do not emit `permissionsChanged`, leaving status `.unknown` while cached readings still render.
        mock.simulateBattery(.init(percentage: 78, isCharging: false))
        try await plugin.activate(in: context)
        try await waitUntil {
            mock.publishedSurfaces.first?.node == self.expectedCard(percentage: 78, isCharging: false)
        }
        #expect(mock.system.onBatteryChanged.listenerCount == 1)

        // A first explicit permission report must not stack a duplicate listener.
        mock.simulatePermissions([.ipc, .systemEvents, .expandedPanel])
        #expect(mock.system.onBatteryChanged.listenerCount == 1)

        // Revoke only the destination. The example must dismiss its own panel without help from the test.
        mock.simulatePermissions([.ipc, .systemEvents])
        try await waitUntil { mock.publishedSurfaces.isEmpty }
        #expect(mock.system.onBatteryChanged.listenerCount == 0)
        mock.simulateBattery(.init(percentage: 50, isCharging: true))
        await settleMainActor()
        #expect(mock.publishedSurfaces.isEmpty)
        mock.simulatePermissions([.ipc, .systemEvents, .expandedPanel])
        try await waitUntil {

            mock.publishedSurfaces.first?.node == self.expectedCard(percentage: 50, isCharging: true)

        }
        #expect(mock.system.onBatteryChanged.listenerCount == 1)

        // Deactivation releases every subscription and leaves post-teardown emissions inert.
        await plugin.deactivate()
        #expect(mock.publishedSurfaces.isEmpty)
        #expect(mock.system.onBatteryChanged.listenerCount == 0)
        #expect(mock.permissionReport?.changes.listenerCount == 0)

        mock.simulatePermissions([.ipc, .systemEvents, .expandedPanel])
        mock.simulateBattery(.init(percentage: 91, isCharging: true))
        await settleMainActor()
        #expect(mock.publishedSurfaces.isEmpty)

    }

    // MARK: - Private Helpers

    private func expectedCard(percentage: Int, isCharging: Bool) -> MacHooViewNode {

        MacHooGlassCard {
            MacHooText("\(percentage)%", style: .headline)
            MacHooProgress(
                Double(percentage) / 100,
                label: isCharging ? "Charging" : "On Battery"
            )
        }

    }

    private func settleMainActor() async {

        for _ in 0..<5 {

            await Task.yield()

        }

    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @MainActor () -> Bool
    ) async throws {

        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {

            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))

        }
        Issue.record("Timed out waiting for expected BatteryWatchPlugin state.")

    }

}
