import Foundation
import SwiftUI
import MacHooSDK
import MacHooSDKTesting
import Testing

@Suite("Capabilities, Hot-Swap & Live Unix Socket IPC")
struct CapabilitiesAndHotReloadTests {

    @Test("MacHooSignal delivers in order, supports one-shot, and disconnects automatically")
    @MainActor
    func signalDeliveryAndCleanup() {

        let signal = MacHooSignal<Int>()
        var log: [String] = []

        let persistent = signal.connect { value in
            log.append("p:\(value)")
        }
        let oneShot = signal.connectOnce { value in
            log.append("once:\(value)")
        }
        _ = oneShot

        // Unretained temporary subscription disconnects immediately on deinit.
        do {

            let ephemeral = signal.connect { value in
                log.append("tmp:\(value)")
            }
            _ = ephemeral

        }

        // Persistent + oneShot remain connected.
        #expect(signal.listenerCount == 2)

        signal.emit(1)
        signal.emit(2)

        #expect(log == ["p:1", "once:1", "p:2"])
        #expect(signal.listenerCount == 1)

        persistent.disconnect()
        persistent.disconnect()
        signal.emit(3)

        #expect(log == ["p:1", "once:1", "p:2"])
        #expect(signal.listenerCount == 0)

    }

    @Test("MacHooRegistry.hotSwap replaces plugin live while preserving reload state and storage")
    @MainActor
    func registryHotSwapPreservesState() async throws {

        let harness = PluginTestHarness()
        let v1      = StatefulDemoPlugin(versionTag: "v1")

        try await harness.load(v1)
        try await harness.send(actionID: "increment", to: v1.manifest.id)
        try await harness.send(actionID: "increment", to: v1.manifest.id)

        #expect(harness.registry.activity(pluginID: v1.manifest.id, id: "counter")?.content?.subtitle == "v1 · count=2")

        let v2     = StatefulDemoPlugin(versionTag: "v2")
        let result = try await harness.hotSwap(pluginID: v1.manifest.id, with: v2)

        #expect(result.restoredState == true)
        #expect(result.generation == 1)
        #expect(v1.deactivatedCount == 1)
        #expect(harness.registry.activity(pluginID: v2.manifest.id, id: "counter")?.content?.subtitle == "v2 · count=2")

        await harness.tearDown()

    }

    @Test("Out-of-process Unix socket IPC bridges events, actions, capabilities, and flicker-free hot-reload")
    @MainActor
    func unixSocketLiveHotSwapRoundTrip() async throws {

        let shortID   = String(UUID().uuidString.prefix(8))
        let socketDir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appending(path: "mh-\(shortID)", directoryHint: .isDirectory)
        let socketURL = socketDir.appending(path: "h.sock")
        let stateURL  = socketDir.appending(path: "state.json")

        defer {

            try? FileManager.default.removeItem(at: socketDir)

        }

        let server = MacHooIPCServer(socketURL: socketURL)
        var receivedCapabilities: [CapabilityRequestPayload] = []
        server.onCapabilityRequest = { request in
            receivedCapabilities.append(request)
        }

        try server.start()
        defer { server.stop() }

        // Generation 1 connects over real Unix domain socket.
        let pluginV1 = StatefulDemoPlugin(versionTag: "ipc-v1")
        let runnerV1 = MacHooOutOfProcessRunner(
            plugin: pluginV1,
            socketURL: socketURL,
            reloadStateURL: stateURL,
            generation: 1,
            storage: InMemoryPluginStorage(pluginID: pluginV1.manifest.id)
        )
        try await runnerV1.start()

        try await waitUntil { server.activeActivities.first?.content?.subtitle == "ipc-v1 · count=0" }

        // Host pushes an action over IPC to the out-of-process plugin.
        let sent = server.sendAction(
            PluginAction(pluginID: pluginV1.manifest.id, actionID: "increment", activityID: "counter")
        )
        #expect(sent == true)

        try await waitUntil { server.activeActivities.first?.content?.subtitle == "ipc-v1 · count=1" }

        // Host broadcasts a CapsLock capability event over IPC.
        let capsEvent = try HostEventPayload.encode(
            kind: .capsLockChanged,
            value: CapsLockEvent(isEnabled: true)
        )
        server.broadcastEvent(capsEvent)

        try await waitUntil { pluginV1.lastCapsLock == true }
        try await waitUntil { receivedCapabilities.contains { $0.capabilityAction == "haptic.play" } }

        // Prepare hot-reload: runnerV1 saves state + asks host to hold surface during swap.
        await runnerV1.stop(preparingForReload: true)

        // Activity stays alive during grace window (zero flicker while process swaps!).
        #expect(server.activeActivities.count == 1)

        // Generation 2 starts and restores state seamlessly without restarting server!
        let pluginV2 = StatefulDemoPlugin(versionTag: "ipc-v2")
        let runnerV2 = MacHooOutOfProcessRunner(
            plugin: pluginV2,
            socketURL: socketURL,
            reloadStateURL: stateURL,
            generation: 2,
            storage: InMemoryPluginStorage(pluginID: pluginV2.manifest.id)
        )
        try await runnerV2.start()

        try await waitUntil { server.activeActivities.first?.content?.subtitle == "ipc-v2 · count=1" }

        await runnerV2.stop(preparingForReload: false)
        try await waitUntil { server.activeActivities.isEmpty }

    }

    @Test("Snapshot renderer verifies camera keepout clearance on Dynamic Island surfaces")
    @MainActor
    func snapshotRendererChecksCameraCutout() throws {

        let islandEnv = HostEnvironmentInfo(
            surfaceKind: .dynamicIsland,
            cameraCutout: .standardPill
        )

        // Flanking layout leaves top-center camera zone completely black.
        let cleanView = HStack {
            Image(systemName: "capslock.fill").foregroundStyle(.white)
            Spacer()
            Text("ON").foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .frame(width: 240, height: 38)

        let cleanArtifact = try MacHooSnapshotRenderer.render(
            cleanView,
            size: CGSize(width: 240, height: 38),
            environment: islandEnv
        )
        #expect(!cleanArtifact.pngData.isEmpty)
        #expect(
            MacHooSnapshotRenderer.isCameraKeepoutClear(
                in: cleanArtifact,
                surfaceWidth: 240,
                cutout: .standardPill
            ) == true
        )

        // Centered white bar intentionally collides with the camera pill.
        let collidingView = Color.white.frame(width: 240, height: 38)
        let badArtifact   = try MacHooSnapshotRenderer.render(
            collidingView,
            size: CGSize(width: 240, height: 38),
            environment: islandEnv
        )
        #expect(
            MacHooSnapshotRenderer.isCameraKeepoutClear(
                in: badArtifact,
                surfaceWidth: 240,
                cutout: .standardPill
            ) == false
        )

    }

    @Test("SystemControlCapability bridges continuous levels, discrete steps, and host level updates over IPC")
    @MainActor
    func systemControlsCapabilityBridgesOverIPC() async throws {

        let shortID   = String(UUID().uuidString.prefix(8))
        let socketDir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appending(path: "mh-sc-\(shortID)", directoryHint: .isDirectory)
        let socketURL = socketDir.appending(path: "h.sock")
        defer { try? FileManager.default.removeItem(at: socketDir) }

        let server = MacHooIPCServer(socketURL: socketURL)
        var received: [CapabilityRequestPayload] = []
        server.onCapabilityRequest = { received.append($0) }
        try server.start()
        defer { server.stop() }

        let plugin = SystemControlProbePlugin()
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer {
            Task { @MainActor in await runner.stop(preparingForReload: false) }
        }

        try await runner.capabilities.systemControls.setLevel(.volume, value: 0.72)
        try await runner.capabilities.systemControls.step(.brightness, delta: 2)
        try await runner.capabilities.systemControls.toggleMute()
        try await runner.capabilities.systemControls.triggerCapture(.area)

        try await waitUntil {
            received.contains { $0.capabilityAction == "system_control.set_level" && $0.arguments["kind"] == "volume" }
            && received.contains { $0.capabilityAction == "system_control.step" && $0.arguments["kind"] == "brightness" }
            && received.contains { $0.capabilityAction == "system_control.toggle_mute" }
            && received.contains { $0.capabilityAction == "system_control.capture" && $0.arguments["mode"] == "area" }
        }

        let setReq  = try #require(received.first { $0.capabilityAction == "system_control.set_level" })
        let stepReq = try #require(received.first { $0.capabilityAction == "system_control.step" })
        #expect(setReq.arguments["value"] == "0.7200")
        #expect(stepReq.arguments["delta"] == "2")

        let event = try HostEventPayload.encode(
            kind: .systemControlLevels,
            value: SystemControlLevels(volume: 0.72, brightness: 0.64, keyboardBrightness: 0.50)
        )
        server.broadcastEvent(event)

        try await waitUntil { plugin.latestLevels?.volume == 0.72 }
        #expect(plugin.latestLevels?.brightness == 0.64)
        #expect(plugin.latestLevels?.keyboardBrightness == 0.50)

        // Verify MockHostCapabilities records continuous/stepped/mute/capture system controls as well.
        let mock = MockHostCapabilities()
        try await mock.systemControls.setLevel(.keyboardBrightness, value: 1.4)
        try await mock.systemControls.step(.volume, delta: -1)
        try await mock.systemControls.toggleMute()
        try await mock.systemControls.triggerCapture(.text)
        mock.simulateSystemControlLevels(SystemControlLevels(volume: 0.4, brightness: 0.5, keyboardBrightness: 1.0))

        #expect(mock.setSystemControlLevels.count == 1)
        #expect(mock.setSystemControlLevels.first?.kind == .keyboardBrightness)
        #expect(mock.setSystemControlLevels.first?.value == 1.0)
        #expect(mock.steppedSystemControls.count == 1)
        #expect(mock.steppedSystemControls.first?.kind == .volume)
        #expect(mock.steppedSystemControls.first?.delta == -1)
        #expect(mock.toggleMuteCount == 1)
        #expect(mock.triggeredCaptures == [.text])
        #expect(mock.systemControls.currentLevels.volume == 0.4)

    }

    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(3),
        condition: @MainActor () -> Bool
    ) async throws {

        let clock    = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {

            if clock.now >= deadline {

                Issue.record("Timed out waiting for async IPC condition.")
                return

            }
            try await Task.sleep(for: .milliseconds(15))

        }

    }

}

@MainActor
private final class StatefulDemoPlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "dev.machoo.test.stateful",
        name: "Stateful Demo",
        version: "1.0.0",
        summary: "Tests live hot-reload state handoff.",
        category: .utilities,
        symbolName: "bolt",
        requiredPermissions: [.ipc, .systemEvents]
    )

    let versionTag: String
    var count            = 0
    var deactivatedCount = 0
    var lastCapsLock: Bool?
    private var subscription: MacHooSubscription?

    init(versionTag: String) {

        self.versionTag = versionTag

    }

    func activate(in context: any MacHooHostContext) async throws {

        subscription = context.capabilities.system.onCapsLockChanged.connect { [weak self, weak context] event in
            self?.lastCapsLock = event.isEnabled
            context?.capabilities.haptics.play(.subtle)
        }
        try publish(in: context)

    }

    func deactivate() async {

        subscription?.disconnect()
        subscription = nil
        deactivatedCount += 1

    }

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        if action.actionID == "increment" {

            count += 1
            try publish(in: context)

        }

    }

    func captureReloadState() -> Data? {

        try? JSONEncoder().encode(["count": count])

    }

    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        if let decoded = try? JSONDecoder().decode([String: Int].self, from: data),
           let restored = decoded["count"]
        {

            count = restored
            try? publish(in: context)

        }

    }

    private func publish(in context: any MacHooHostContext) throws {

        try context.publish(
            NotchActivity(
                id: "counter",
                pluginID: manifest.id,
                cameraCutoutLayout: .flankCamera,
                content: NotchContent(
                    title: "Stateful Demo",
                    subtitle: "\(versionTag) · count=\(count)",
                    symbolName: "bolt"
                )
            )
        )

    }

}

@MainActor
private final class SystemControlProbePlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "dev.machoo.test.system-controls",
        name: "System Controls Probe",
        version: "1.0.0",
        summary: "Verifies SystemControlCapability IPC bridging.",
        category: .utilities,
        symbolName: "slider.horizontal.3",
        requiredPermissions: [.ipc, .systemControls]
    )

    var latestLevels: SystemControlLevels?
    private var subscription: MacHooSubscription?

    func activate(in context: any MacHooHostContext) async throws {

        subscription = context.capabilities.systemControls.onLevelsChanged.connect { [weak self] levels in
            self?.latestLevels = levels
        }

    }

    func deactivate() async {

        subscription?.disconnect()
        subscription = nil

    }

}
