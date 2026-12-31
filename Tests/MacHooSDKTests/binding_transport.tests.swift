import Foundation
import MacHooSDK
import MacHooUI
import Testing

@Suite("Wire negotiation and host-resolved UI grants")
@MainActor
struct BindingTransportTests {

    private let id = "dev.machoo.test.transport"
    private let legacy = MacHooProtocolVersion(major: 1, minor: 7, patch: 0)
    private let permissions: Set<PluginPermission> = [.ipc, .settingsForm, .mediaRead, .mediaControl, .systemEvents]

    private func payload(_ node: MacHooViewNode, name: String = "main") -> SurfaceUpsertPayload {

        .init(pluginID: id, surfaceID: name, kind: .settingsForm, title: "Fixture", node: node)

    }

    private func handshake(_ version: MacHooProtocolVersion = .current) -> MacHooWireMessage {

        .init(protocolVersion: version, payload: .handshake(.init(
            pluginID: id, clientName: "Bindings", clientVersion: "2.2.0",
            requestedPermissions: permissions.sorted { $0.rawValue < $1.rawValue },
            additionalEvents: [.permissionsChanged]
        )))

    }

    private func check(_ message: MacHooWireMessage, accepted: Bool) {

        switch message.payload {

        case .ack(let reply): #expect(reply.accepted && accepted)
        case .error(let failure): #expect(!accepted, "Unexpected error: \(failure.message)")
        default: Issue.record("Unrelated wire response")

        }

    }

    @Test("Wire 1.8 is required even when a binding is inside a hidden replacement")
    func legacyValidation() throws {

        let node = MacHooWhen(.charging, otherwise: MacHooText(.musicTitle)) { MacHooViewNode.divider }
        #expect(try node.bindingPermissions() == [.mediaRead, .systemEvents])
        let current = MacHooWireMessage(payload: .surfaceUpsert(payload(node)))
        try current.validate()
        let codec = MacHooWireCodec()
        let bytes = try codec.encodeLine(current)
        #expect(try codec.decode(bytes).protocolVersion.description == "1.8.0")
        #expect(throws: MacHooError.self) { try MacHooWireCodec(hostVersion: legacy).decode(bytes) }
        try MacHooWireMessage(protocolVersion: legacy, payload: .surfaceUpsert(payload(.divider))).validate()
        let publish = MacHooWireMessage(protocolVersion: legacy, payload: .surfaceUpsert(payload(node)))
        #expect(throws: MacHooError.self) { try publish.validate() }
        let patch = SurfacePatchPayload(
            pluginID: id, surfaceID: "main", kind: .settingsForm, patches: [.init(targetNodeID: "a", replacement: node)]
        )
        #expect(throws: MacHooError.self) {

            try MacHooWireMessage(protocolVersion: legacy, payload: .surfacePatch(patch)).validate()

        }

    }

    @Test("Old clients receive their negotiated version on replies, errors and events")
    func mixedVersions() async throws {

        let root = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let server = MacHooIPCServer(socketURL: root.appending(path: "old.sock"))
        try server.start()
        defer {

            server.stop()
            try? FileManager.default.removeItem(at: root)

        }
        let client = MacHooIPCClient(socketURL: server.socketURL, protocolVersion: legacy)
        var versions: [MacHooProtocolVersion] = []
        client.onMessage = { message in versions.append(message.protocolVersion) }
        try client.connect()
        defer { client.disconnect() }
        let connected = try await client.sendRequest(handshake(legacy), timeoutSeconds: 2)
        check(connected, accepted: true)
        #expect(server.setGrantedPermissions(permissions, for: id))
        let plain = MacHooWireMessage(protocolVersion: legacy, payload: .surfaceUpsert(payload(.divider)))
        check(try await client.sendRequest(plain, timeoutSeconds: 2), accepted: true)
        let old = MacHooWireMessage(protocolVersion: legacy, payload: .surfaceUpsert(payload(MacHooText(.musicTitle))))
        check(try await client.sendRequest(old, timeoutSeconds: 2), accepted: false)
        let other = MacHooWireMessage(payload: .surfaceUpsert(payload(.divider, name: "new")))
        check(try await client.sendRequest(other, timeoutSeconds: 2), accepted: false)
        #expect(versions == Array(repeating: legacy, count: 5))
        #expect(server.activeSurfaces == [payload(.divider)])

    }

    @Test("Effective grants, revocation, denied patch, readmission and successor sessions")
    func liveGrants() async throws {

        let root = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let server = MacHooIPCServer(socketURL: root.appending(path: "grants.sock"))
        try server.start()
        defer {

            server.stop()
            try? FileManager.default.removeItem(at: root)

        }
        let client = MacHooIPCClient(socketURL: server.socketURL)
        try client.connect()
        defer { client.disconnect() }
        check(try await client.sendRequest(handshake()), accepted: true)
        let bound = payload(MacHooText(.musicTitle).keyed("display"))
        let wire = MacHooWireMessage(payload: .surfaceUpsert(bound))
        check(try await client.sendRequest(wire), accepted: false)
        let plain = payload(.divider, name: "unrelated")
        check(try await client.sendRequest(.init(payload: .surfaceUpsert(plain))), accepted: true)
        #expect(server.setGrantedPermissions([.mediaRead], for: id))
        check(try await client.sendRequest(wire), accepted: false)
        #expect(server.setGrantedPermissions([.settingsForm, .mediaRead], for: id))
        check(try await client.sendRequest(wire), accepted: true)
        let action = MacHooViewNode.binding(spec: .action(command: .playPause, title: "Play"))
        let node = MacHooWhen(.playing, otherwise: action) { MacHooText(.musicTitle) }
        let patch = MacHooWireMessage(payload: .surfacePatch(.init(
            pluginID: id, surfaceID: "main", kind: .settingsForm,
            patches: [.init(targetNodeID: "display", replacement: node)]
        )))
        check(try await client.sendRequest(patch), accepted: false)
        #expect(server.activeSurfaces == [bound, plain])
        #expect(server.setGrantedPermissions(permissions.union([.calendar]), for: id))
        let undeclared = payload(.binding(spec: .list(source: .calendar)))
        check(try await client.sendRequest(.init(payload: .surfaceUpsert(undeclared))), accepted: false)
        check(try await client.sendRequest(patch), accepted: true)
        #expect(server.setGrantedPermissions([.mediaRead, .settingsForm], for: id))
        #expect(server.activeSurfaces == [plain])
        #expect(server.setGrantedPermissions(permissions, for: id))
        #expect(server.activeSurfaces == [plain])
        check(try await client.sendRequest(wire), accepted: true)

        let replacement = MacHooIPCClient(socketURL: server.socketURL)
        try replacement.connect()
        defer { replacement.disconnect() }
        check(try await replacement.sendRequest(handshake()), accepted: true)
        #expect(server.activeSurfaces == [plain])
        check(try await replacement.sendRequest(wire), accepted: false)

    }

}
