import Foundation
import SwiftUI
import MacHooSDK
import MacHooSDKTesting
import Testing

/// Verifies `MacHooSignal` cleanup, hot-swap state transfer, live Unix socket IPC, and camera keepout snapshots.
@Suite("Capabilities, Hot-Swap & Live Unix Socket IPC")
struct CapabilitiesAndHotReloadTests {

    // MARK: - Tests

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

        // `MacHooSubscription` disconnects in `deinit`, so `_ = oneShot` is load-bearing and
        // dropping `ephemeral` at scope exit must evict its listener before `emit` ever fires.
        do {

            let ephemeral = signal.connect { value in
                log.append("tmp:\(value)")
            }
            _ = ephemeral

        }

        #expect(signal.listenerCount == 2)

        signal.emit(1)
        signal.emit(2)

        #expect(log == ["p:1", "once:1", "p:2"])
        #expect(signal.listenerCount == 1)

        // Double-disconnect must stay a boring no-op; callers will inevitably trigger it in both
        // explicit teardown and `deinit`.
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

        // WARNING: Darwin caps `sockaddr_un.sun_path` at 104 bytes (NUL included).
        // `FileManager.default.temporaryDirectory` hides a sprawling `/var/folders/...` prefix
        // that blows straight past the limit, so park under `/tmp` with a truncated UUID.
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

        let sent = server.sendAction(
            PluginAction(pluginID: pluginV1.manifest.id, actionID: "increment", activityID: "counter")
        )
        #expect(sent == true)

        try await waitUntil { server.activeActivities.first?.content?.subtitle == "ipc-v1 · count=1" }

        let capsEvent = try HostEventPayload.encode(
            kind: .capsLockChanged,
            value: CapsLockEvent(isEnabled: true)
        )
        server.broadcastEvent(capsEvent)

        try await waitUntil { pluginV1.lastCapsLock == true }
        try await waitUntil { receivedCapabilities.contains { $0.capabilityAction == "haptic.play" } }

        // `preparingForReload: true` flushes `.reloadNotice(.prepare)` before closing the FD,
        // arming the server's grace window so EOF holds the surface instead of flickering it out.
        await runnerV1.stop(preparingForReload: true)

        #expect(server.activeActivities.count == 1)

        // Generation 2 binds to the same live socket, consumes `state.json` off disk, and sends
        // `.reloadNotice(.ready)` to disarm the grace-window reaper before it sweeps the activity.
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

        // Flanking content pushes glyphs to the outer edges so every pixel inside the top-center
        // keepout rect stays pure black (RGB <= 8 in the 2x rasterized buffer).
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

        // Control case: a full-bleed white fill floods the keepout rect and proves the pixel
        // scanner is not vacuously returning `true` on every render.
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

    // MARK: - Private Helpers

    /// Polls a main-actor predicate until it returns `true` or `timeout` elapses.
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
            // HACK: Cooperative 15 ms polling avoids brittle fixed sleeps while letting
            // `DispatchSourceRead` socket callbacks drain on the main actor.
            try await Task.sleep(for: .milliseconds(15))

        }

    }

}

// MARK: - Fixtures

/// Simulates a stateful `MacHooPlugin` that counts actions, tracks Caps Lock events, and transfers reload state.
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
