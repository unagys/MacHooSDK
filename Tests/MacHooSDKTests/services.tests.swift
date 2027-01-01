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

    @Test(.timeLimit(.minutes(1))) func disconnectAndCompatibility() async throws {

        let kind = try JSONDecoder().decode(HostEventKind.self, from: Data(#""weatherChanged""#.utf8))
        #expect(kind == .weather)
        #expect(try JSONEncoder().encode(kind) == Data(#""weather""#.utf8))
        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()
        // Buffer delivery and EOF in order, even when another suite holds the main actor.
        let (readings, sink) = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingOldest(2))
        defer { sink.finish() }
        let plugin = MacHooFeature(manifest: manifest) { services in

            services.battery.changes.connect { value in

                if let value { sink.yield(value.percentage) }

            }

        }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket)
        try await runner.start()
        let lifetime = try #require(plugin.services?.lifetime)
        var iterator = readings.makeAsyncIterator()
        var closed = false
        runner.client.onDisconnect = {

            closed = true
            sink.finish()

        }
        server.broadcastEvent(try .encode(kind: .batteryChanged, value: SystemBatterySnapshot(
            percentage: 34, isCharging: true
        )))
        let first = await iterator.next()
        try #require(first == 34)
        #expect(lifetime.active)
        server.stop()
        let extra = await iterator.next()
        #expect(extra == nil)
        try #require(closed)
        #expect(!runner.client.isConnected)
        #expect(!lifetime.active)
        #expect(lifetime.subscriptionCount == 0)
        #expect(runner.capabilities.battery == nil)
        #expect(runner.capabilities.onBatteryChanged.listenerCount == 0)
        // Only the already-enqueued deactivation remains. Explicit stop must not mask a missing teardown.
        try await until { plugin.services == nil }
        await runner.stop()

    }

    @Test func rawObserversClearOnceAfterAnEffectiveRevocation() {

        let host = DefaultHostCapabilities()
        let all: Set<PluginPermission> = [.mediaRead, .mediaLyrics, .weather, .vpn, .devices, .calendar]
        host.pushPermissions(all)
        host.pushMediaPlayback(.init(isPlaying: true, title: "Track", artist: "Test", trackID: "track"))
        host.pushMediaLyrics(.init(trackID: "track", lines: [], hasRomanization: false))
        host.pushConnectedDevices([.init(id: "test", name: "Device", kind: "headphones", batteryPercentage: 70)])
        host.pushWeather(.init(
            locationName: "Location", temperatureCelsius: 2, conditionSymbol: "cloud",
            conditionSummary: "Cloudy", updatedAt: Date()
        ))
        host.pushVPN(.init(id: "test", name: "VPN", state: .connected, serverAddress: nil))
        host.pushCalendarEvents([.init(
            id: "test", title: "Event", startDate: .now, endDate: Date().addingTimeInterval(60),
            isAllDay: false, meetingURL: nil
        )])
        var cleared: [PluginPermission] = []
        let tokens = [
            host.onPlaybackChanged.connect { if $0 == nil { cleared.append(.mediaRead) } },
            host.onLyricsChanged.connect { if $0 == nil { cleared.append(.mediaLyrics) } },
            host.onWeatherChanged.connect { if $0 == nil { cleared.append(.weather) } },
            host.onVPNChanged.connect { if $0 == nil { cleared.append(.vpn) } },
            host.onDevicesChanged.connect { if $0.isEmpty { cleared.append(.devices) } },
            host.onEventsChanged.connect { if $0.isEmpty { cleared.append(.calendar) } }
        ]
        defer { tokens.forEach { $0.disconnect() } }
        host.pushPermissions([.mediaRead])
        #expect(host.currentPlayback?.title == "Track")
        #expect(Set(cleared) == all.subtracting([.mediaRead]))
        host.pushPermissions([])
        host.pushPermissions([])
        host.pushPermissions(all)
        #expect(Set(cleared) == all)
        #expect(cleared.count == all.count)
        #expect(host.currentPlayback == nil)

    }

    @Test func revocationDuringRawDeliveryCannotRestoreAnEarlierTrack() {

        let host = DefaultHostCapabilities()
        host.pushPermissions([.mediaRead])
        var visible: [String?] = []
        let first = host.onPlaybackChanged.connect { [weak host] sample in

            if sample?.title == "Old" { host?.pushPermissions([]) }

        }
        let second = host.onPlaybackChanged.connect { visible.append($0?.title) }
        defer { first.disconnect(); second.disconnect() }
        host.pushMediaPlayback(.init(isPlaying: true, title: "Old", artist: "Test", trackID: "old"))
        #expect(visible == [nil])
        #expect(host.currentPlayback == nil)
        host.pushPermissions([.mediaRead])
        host.pushMediaPlayback(.init(isPlaying: true, title: "Fresh", artist: "Test", trackID: "new"))
        #expect(visible == [nil, "Fresh"])

    }

    @Test func regrantDuringPermissionDeliveryKeepsTheFreshSnapshot() {

        let host = DefaultHostCapabilities()
        host.pushPermissions([.mediaRead])
        var visible: [String?] = []
        var grants: [Set<PluginPermission>] = []
        let regrant = host.permissionReport?.changes.connect { [weak host] permissions in

            guard !permissions.contains(.mediaRead) else { return }
            host?.pushPermissions([.mediaRead])
            host?.pushMediaPlayback(.init(isPlaying: true, title: "Fresh", artist: "Test", trackID: "new"))

        }
        let history = host.permissionReport?.changes.connect { grants.append($0) }
        let first = host.onPlaybackChanged.connect { [weak host] sample in

            if sample?.trackID == "old" { host?.pushPermissions([]) }

        }
        let second = host.onPlaybackChanged.connect { visible.append($0?.title) }
        defer { regrant?.disconnect(); history?.disconnect(); first.disconnect(); second.disconnect() }
        host.pushMediaPlayback(.init(isPlaying: true, title: "Old", artist: "Test", trackID: "old"))
        #expect(grants == [[.mediaRead]])
        #expect(visible == ["Fresh"])
        #expect(host.currentPlayback?.trackID == "new")

    }

    @Test func revocationStopsNonOptionalDeliveryWithoutFabricatingABatterySample() {

        let host = DefaultHostCapabilities()
        host.pushPermissions([.systemEvents])
        var readings: [Int] = []
        let first = host.onBatteryChanged.connect { [weak host] sample in

            if sample.percentage == 10 { host?.pushPermissions([]) }

        }
        let second = host.onBatteryChanged.connect { readings.append($0.percentage) }
        defer { first.disconnect(); second.disconnect() }
        host.pushBattery(.init(percentage: 10, isCharging: false))
        #expect(readings.isEmpty)
        #expect(host.battery == nil)
        host.pushPermissions([.systemEvents])
        host.pushBattery(.init(percentage: 42, isCharging: true))
        #expect(readings == [42])

    }

    @Test func reentrantSnapshotSupersedesAnOlderSharedProjection() {

        let context = MockHostContext(pluginID: manifest.id)
        let host = context.mockCapabilities
        host.simulatePermissions([.mediaRead])
        let services = MacHooServices(context: context, permissions: manifest.requiredPermissions)
        defer { services.lifetime.disconnect() }
        var seen: [String?] = []
        services.music.playbackChanged.connect { [weak host] track in

            guard track?.trackID == "A" else { return }
            host?.simulateMediaPlayback(.init(isPlaying: true, title: "Second", artist: "Artist", trackID: "B"))

        }
        services.music.trackChanged.connect { seen.append($0.trackID) }
        host.simulateMediaPlayback(.init(isPlaying: true, title: "First", artist: "Artist", trackID: "A"))
        #expect(seen == ["B"])
        #expect(services.music.currentTrack?.trackID == "B")

    }

    @Test func reentrantGrantCannotReviveARevokedServiceSubscription() {

        let context = MockHostContext(pluginID: manifest.id)
        let host = context.mockCapabilities
        host.simulatePermissions([.mediaRead])
        let first = host.permissionReport?.changes.connect { [weak host] permissions in

            if permissions.isEmpty { host?.simulatePermissions([.mediaRead]) }

        }
        defer { first?.disconnect() }
        let services = MacHooServices(context: context, permissions: manifest.requiredPermissions)
        defer { services.lifetime.disconnect() }
        var old: [String?] = []
        var fresh: [String?] = []
        services.music.trackChanged.connect { old.append($0.trackID) }
        host.simulatePermissions([])
        #expect(services.status(for: .mediaRead) == .granted)
        #expect(services.lifetime.subscriptionCount == 0)
        services.music.trackChanged.connect { fresh.append($0.trackID) }
        host.simulateMediaPlayback(.init(isPlaying: true, title: "New", artist: "Artist", trackID: "new"))
        #expect(old.isEmpty)
        #expect(fresh == ["new"])

    }

    @Test func liveGrantsCancelOnlyTheRevokedService() async throws {

        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        server.resolvePermissions = { _ in [.ipc, .systemEvents, .mediaRead, .weather] }
        try server.start()
        var reports: [MacHooPermissionStatus] = []
        var samples: [Int] = []
        var tracks: [String] = []
        let plugin = MacHooFeature(manifest: manifest) { services in

            #expect(services.status(for: .weather) == .undeclared)
            #expect(services.status(for: .systemEvents) == .granted)
            services.permission(.systemEvents).observe { reports.append($0) }
            services.battery.changes.connect { if let reading = $0 { samples.append(reading.percentage) } }
            services.music.trackChanged.connect { tracks.append($0.title) }

        }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket)
        try await runner.start()
        let services = try #require(plugin.services)
        let clients = server.connectedPlugins
        #expect(clients.first?.grantedPermissions == [.ipc, .systemEvents, .mediaRead])
        #expect(clients.first?.protocolVersion == .current)
        #expect(reports == [.granted])
        let battery = services.battery
        server.broadcastEvent(try .encode(kind: .batteryChanged, value: SystemBatterySnapshot(
            percentage: 55, isCharging: false
        )))
        try await until { samples == [55] }
        #expect(battery.current?.percentage == 55)
        let waiting = Task { try await battery.changes.wait(timeout: .seconds(3)) }
        try await until { services.lifetime.subscriptionCount == 4 }
        #expect(server.setGrantedPermissions([.ipc, .mediaRead], for: manifest.id))
        try await until { reports == [.granted, .denied] }
        await #expect(throws: CancellationError.self) { _ = try await waiting.value }
        #expect(throws: MacHooServiceError.denied(.systemEvents)) { try services.require(.systemEvents) }
        #expect(runner.capabilities.battery == nil)
        #expect(battery.current == nil)
        #expect(runner.capabilities.onBatteryChanged.listenerCount == 0)
        #expect(runner.capabilities.onPlaybackChanged.listenerCount == 1)
        server.broadcastEvent(try .encode(kind: .batteryChanged, value: SystemBatterySnapshot(
            percentage: 16, isCharging: false
        )))
        server.broadcastEvent(try .encode(kind: .mediaPlayback, value: MediaPlaybackSnapshot(
            isPlaying: false, title: "Next", artist: "Test", trackID: "two"
        )))
        try await until { tracks == ["Next"] }
        #expect(samples == [55])
        #expect(runner.capabilities.battery == nil)
        #expect(server.setGrantedPermissions([.ipc, .systemEvents], for: manifest.id))
        try await until { reports == [.granted, .denied, .granted] }
        #expect(runner.capabilities.currentPlayback == nil)
        #expect(runner.capabilities.onPlaybackChanged.listenerCount == 0)
        services.power.battery.changes.connect { if let reading = $0 { samples.append(reading.percentage) } }
        server.broadcastEvent(try .encode(kind: .batteryChanged, value: SystemBatterySnapshot(
            percentage: 40, isCharging: true
        )))
        try await until { samples == [55, 40] }
        #expect(battery.current == nil)
        #expect(services.battery.current?.percentage == 40)
        await runner.stop()
        #expect(services.status(for: .systemEvents) == .inactive)
        #expect(services.lifetime.subscriptionCount == 0)
        #expect(runner.capabilities.permissionReport?.changes.listenerCount == 0)

    }

    @Test func revokedStreamsDiscardDebounceAndSuspendedResults() async throws {

        let context = MockHostContext(pluginID: manifest.id)
        let mock = context.mockCapabilities
        let services = MacHooServices(context: context, permissions: [.systemEvents, .sleepAssertion, .windowControl])
        #expect(services.status(for: .systemEvents) == .unknown)
        mock.simulatePermissions(services.permissions)
        let clock = MockClock()
        var outputs: [Int] = []
        let initial = services.power.battery
        initial.changes.debounce(.seconds(1), clock: clock.eventClock).connect {

            if let record = $0 { outputs.append(record.percentage) }

        }
        mock.simulateBattery(.init(percentage: 97, isCharging: true))
        #expect(clock.pendingCount == 1)
        mock.simulatePermissions([.sleepAssertion, .windowControl])
        #expect(clock.pendingCount == 0)
        mock.simulatePermissions(services.permissions)
        mock.simulateBattery(.init(percentage: 42, isCharging: true))
        #expect(initial.current == nil)
        #expect(services.battery.current?.percentage == 42)
        clock.advance(by: 2)
        #expect(outputs == [])

        mock.backing.onAcquireSleepAssertion = { [weak mock] _ in

            mock?.simulatePermissions([.systemEvents, .windowControl])

        }
        await #expect(throws: MacHooServiceError.denied(.sleepAssertion)) {

            try await services.power.preventSleep(id: "revoked", reason: "Tests")

        }
        #expect(mock.backing.activeAssertion == nil)
        mock.simulatePermissions(services.permissions)
        mock.backing.onAcquireSleepAssertion = { [weak mock] _ in

            mock?.simulatePermissions([])
            mock?.simulatePermissions([.systemEvents, .sleepAssertion, .windowControl])

        }
        await #expect(throws: MacHooServiceError.inactive) {

            try await services.power.preventSleep(id: "replaced", reason: "Tests")

        }
        #expect(mock.backing.activeAssertion == nil)
        services.lifetime.disconnect()

    }

    @Test func scopedHandoffDoesNotAuthorizeOtherSurfaces() async throws {

        let context = MockHostContext(pluginID: manifest.id)
        let mock = context.mockCapabilities
        let services = MacHooServices(
            context: context, permissions: [.floatingPopover, .mediaRead, .surfaceOverride, .menuBarExtra]
        )
        mock.backing.pushPermissions([.floatingPopover, .mediaRead, .menuBarExtra], playerHandoff: true)
        #expect(services.status(for: .surfaceOverride) == .denied)
        #expect(services.permitsPlayerHandoff)
        try await services.show(
            .floatingPopover, id: "player", title: "Music", node: .text(value: "Player"),
            handoff: .init(domain: "floatingMediaPlayer")
        )
        for invalidPolicy in ["airdrop", "floatingMediaPlayer"] {

            await #expect(throws: MacHooServiceError.denied(.surfaceOverride)) {

                try await services.show(
                    .floatingPopover, id: "invalid", title: "Other", node: .text(value: "Other"),
                    handoff: .init(domain: invalidPolicy, preserveAuxiliaryHostSurfaces: invalidPolicy != "floatingMediaPlayer")
                )

            }

        }
        await #expect(throws: MacHooServiceError.denied(.surfaceOverride)) {

            try await services.show(
                .menuBarExtra, id: "menu", title: "Music", node: .text(value: "Menu"),
                handoff: .init(domain: "floatingMediaPlayer")
            )

        }
        #expect(mock.publishedSurfaces.map(\.surfaceID) == ["player"])
        mock.backing.pushPermissions([.floatingPopover], playerHandoff: true)
        #expect(!services.permitsPlayerHandoff)
        services.lifetime.disconnect()

    }

    @Test func disconnectDuringActivationCancelsWait() async throws {

        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()
        var stoppedDuringActivation = false
        let plugin = MacHooFeature(manifest: manifest) { services in

            // This main-actor task runs once wait() suspends with its listener installed.
            Task { @MainActor in

                #expect(services.system.onBatteryChanged.listenerCount == 1)
                stoppedDuringActivation = true
                server.stop()

            }
            _ = try await services.battery.changes.wait(timeout: .seconds(5))

        }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket)
        await #expect(throws: CancellationError.self) { try await runner.start() }
        #expect(stoppedDuringActivation)
        #expect(plugin.services == nil)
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
        var activations = 0
        let plugin = MacHooFeature(manifest: manifest) { _ in activations += 1 }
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
            #expect(activations == 0)
            #expect(try PluginReloadStateStore.read(from: state, expectedPluginID: manifest.id)?.generation == generation)

        }

    }

    @Test func boundedReloadFiles() throws {

        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let state = dir.appending(path: "reload.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data(repeating: 0xff, count: ReloadStatePayload.maxStateBytes)
        let allowed = PluginReloadEnvelope(pluginID: manifest.id, generation: 2, payload: data)
        try PluginReloadStateStore.write(allowed, to: state)
        let bytes = try Data(contentsOf: state)
        let tooLarge = PluginReloadEnvelope(pluginID: manifest.id, generation: 3, payload: data + Data([1]))
        #expect(throws: MacHooError.self) { try PluginReloadStateStore.write(tooLarge, to: state) }
        #expect(try Data(contentsOf: state) == bytes)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let invalid = try encoder.encode(tooLarge)
        try invalid.write(to: state)
        #expect(throws: MacHooError.self) {

            try PluginReloadStateStore.read(from: state, expectedPluginID: manifest.id)

        }
        #expect(FileManager.default.fileExists(atPath: state.path))
        try bytes.write(to: state)
        let alias = dir.appending(path: "other")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: state)
        #expect(throws: MacHooError.self) {

            try PluginReloadStateStore.read(from: alias, expectedPluginID: manifest.id)

        }
        #expect(try PluginReloadStateStore.read(from: state, expectedPluginID: manifest.id)?.payload == data)

    }

    @Test func readyIsBoundToOneGeneration() async throws {

        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()
        let plugin = MacHooFeature(manifest: manifest) { _ in }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket, generation: 7)
        try await runner.start()
        let before = server.reloadGeneration
        let session = try #require(server.connectedPlugins.first)
        #expect(session.isReady)
        #expect(session.processID == ProcessInfo.processInfo.processIdentifier)
        #expect(session.launchGeneration == 7)
        for generation: UInt64 in [0, 6, 7, 8] {

            let reply = try await runner.client.sendRequest(.init(payload: .reloadNotice(.init(
                pluginID: manifest.id, phase: .ready, generation: generation
            ))))
            guard case .error(let error) = reply.payload else {

                Issue.record("The server acknowledged duplicate or unrelated readiness")
                continue

            }
            #expect(error.code == .invalidPayload)

        }
        #expect(server.reloadGeneration == before)
        await runner.stop()

    }

    @Test func handoffIsScopedToSupervisorAndPreservedUntilReady() async throws {

        let dir = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = dir.appending(path: "test.sock")
        let state = dir.appending(path: "reload.json")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()
        let epoch = UUID()
        let snapshot = PluginReloadEnvelope(pluginID: manifest.id, generation: 3, epoch: epoch, payload: Data([2]))
        try PluginReloadStateStore.write(snapshot, to: state)
        let fresh = MacHooOutOfProcessRunner(
            plugin: MacHooFeature(manifest: manifest) { _ in }, socketURL: socket,
            reloadStateURL: state, generation: 1, reloadEpoch: UUID()
        )
        try await fresh.start()
        #expect(FileManager.default.fileExists(atPath: state.path))
        await fresh.stop()
        try await until { server.connectedPlugins.isEmpty }

        let failed = MacHooOutOfProcessRunner(
            plugin: MacHooFeature(manifest: manifest) { _ in throw MacHooServiceError.unavailable },
            socketURL: socket, reloadStateURL: state, generation: 4, reloadEpoch: epoch
        )
        await #expect(throws: MacHooServiceError.unavailable) { try await failed.start() }
        try await until { server.connectedPlugins.isEmpty }
        #expect(try PluginReloadStateStore.read(from: state, expectedPluginID: manifest.id, consume: false)?.epoch == epoch)
        let recovered = MacHooOutOfProcessRunner(
            plugin: MacHooFeature(manifest: manifest) { _ in }, socketURL: socket,
            reloadStateURL: state, generation: 5, reloadEpoch: epoch, predecessor: 3
        )
        try await recovered.start()
        #expect(!FileManager.default.fileExists(atPath: state.path))
        await recovered.stop()

    }

    private func until(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {

            if ContinuousClock.now > deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(2))

        }

    }

}
