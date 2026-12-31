import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

@MainActor
@Suite("Scoped services over typed signals and IPC")
struct ServicesTests {

    private let manifest = PluginManifest(
        id: "dev.machoo.test.services", name: "Services", version: "1.0.0",
        summary: "Subscription tests", category: .utilities, symbolName: "bolt",
        requiredPermissions: [.ipc, .systemEvents, .mediaRead]
    )

    @Test func eventOrderingAndScope() {

        let source = MacHooSignal<Int>()
        let owner = MacHooLifetime()
        let events = owner.events(source)
        var seen: [String] = []
        events.once { value in

            seen.append("once\(value)")
            source.emit(2)

        }
        let manual = events.filter { $0 > 0 }.map { $0 * 2 }.compactMap { $0 == 6 ? nil : $0 }
            .removeDuplicates().connect { seen.append(String($0)) }
        source.emit(1)
        source.emit(1)
        source.emit(3)
        #expect(seen == ["once1", "4", "2"])
        #expect(owner.subscriptionCount == 1)
        manual.disconnect()
        #expect(owner.subscriptionCount == 0)
        #expect(source.listenerCount == 0)
        owner.disconnect()
        events.connect { _ in Issue.record("Inactive listener") }
        #expect(source.listenerCount == 0)

    }

    @Test func replayAndActivation() async throws {

        let context = MockHostContext(pluginID: manifest.id)
        let mock = context.mockCapabilities
        mock.simulateBattery(.init(percentage: 80, isCharging: false))
        var seen: [Int] = []
        let feature = MacHooFeature(manifest: manifest) { services in

            services.battery.observe { sample in

                guard let sample else { return }
                seen.append(sample.percentage)
                if sample.percentage == 80 { mock.simulateBattery(.init(percentage: 70, isCharging: false)) }

            }
            try services.show("Battery")

        }
        try await feature.activate(in: context)
        let services = try #require(feature.services)
        #expect(services.system.battery?.percentage == 70)
        #expect(context.activeActivities().first?.content?.title == "Battery")
        mock.simulateBattery(.init(percentage: 70, isCharging: false))
        #expect(seen == [80, 70])
        await feature.deactivate()
        mock.simulateBattery(.init(percentage: 60, isCharging: false))
        #expect(seen == [80, 70])
        #expect(services.system.onBatteryChanged.listenerCount == 0)
        #expect(throws: MacHooServiceError.inactive) { try services.show("Stale") }
        let failing = MacHooFeature(manifest: manifest) { services in

            services.battery.changes.connect { _ in Issue.record("Failed activation leaked a listener") }
            try services.require(.mediaControl)

        }
        await #expect(throws: MacHooServiceError.undeclared(.mediaControl)) { try await failing.activate(in: context) }
        #expect(failing.services == nil)
        #expect(services.system.onBatteryChanged.listenerCount == 0)

    }

    @Test func trackIdentityAndClock() async throws {

        let context = MockHostContext(pluginID: manifest.id)
        let services = MacHooServices(context: context, permissions: manifest.requiredPermissions)
        let music = services.music
        var tracks: [String] = []
        var volumes: [Double?] = []
        music.trackChanged.connect { tracks.append($0.title) }
        music.volumeChanged.connect { volumes.append($0) }
        for volume in [0.2, 0.7, 0.7] {

            context.mockCapabilities.simulateMediaPlayback(.init(
                isPlaying: true, title: "First", artist: "Example", duration: 20, elapsed: 3, trackID: "1",
                clockAnchorEpoch: 10, playbackRate: 2, volume: volume, sessionID: "A"
            ))

        }
        #expect(music.elapsed(at: Date(timeIntervalSince1970: 12)) == 7)
        #expect(tracks == ["First"])
        #expect(volumes == [0.2, 0.7])
        context.mockCapabilities.simulateMediaPlayback(nil)
        context.mockCapabilities.simulateMediaPlayback(.init(
            isPlaying: false, title: "Second", artist: "Example", trackID: "1", sessionID: "B"
        ))
        #expect(tracks == ["First", "Second"])
        await #expect(throws: MacHooServiceError.undeclared(.mediaControl)) { try await music.togglePlayback() }
        services.lifetime.disconnect()
        #expect(services.media.onPlaybackChanged.listenerCount == 0)

    }

    @Test func virtualTimeAndWait() async throws {

        let owner = MacHooLifetime()
        let signal = MacHooSignal<Int>()
        let events = owner.events(signal)
        let clock = MockClock()
        var quiet: [Int] = []
        var leading: [Int] = []
        events.debounce(.seconds(1), clock: clock.eventClock).connect { quiet.append($0) }
        events.throttle(.seconds(1), clock: clock.eventClock).connect { leading.append($0) }
        signal.emit(1)
        clock.advance(by: 0.5)
        signal.emit(2)
        clock.advance(by: 1)
        signal.emit(3)
        #expect(quiet == [2])
        #expect(leading == [1, 3])
        let timed = Task { try await events.wait(timeout: .seconds(2), clock: clock.eventClock) }
        try await until { clock.pendingCount == 2 }
        clock.advance(by: 2)
        await #expect(throws: MacHooEventError.timeout) { try await timed.value }
        let cancelled = Task { try await events.wait() }
        try await until { signal.listenerCount == 3 }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let future = Task { try await events.wait() }
        try await until { signal.listenerCount == 3 }
        signal.emit(4)
        #expect(try await future.value == 4)
        let stopped = Task { try await events.wait() }
        try await until { signal.listenerCount == 3 }
        owner.disconnect()
        await #expect(throws: CancellationError.self) { try await stopped.value }
        #expect(signal.listenerCount == 0)
        #expect(clock.pendingCount == 0)

    }

    @Test func slowConsumerCoalesces() async throws {

        let owner = MacHooLifetime()
        let source = MacHooSignal<Int>()
        var seen: [Int] = []
        var gate: CheckedContinuation<Void, Never>?
        owner.events(source).connectAsync { value in

            seen.append(value)
            if value == 0 { await withCheckedContinuation { gate = $0 } }

        }
        source.emit(0)
        try await until { gate != nil }
        for value in 1...1000 { source.emit(value) }
        gate?.resume()
        try await until { seen.count == 2 }
        #expect(seen == [0, 1000])
        owner.disconnect()
        #expect(source.listenerCount == 0)

    }

    @Test func disconnectAndCompatibility() async throws {

        let kind = try JSONDecoder().decode(HostEventKind.self, from: Data(#""weatherChanged""#.utf8))
        #expect(kind == .weather)
        #expect(try JSONEncoder().encode(kind) == Data(#""weather""#.utf8))
        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()
        var readings: [Int] = []
        let plugin = MacHooFeature(manifest: manifest) { services in

            services.battery.changes.connect { value in

                if let value { readings.append(value.percentage) }

            }

        }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket)
        try await runner.start()
        var closed = false
        runner.client.onDisconnect = { closed = true }
        server.broadcastEvent(try .encode(kind: .batteryChanged, value: SystemBatterySnapshot(
            percentage: 34, isCharging: true
        )))
        try await until { readings == [34] }
        server.stop()
        try await until { closed && plugin.services == nil }
        #expect(runner.capabilities.battery == nil)
        #expect(runner.capabilities.onBatteryChanged.listenerCount == 0)
        await runner.stop()

    }

    @Test func disconnectDuringActivationCancelsWait() async throws {

        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()
        let plugin = MacHooFeature(manifest: manifest) { services in

            _ = try await services.battery.changes.wait(timeout: .seconds(5))

        }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket)
        let task = Task { try await runner.start() }
        defer { task.cancel() }
        try await until { runner.capabilities.onBatteryChanged.listenerCount == 1 }
        server.stop()
        try await until { plugin.services == nil }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(runner.capabilities.onBatteryChanged.listenerCount == 0)
        #expect(!runner.client.isConnected)

    }

    @Test func sharedPlaybackSubscriptionReleasesLastConsumer() {

        let context = MockHostContext(pluginID: manifest.id)
        let scope = MacHooServices(context: context, permissions: manifest.requiredPermissions)
        let source = scope.media.onPlaybackChanged
        var events: [String] = []
        let a = scope.music.trackChanged.connect { _ in events.append("track") }
        let b = scope.music.volumeChanged.connect { _ in events.append("volume") }
        #expect(source.listenerCount == 1)
        context.mockCapabilities.simulateMediaPlayback(.init(
            isPlaying: false, title: "Example", artist: "Artist", trackID: "A", volume: 0.3
        ))
        #expect(events == ["track", "volume"])
        a.disconnect()
        #expect(source.listenerCount == 1)
        b.disconnect()
        #expect(source.listenerCount == 0)
        #expect(scope.lifetime.subscriptionCount == 0)
        scope.music.playbackChanged.connect { _ in events.append("again") }
        #expect(source.listenerCount == 1)
        scope.lifetime.disconnect()
        #expect(source.listenerCount == 0)
        #expect(scope.music.currentTrack == nil)

    }

    @Test func mismatchedReloadGenerationIsPreserved() async throws {

        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let state = dir.appending(path: "reload.json")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()
        let plugin = MacHooFeature(manifest: manifest) { _ in }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket, reloadStateURL: state, generation: 5)
        for generation: UInt64 in [1, 5, 6] {

            try PluginReloadStateStore.write(
                .init(pluginID: manifest.id, generation: generation, payload: Data([42])), to: state
            )
            do {

                try await runner.start()
                Issue.record("Accepted a mismatched predecessor")
                await runner.stop()

            } catch MacHooError.reloadStateInvalid {}
            #expect(!runner.client.isConnected)
            #expect(try PluginReloadStateStore.read(from: state, expectedPluginID: manifest.id)?.generation == generation)

        }

    }

    private func until(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {

            if ContinuousClock.now > deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(2))

        }

    }

}
