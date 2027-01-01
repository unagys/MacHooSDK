import Foundation
import MacHooSDK
import MacHooSDKTesting
import MacHooUI
import Testing

@MainActor
@Suite("Focused panel publication and keyed patches")
struct FocusedPanelPatchTests {

    private let id = "dev.machoo.test.focused-panel"
    private let keys: MacHooFocusedKeys = [.init(key: .enter, actionID: "apply")]

    private func panel(_ title: String) -> SurfaceUpsertPayload {

        .init(
            pluginID: id, surfaceID: "pad", kind: .expandedPanel, title: "Pad",
            subtitle: "Example", symbolName: "rectangle", badgeText: "1", preferredWidth: 280, preferredHeight: 96,
            node: MacHooViewNode.button(id: "apply", title: title).keyed("target"),
            metadata: ["revision": "first"], focusedKeys: keys
        )

    }

    private func patch(_ replacement: MacHooViewNode) -> SurfacePatchPayload {

        .init(
            pluginID: id, surfaceID: "pad", kind: .expandedPanel,
            patches: [.init(targetNodeID: "target", replacement: replacement)]
        )

    }

    @Test("The convenience API preserves normal panel grants and validates bindings before publication")
    func service_grants() async throws {

        let context  = MockHostContext(pluginID: id)
        let host     = context.mockCapabilities
        let services = MacHooServices(context: context, permissions: [.ipc, .expandedPanel])
        defer { services.lifetime.disconnect() }

        host.simulatePermissions([.ipc])
        await #expect(throws: MacHooServiceError.denied(.expandedPanel)) {

            try await services.show(.expandedPanel, id: "pad", title: "Pad", node: panel("Apply").node, focusedKeys: keys)

        }
        host.simulatePermissions([.ipc, .expandedPanel])
        await #expect(throws: MacHooError.self) {

            try await services.show(.expandedPanel, id: "pad", title: "Pad", node: .divider, focusedKeys: keys)

        }
        #expect(host.publishedSurfaces.isEmpty)
        try await services.show(.expandedPanel, id: "pad", title: "Pad", node: panel("Apply").node, focusedKeys: keys)
        #expect(host.publishedSurfaces.first?.focusedKeys == keys)
        try await services.show(.expandedPanel, id: "pad", title: "Pad", node: panel("Click").node)
        #expect(host.publishedSurfaces.count == 1)
        #expect(host.publishedSurfaces.first?.focusedKeys == nil)

    }

    @Test("An optional shortcut cannot be activated by a legacy connection or inherited by a successor")
    func session_boundary() async throws {

        let root   = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let server = MacHooIPCServer(socketURL: root.appending(path: "k.sock"))
        try server.start()
        defer {

            server.stop()
            try? FileManager.default.removeItem(at: root)

        }
        server.resolvePermissions = { _ in [.ipc, .expandedPanel] }
        var connections = [MacHooIPCClient]()
        defer { for client in connections { client.disconnect() } }
        let legacy = MacHooProtocolVersion(major: 1, minor: 7, patch: 0)
        for version in [legacy, .current, .current] {

            let client = MacHooIPCClient(socketURL: server.socketURL, protocolVersion: version)
            try client.connect()
            connections.append(client)
            let hello = HandshakePayload(
                pluginID: id, clientName: "Pad", clientVersion: "1.0.0", requestedPermissions: [.ipc, .expandedPanel],
                additionalEvents: [.permissionsChanged]
            )
            let result = try await client.sendRequest(.init(protocolVersion: version, payload: .handshake(hello)))
            guard case .ack(let ack) = result.payload, ack.accepted else {

                Issue.record("Handshake rejected")
                return

            }
            #expect(server.activeSurfaces.isEmpty)
            let message = MacHooWireMessage(protocolVersion: version, payload: .surfaceUpsert(panel("Run")))
            let response = try await client.sendRequest(message)
            if version == legacy {

                if case .error(let failure) = response.payload {

                    #expect(failure.code == .invalidPayload)

                } else {

                    Issue.record("Shortcut accepted on a legacy connection")

                }
                #expect(server.activeSurfaces.isEmpty)

            } else {

                #expect(server.activeSurfaces == [panel("Run")])

            }

        }

    }

    @Test("A patched mock keeps the original map and rejects removing its button")
    func mock_patch() async throws {

        let context = MockHostContext(pluginID: id)
        let client  = context.capabilities.surfaces
        let host    = context.mockCapabilities
        try await client.publishSurface(panel("Apply"))
        try await client.patchSurface(patch(.button(id: "apply", title: "Run")))
        #expect(host.publishedSurfaces == [panel("Run")])
        await #expect(throws: MacHooError.self) {

            try await client.patchSurface(patch(.divider))

        }
        #expect(host.publishedSurfaces == [panel("Run")])

    }

    @Test("A panel needs its own session grant and an intact target across a live patch")
    func socket_patch() async throws {

        let root   = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let server = MacHooIPCServer(socketURL: root.appending(path: "p.sock"))
        try server.start()
        defer {

            server.stop()
            try? FileManager.default.removeItem(at: root)

        }
        let client = MacHooIPCClient(socketURL: server.socketURL)
        try client.connect()
        defer { client.disconnect() }
        let accepted = try await client.sendRequest(.init(payload: .handshake(.init(
            pluginID: id, clientName: "Pad", clientVersion: "1.0.0", requestedPermissions: [.ipc, .expandedPanel],
            additionalEvents: [.permissionsChanged]
        ))), timeoutSeconds: 2)
        guard case .ack(let hello) = accepted.payload, hello.accepted else {

            Issue.record("Handshake rejected")
            return

        }
        let upsert = MacHooWireMessage(payload: .surfaceUpsert(panel("Apply")))
        let denied = try await client.sendRequest(upsert, timeoutSeconds: 2)
        if case .error(let error) = denied.payload {

            #expect(error.code == .unauthorizedCapability)

        } else {

            Issue.record("Accepted shortcuts without an active panel grant")

        }
        #expect(server.activeSurfaces.isEmpty)
        #expect(server.setGrantedPermissions([.ipc, .expandedPanel], for: id))
        let first = try await client.sendRequest(upsert, timeoutSeconds: 2)
        guard case .ack(let response) = first.payload, response.accepted else {

            Issue.record("Panel not admitted after grant")
            return

        }
        let edit = patch(.button(id: "apply", title: "Run"))
        let changed = try await client.sendRequest(.init(payload: .surfacePatch(edit)), timeoutSeconds: 2)
        if case .ack(let ack) = changed.payload { #expect(ack.accepted) } else { Issue.record("Patch rejected") }
        #expect(server.activeSurfaces == [panel("Run")])
        let generation = server.reloadGeneration
        let invalid = patch(.button(id: "different", title: "Run"))
        let rejected = try await client.sendRequest(.init(payload: .surfacePatch(invalid)), timeoutSeconds: 2)
        if case .error(let error) = rejected.payload {

            #expect(error.code == .invalidPayload)

        } else {

            Issue.record("Removed a focused button through a patch")

        }
        #expect(server.reloadGeneration == generation)
        #expect(server.activeSurfaces == [panel("Run")])
        #expect(server.setGrantedPermissions([.ipc], for: id))
        #expect(server.activeSurfaces.isEmpty)
        #expect(server.setGrantedPermissions([.ipc, .expandedPanel], for: id))
        #expect(server.activeSurfaces.isEmpty)

    }

}
