// Copy into Tests/<Name>Tests/ and run python3 scripts/dev.py test.
// MockHostCapabilities simulates playback. Live access requires a separate host grant.

import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

@MainActor
private final class MediaServiceExamplePlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "dev.example.service-lifecycle",
        name: "ServiceLifecycleExample",
        version: "1.0.0",
        summary: "Opt-in service subscription and correlated action test example.",
        category: .utilities,
        symbolName: "waveform",
        requiredPermissions: []
    )

    private(set) var trackID: String?
    private(set) var title = "Idle"
    private(set) var updateCount = 0
    private(set) var firstTransitionTitle: String?
    private(set) var lastCommandResult: MediaCommandResult?
    private var subscriptions: [MacHooSubscription] = []
    private var commandRevision: UInt64 = 0

    func activate(in context: any MacHooHostContext) async throws {
        updateCount = 0
        firstTransitionTitle = nil
        apply(context.capabilities.media.currentPlayback, countAsUpdate: false)
        subscriptions = [
            context.capabilities.media.onPlaybackChanged.connect { [weak self] snapshot in
                self?.apply(snapshot, countAsUpdate: true)
            },
            context.capabilities.media.onPlaybackChanged.connectOnce { [weak self] snapshot in
                self?.firstTransitionTitle = snapshot?.title ?? "Stopped"
            },
        ]
    }

    func deactivate() async {
        commandRevision &+= 1
        lastCommandResult = nil
        subscriptions.forEach { $0.disconnect() }
        subscriptions.removeAll()
    }

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {
        guard action.actionID == "playPause" else { return }
        let request = MediaCommandRequest(
            requestID: action.parameters["requestID"] ?? UUID().uuidString,
            expectedTrackID: action.parameters["expectedTrackID"] ?? trackID,
            action: .playPause
        )
        // A newer action or a disable can run while the provider is responding.
        commandRevision &+= 1
        let revision = commandRevision
        lastCommandResult = nil
        let result = try await context.capabilities.media.sendCommand(request)
        try Task.checkCancellation()
        guard commandRevision == revision, result.requestID == request.requestID else { return }
        lastCommandResult = result
    }

    private func apply(_ snapshot: MediaPlaybackSnapshot?, countAsUpdate: Bool) {
        trackID = snapshot?.trackID
        title   = snapshot?.title ?? "Idle"
        if countAsUpdate { updateCount += 1 }
    }

}

@Suite("Service Lifecycle Example (Simulated)")
@MainActor
struct ServiceLifecycleExampleTests {

    private func track(_ id: String, _ title: String, playing: Bool = true) -> MediaPlaybackSnapshot {
        MediaPlaybackSnapshot(isPlaying: playing, title: title, artist: "Demo", trackID: id)
    }

    @Test("Read a snapshot, observe once and continuously, then disconnect on disable")
    func subscriptionLifecycleAndDisconnect() async throws {
        let harness = PluginTestHarness()
        let plugin  = MediaServiceExamplePlugin()

        harness.capabilities.simulateMediaPlayback(track("track-1", "Opening"))
        _ = try await harness.load(plugin)

        #expect(plugin.trackID == "track-1")
        #expect(plugin.title == "Opening")
        #expect(plugin.updateCount == 0)
        #expect(plugin.firstTransitionTitle == nil)
        #expect(harness.capabilities.media.onPlaybackChanged.listenerCount == 2)

        harness.capabilities.simulateMediaPlayback(track("track-2", "Second"))
        #expect(plugin.trackID == "track-2")
        #expect(plugin.title == "Second")
        #expect(plugin.updateCount == 1)
        #expect(plugin.firstTransitionTitle == "Second")
        #expect(harness.capabilities.media.onPlaybackChanged.listenerCount == 1)

        harness.capabilities.simulateMediaPlayback(track("track-3", "Finale", playing: false))
        #expect(plugin.trackID == "track-3")
        #expect(plugin.updateCount == 2)
        #expect(plugin.firstTransitionTitle == "Second")

        try await harness.registry.disable(pluginID: plugin.manifest.id)
        #expect(harness.capabilities.media.onPlaybackChanged.listenerCount == 0)

        harness.capabilities.simulateMediaPlayback(track("track-4", "After Stop"))
        #expect(plugin.trackID == "track-3")
        #expect(plugin.title == "Finale")
        #expect(plugin.updateCount == 2)
    }

    @Test("Media commands can be confirmed, stale or refused")
    func correlatedActionStaleAndRefusal() async throws {
        let harness = PluginTestHarness()
        let plugin  = MediaServiceExamplePlugin()

        harness.capabilities.simulateMediaPlayback(track("track-1", "Opening"))
        _ = try await harness.load(plugin)

        func send(_ id: String, track: String) async throws {
            try await harness.send(
                actionID: "playPause",
                to: plugin.manifest.id,
                parameters: ["requestID": id, "expectedTrackID": track]
            )
        }

        try await send("req-1", track: "track-1")
        #expect(plugin.lastCommandResult?.requestID == "req-1")
        #expect(plugin.lastCommandResult?.status == .confirmed)
        #expect(harness.capabilities.sentMediaCommandRequests.count == 1)

        harness.capabilities.simulateMediaPlayback(track("track-2", "Next"))
        try await send("req-2", track: "track-1")
        #expect(plugin.lastCommandResult?.requestID == "req-2")
        #expect(plugin.lastCommandResult?.status == .staleTrack)
        #expect(plugin.lastCommandResult?.activeTrackID == "track-2")

        harness.capabilities.backing.onMediaCommandRequest = { req in
            MediaCommandResult(requestID: req.requestID, status: .rejected, reason: "Refused by host policy.")
        }
        try await send("req-3", track: "track-2")
        #expect(plugin.lastCommandResult?.requestID == "req-3")
        #expect(plugin.lastCommandResult?.status == .rejected)
        #expect(plugin.lastCommandResult?.reason == "Refused by host policy.")

        await harness.tearDown()
    }

    @Test("Ignore mismatched replies and replies received after disable")
    func lateReply() async throws {
        let harness = PluginTestHarness()
        let plugin = MediaServiceExamplePlugin()
        _ = try await harness.load(plugin)
        let id = plugin.manifest.id

        harness.capabilities.backing.onMediaCommandRequest = { _ in
            MediaCommandResult(requestID: "other-request", status: .confirmed)
        }
        try await harness.send(actionID: "playPause", to: id)
        #expect(plugin.lastCommandResult == nil)

        harness.capabilities.backing.onMediaCommandRequest = { [weak registry = harness.registry] request in
            try await registry?.disable(pluginID: id)
            return MediaCommandResult(requestID: request.requestID, status: .confirmed)
        }
        try await harness.send(actionID: "playPause", to: id)
        #expect(!harness.registry.isEnabled(pluginID: id))
        #expect(plugin.lastCommandResult == nil)
        await harness.tearDown()
    }

}
