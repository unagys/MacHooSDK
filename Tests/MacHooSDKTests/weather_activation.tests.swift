import Foundation
import MacHooSDK
import Testing

@MainActor
@Suite("Weather delivery during runner activation")
struct WeatherActivationTests {

    @Test("Pre-ACK clears supersede the handoff without dropping unrelated bytes")
    func invalidation_before_activation() async throws {

        try await exercise([.grant, .clear], updates: [nil], temperature: nil)
        try await exercise([.clear], updates: [nil], temperature: nil)
        try await exercise([.grant, .malformed], updates: [nil], temperature: nil)
        try await exercise([.grant, .deny, .grant], updates: [nil], temperature: nil)
        try await exercise([.grant, .fresh, .deny, .grant], updates: [nil], temperature: nil)
        try await exercise([.grant, .invalid_grants, .grant], updates: [nil], temperature: nil)
        try await exercise([.grant, .fresh, .clear], updates: [nil], temperature: nil)
        try await exercise([.grant, .clear, .clear], updates: [nil], temperature: nil)

    }

    @Test("Initial grants, legacy hosts, denied access and newer weather retain their own semantics")
    func activation_controls() async throws {

        try await exercise([], updates: [], temperature: 20)
        try await exercise([.grant], updates: [], temperature: 20)
        try await exercise([.grant, .grant], updates: [], temperature: 20)
        try await exercise([.fresh], updates: [], temperature: 26)
        try await exercise([.grant, .clear, .fresh], updates: [], temperature: 26)
        try await exercise([.grant, .deny, .grant, .fresh], updates: [], temperature: 26)
        try await exercise([.grant, .deny, .fresh], updates: [], temperature: nil)
        try await exercise([.grant, .clear, .deny], updates: [], temperature: nil)
        try await exercise([.grant, .invalid_grants, .fresh], updates: [], temperature: nil)
        try await exercise([.deny, .clear], updates: [], temperature: nil)

    }

    @Test("A clear during activation reaches each listener once, including a later subscriber")
    func clear_during_activation() async throws {

        try await exercise([.grant, .fresh], updates: [nil], temperature: nil, late_clear: true)

    }

    @Test("Restarting the same runner discards the previous session's clear and restores a new file once")
    func reconnect() async throws {

        let directory = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket    = directory.appending(path: "weather.sock")
        let state     = directory.appending(path: "reload.json")
        let server    = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: directory) }
        let plugin = Probe()
        let id     = plugin.manifest.id
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin, socketURL: socket, reloadStateURL: state, generation: 2, reloadEpoch: nil,
            storage: InMemoryPluginStorage(pluginID: id)
        )
        for clear in [true, false] {

            try server.start()
            try PluginReloadStateStore.write(.init(pluginID: id, generation: 1, payload: Data([20, 42])), to: state)
            server.resolvePermissions = { [weak server] _ in

                server?.setGrantedPermissions([.ipc, .weather], for: id)
                if clear { server?.broadcastEvent(.init(kind: .weather, data: Data("null".utf8))) }
                return nil

            }
            try await runner.start()
            try await runner.start()
            let expected_updates: [Double?] = clear ? [nil] : []
            #expect(plugin.updates_at_restore == expected_updates)
            #expect(plugin.temperature_at_restore == (clear ? nil : 20))
            #expect(!FileManager.default.fileExists(atPath: state.path))
            await runner.stop()
            #expect(runner.capabilities.onWeatherChanged.listenerCount == 0)
            server.stop()

        }
        #expect(plugin.restores == [Data([20, 42]), Data([20, 42])])

    }

    private enum Event: String {

        case grant, deny, invalid_grants, clear, malformed, fresh

    }

    private func exercise(
        _ events: [Event], updates: [Double?], temperature: Double?, late_clear: Bool = false
    ) async throws {

        let directory = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket    = directory.appending(path: "weather.sock")
        let server    = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: directory) }
        try server.start()
        let plugin = Probe()
        let id     = plugin.manifest.id
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin, socketURL: socket, reloadStateURL: nil, generation: 2,
            storage: InMemoryPluginStorage(pluginID: id)
        )
        let clear = HostEventPayload(kind: .weather, data: Data("null".utf8))
        let fresh = try HostEventPayload.encode(kind: .weather, value: WeatherSnapshot(
            locationName: "Bay", temperatureCelsius: 26, conditionSymbol: "sun.max", conditionSummary: "Clear"
        ))
        let handoff = MacHooWireMessage(payload: .reloadRestoreState(.init(
            pluginID: id, generation: 1, stateData: Data([20, 42])
        )))
        // Insert the predecessor's bytes after the first permission report, before the next socket frame.
        let token = runner.capabilities.permissionReport?.changes.connectOnce { [weak runner] _ in

            runner?.client.onMessage?(handoff)

        }
        defer { token?.disconnect() }
        var raw_updates: [Double?] = []
        let early = runner.capabilities.onWeatherChanged.connect { raw_updates.append($0?.temperatureCelsius) }
        defer { early.disconnect() }
        server.resolvePermissions = { [weak server, weak runner] _ in

            if events.first != .grant && events.first != .deny { runner?.client.onMessage?(handoff) }
            for event in events {

                switch event {
                case .grant: server?.setGrantedPermissions([.ipc, .weather], for: id)
                case .deny: server?.setGrantedPermissions([.ipc], for: id)
                case .invalid_grants:
                    server?.broadcastEvent(.init(kind: .permissionsChanged, targetPluginID: id, data: Data("{}".utf8)))
                case .clear: server?.broadcastEvent(clear)
                case .malformed: server?.broadcastEvent(.init(kind: .weather, data: Data("{}".utf8)))
                case .fresh: server?.broadcastEvent(fresh)
                }

            }
            return nil

        }
        if late_clear {

            plugin.during_activation = { [weak runner] in

                let runner = try #require(runner)
                server.broadcastEvent(clear)
                // A correlated reply on the same stream is an ordering barrier, independent of scheduling.
                _ = try await runner.client.sendRequest(.init(payload: .activityDismiss(.init(pluginID: id))))

            }

        }
        try await runner.start()
        let trace  = events.map(\.rawValue).joined(separator: " → ")
        let report = events.last { $0 == .grant || $0 == .deny || $0 == .invalid_grants }
        let allowed = runner.capabilities.permissionReport?.granted?.contains(.weather)
        #expect(allowed == report.map { $0 == .grant }, "\(trace)")
        #expect(plugin.restores == [Data([20, 42])], "\(trace)")
        #expect(plugin.updates_at_restore == updates, "\(trace)")
        #expect(plugin.temperature_at_restore == temperature, "\(trace)")
        #expect(plugin.updates == updates, "\(trace)")
        #expect(plugin.last_listener_updates == updates, "\(trace)")
        if events == [.grant, .clear] { #expect(raw_updates == [nil]) }
        if late_clear { #expect(raw_updates == [26, nil]) }
        await runner.stop()
        plugin.during_activation = nil
        #expect(runner.capabilities.permissionReport?.granted == nil)
        #expect(runner.capabilities.currentWeather == nil)
        #expect(runner.capabilities.onWeatherChanged.listenerCount == 1)

    }

    @MainActor
    private final class Probe: MacHooPlugin {

        let manifest = PluginManifest(
            id: "dev.machoo.test.weather-activation", name: "Weather", version: "1.0.0",
            summary: "Activation test", requiredPermissions: [.ipc, .weather]
        )
        var during_activation: (() async throws -> Void)?
        var restores: [Data] = []
        var updates: [Double?] = []
        var last_listener_updates: [Double?] = []
        var updates_at_restore: [Double?] = []
        var temperature_at_restore: Double?
        private var subscriptions: [MacHooSubscription] = []

        func activate(in context: any MacHooHostContext) async throws {

            updates.removeAll()
            last_listener_updates.removeAll()
            temperature_at_restore = nil
            let signal = context.capabilities.weather.onWeatherChanged
            subscriptions.append(signal.connect { [weak self] in self?.updates.append($0?.temperatureCelsius) })
            try await during_activation?()
            subscriptions.append(signal.connect { [weak self] in

                self?.last_listener_updates.append($0?.temperatureCelsius)

            })

        }

        func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

            restores.append(data)
            updates_at_restore = updates
            guard context.capabilities.permissionReport?.granted?.contains(.weather) != false else { return }
            temperature_at_restore = context.capabilities.weather.currentWeather?.temperatureCelsius
            if updates.isEmpty, temperature_at_restore == nil { temperature_at_restore = data.first.map(Double.init) }

        }

        func deactivate() async {

            subscriptions.removeAll()

        }

    }

}
