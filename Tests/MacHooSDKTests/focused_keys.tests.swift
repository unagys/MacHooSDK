import Foundation
import MacHooSDK
import MacHooUI
import Testing

@Suite("Focused panel key declarations")
struct FocusedKeysTests {

    private let keys = #"[{"actionID":"apply","key":"enter"}]"#

    private func fixture(_ declarations: String? = nil, kind: String = "expandedPanel") -> Data {

        let field = declarations.map { #""focusedKeys":\#($0),"# } ?? ""
        return Data(("""
        {"acceptedFileTypes":[],"acceptsFileDrops":false,"cameraCutoutLayout":"belowCamera",\
        \(field)"kind":"\(kind)","metadata":{},\
        "node":{"button":{"id":"apply","parameters":{},"role":"standard","title":"Apply"}},\
        "pluginID":"dev.example.panel","surfaceID":"pad","title":"Pad"}
        """).utf8)

    }

    @Test("Wire 1.8 preserves the button and optional key declaration through a full round trip")
    func golden_payload() throws {

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let codec = MacHooWireCodec()
        for data in [fixture(), fixture(keys)] {

            let panel = try JSONDecoder().decode(SurfaceUpsertPayload.self, from: data)
            let frame = MacHooWireMessage(payload: .surfaceUpsert(panel))
            try frame.validate()
            let decoded = try codec.decode(codec.encodeLine(frame))
            #expect(decoded.protocolVersion.description == "1.8.0")
            guard case .surfaceUpsert(let surface) = decoded.payload else {

                Issue.record("Expected a surface upsert")
                return

            }
            #expect(try encoder.encode(surface) == data)

        }

    }

    @Test("A different surface kind cannot register a focused button")
    func reject_wrong_surface() {

        for kind in MacHooSurfaceKind.allCases where kind != .expandedPanel {

            #expect(throws: MacHooError.self) {

                let data = fixture(keys, kind: kind.rawValue)
                try JSONDecoder().decode(SurfaceUpsertPayload.self, from: data).validate()

            }

        }

    }

    @Test("Unknown, wildcard, duplicate, empty, oversized and parameterized declarations fail during decoding")
    func reject_malformed_declarations() {

        let entry = #"{"key":"enter","actionID":"apply"}"#
        let large = Array(repeating: entry, count: 100).joined(separator: ",")
        let bad = [
            "[]", "{}", "[\(entry),\(entry)]", "[\(large)]",
            #"[{"key":"*","actionID":"apply"}]"#,
            #"[{"key":"a","actionID":"apply"}]"#,
            #"[{"key":"command+v","actionID":"apply"}]"#,
            #"[{"key":"escape","actionID":"apply"}]"#,
            #"[{"key":"enter","actionID":""}]"#,
            #"[{"key":"enter","actionID":"*"}]"#,
            #"[{"key":"enter","actionID":"  "}]"#,
            #"[{"key":"enter","actionID":"apply\n"}]"#,
            #"[{"key":"enter","actionID":"apply","modifiers":"command"}]"#,
            #"[{"key":"enter","actionID":"apply","parameters":{"value":"1"}}]"#,
            #"[{"key":"enter","actionID":"apply","command":"open"}]"#,
            #"[{"key":"enter","actionID":"\#(String(repeating: "a", count: 129))"}]"#
        ]
        for declaration in bad {

            #expect(throws: (any Error).self) {

                try JSONDecoder().decode(SurfaceUpsertPayload.self, from: fixture(declaration))

            }

        }

    }

    @Test("Existing direct calls and the complete 1.8 initializer reference remain valid")
    func source_compatibility() throws {

        let create = SurfaceUpsertPayload.init(
            pluginID:surfaceID:kind:title:subtitle:symbolName:badgeText:cameraCutoutLayout:
            preferredWidth:preferredHeight:acceptsFileDrops:acceptedFileTypes:node:metadata:
            floatingPolicy:handoffPolicy:
        )
        let button = MacHooViewNode.button(id: "apply", title: "Apply")
        let direct = SurfaceUpsertPayload(
            pluginID: "dev.example.panel", surfaceID: "pad", kind: .expandedPanel, title: "Pad", node: button
        )
        let legacy = create(
            "dev.example.panel", "pad", .expandedPanel, "Pad", nil, nil, nil, .belowCamera,
            nil, nil, false, [], button, [:], nil, nil
        )
        #expect(legacy == direct)
        #expect(try JSONDecoder().decode(SurfaceUpsertPayload.self, from: fixture()) == direct)
        #expect(direct.focusedKeys == nil)

    }

    @Test("A reader without focused keys still decodes the original pointer action")
    func legacy_reader() throws {

        struct LegacyPanel: Decodable {

            let kind: MacHooSurfaceKind
            let node: MacHooViewNode

        }
        let surface = try JSONDecoder().decode(SurfaceUpsertPayload.self, from: fixture(keys))
        let old     = try JSONDecoder().decode(LegacyPanel.self, from: JSONEncoder().encode(surface))
        #expect(old.kind == .expandedPanel)
        #expect(old.node == .button(id: "apply", title: "Apply"))
        #expect(surface.focusedKeys == [.init(key: .enter, actionID: "apply")])

    }

    @Test("All semantic keys fit one panel and two distinct keys can activate the same button")
    func keypad() throws {

        let names = [
            "digit0", "digit1", "digit2", "digit3", "digit4", "digit5", "digit6", "digit7", "digit8", "digit9",
            "decimal", "add", "subtract", "multiply", "divide", "percent", "equals", "enter", "delete", "clear",
            "openParenthesis", "closeParenthesis", "power", "factorial", "exponent", "pi",
            "primaryMode", "secondaryMode"
        ]
        let declarations = try names.map { name in

            let key = try #require(MacHooFocusedKey(rawValue: name))
            return MacHooFocusedKeyBinding(key: key, actionID: name == "enter" ? "equals" : name)

        }
        let buttons = names.filter { $0 != "enter" }.map { MacHooViewNode.button(id: $0, title: $0) }
        let panel = SurfaceUpsertPayload(
            pluginID: "dev.example.panel", surfaceID: "pad", kind: .expandedPanel, title: "Pad",
            node: .glassCard(child: .grid(columns: 4, children: buttons)),
            focusedKeys: MacHooFocusedKeys(bindings: declarations)
        )
        try panel.validate()
        let data = try JSONEncoder().encode(panel)
        #expect(try JSONDecoder().decode(SurfaceUpsertPayload.self, from: data) == panel)

    }

    @Test("Typed declarations validate before publication even without decoding")
    func typed_validation() throws {

        let enter = MacHooFocusedKeyBinding(key: .enter, actionID: "apply")
        let invalid: [MacHooFocusedKeys] = [
            [], [enter, .init(key: .enter, actionID: "other")],
            [.init(key: .delete, actionID: "apply\u{0}")],
            [.init(key: .clear, actionID: String(repeating: "x", count: 129))],
            .init(bindings: Array(repeating: enter, count: 100))
        ]
        for map in invalid {

            #expect(throws: MacHooError.self) { try map.validate() }
            #expect(throws: MacHooError.self) { try JSONEncoder().encode(map) }

        }
        let longest = String(repeating: "x", count: 128)
        let valid: MacHooFocusedKeys = [.init(key: .enter, actionID: longest)]
        try valid.validate(for: .expandedPanel, node: .button(id: longest, title: "Apply"))

    }

    @Test("Shortcut targets must match the declared ASCII action byte for byte")
    func ascii_button_identity() throws {

        let keys: MacHooFocusedKeys = [.init(key: .enter, actionID: "K")]
        let equivalent = MacHooViewNode.button(id: "\u{212A}", title: "Kelvin")
        try equivalent.validate()
        #expect(throws: MacHooError.self) {

            try keys.validate(for: .expandedPanel, node: equivalent)

        }
        try keys.validate(for: .expandedPanel, node: .button(id: "K", title: "Kelvin"))

    }

    @Test("A target must be one visible, enabled, parameter-free button on the current panel")
    func reject_ineligible_targets() throws {

        let apply = MacHooViewNode.button(id: "apply", title: "Apply")
        let menu  = MacHooMenuItem(id: "menu", title: "Apply", actionID: "apply")
        let nodes: [MacHooViewNode] = [
            .button(id: "other", title: "Apply"),
            .button(id: "apply", title: " "),
            .button(id: "apply", title: "Apply", parameters: ["value": "1"]),
            .toggle(key: "setting", title: "Apply", isOn: false, actionID: "apply"),
            .contextMenu(items: [menu], child: .divider),
            .contextMenu(items: [menu], child: apply),
            .hstack(children: [apply, apply]),
            .hstack(children: [apply, apply.visible(when: .charging)]),
            .zstack(children: [apply, .text(value: "Top")]),
            .scroll(child: apply),
            .disclosure(id: "more", title: "More", child: apply),
            .disclosure(id: "more", title: "More", isExpanded: true, child: apply),
            .presentation(style: .init(dialog: .popover), child: .divider, detail: apply),
            .presentation(style: .init(dialog: .popover), child: apply, detail: .divider),
            .presentation(style: .init(swipeRightActionID: "apply"), child: apply),
            .hoverOverlay(content: .divider, overlay: apply),
            .styled(maxWidth: 0, child: apply),
            .styled(maxHeight: 0, child: apply),
            .styled(opacity: 0, child: .vstack(children: [apply])),
            apply.enabled(when: .playing),
            apply.visible(when: .charging),
            .binding(spec: .when(condition: .charging), content: .divider, alternate: apply)
        ]
        for node in nodes {

            try node.validate()
            let panel = SurfaceUpsertPayload(
                pluginID: "dev.example.panel", surfaceID: "pad", kind: .expandedPanel, title: "Pad",
                node: node, focusedKeys: [.init(key: .enter, actionID: "apply")]
            )
            #expect(throws: MacHooError.self) { try panel.validate() }

        }

    }

    @Test("An unconditional button keeps its normal binding requirements in a mixed tree")
    func visible_button() throws {

        let apply = MacHooViewNode.button(id: "apply", title: "Apply")
            .tint(when: .charging, active: .positive).padded(4)
        let tree = MacHooViewNode.cameraKeepoutRow(
            leading: .button(id: "other", title: "Other").visible(when: .playing),
            centerBelowCamera: .zstack(children: [.divider, .styled(opacity: 0.8, child: apply)])
        )
        let panel = SurfaceUpsertPayload(
            pluginID: "dev.example.panel", surfaceID: "pad", kind: .expandedPanel, title: "Pad",
            node: tree, focusedKeys: [.init(key: .enter, actionID: "apply")]
        )
        try panel.validate()
        #expect(try panel.node.bindingPermissions() == [.systemEvents, .mediaRead])

    }

    @Test("Text, secure and multiline editing cannot share the panel's key declarations")
    func reject_editors() throws {

        let fields: [MacHooViewNode] = [
            .textField(key: "query", placeholder: "", value: "", submitActionID: "search"),
            .secureField(key: "query", placeholder: "", submitActionID: "search"),
            .textArea(key: "query", placeholder: "", value: "", submitActionID: "search")
        ]
        let map: MacHooFocusedKeys = [.init(key: .enter, actionID: "apply")]
        for field in fields {

            let tree = MacHooViewNode.vstack(children: [.button(id: "apply", title: "Apply"), field])
            try tree.validate()
            #expect(throws: MacHooError.self) { try map.validate(for: .expandedPanel, node: tree) }

        }

    }

    @Test("The original map remains valid across a label patch and rejects removed or newly disabled targets")
    func patch_validation() throws {

        let panel = SurfaceUpsertPayload(
            pluginID: "dev.example.panel", surfaceID: "pad", kind: .expandedPanel, title: "Pad",
            node: .keyed(id: "slot", child: .button(id: "apply", title: "Apply")),
            focusedKeys: [.init(key: .enter, actionID: "apply")]
        )
        try panel.validate()
        let map = try #require(panel.focusedKeys)
        let new_button = MacHooViewNode.button(id: "apply", title: "Save", role: .primary)
        let updated = try panel.node.applying(patches: [.init(targetNodeID: "slot", replacement: new_button)])
        try map.validate(for: panel.kind, node: updated)
        for replacement in [MacHooViewNode.divider, new_button.enabled(when: .playing)] {

            let invalid = try updated.applying(patches: [.init(targetNodeID: "slot", replacement: replacement)])
            #expect(throws: MacHooError.self) { try map.validate(for: panel.kind, node: invalid) }

        }
        try map.validate(for: panel.kind, node: updated)

    }

    @Test("An invalid upsert over a local socket leaves the previous map intact until a full replacement")
    @MainActor
    func publication() async throws {

        let root   = URL.temporaryDirectory.appending(path: "keys-\(UUID().uuidString.prefix(12))")
        let server = MacHooIPCServer(socketURL: root.appending(path: "s"))
        defer {

            server.stop()
            try? FileManager.default.removeItem(at: root)

        }
        try server.start()
        let client = MacHooIPCClient(socketURL: server.socketURL)
        try client.connect()
        defer { client.disconnect() }

        let panel = try JSONDecoder().decode(SurfaceUpsertPayload.self, from: fixture(keys))
        let handshake = HandshakePayload(
            pluginID: panel.pluginID, clientName: "Panel", clientVersion: "1.0.0",
            requestedPermissions: [.ipc, .expandedPanel], additionalEvents: [.permissionsChanged]
        )
        let hello = try await client.sendRequest(.init(payload: .handshake(handshake)), timeoutSeconds: 2)
        guard case .ack(let accepted) = hello.payload, accepted.accepted else {

            Issue.record("Panel handshake failed")
            return

        }
        try #require(server.setGrantedPermissions([.ipc, .expandedPanel], for: panel.pluginID))
        let first = try await client.sendRequest(.init(payload: .surfaceUpsert(panel)), timeoutSeconds: 2)
        guard case .ack(let result) = first.payload, result.accepted else {

            Issue.record("Authorized panel was rejected")
            return

        }
        #expect(server.activeSurfaces == [panel])

        let hidden = SurfaceUpsertPayload(
            pluginID: panel.pluginID, surfaceID: panel.surfaceID, kind: panel.kind, title: panel.title,
            node: panel.node.opacity(0), focusedKeys: panel.focusedKeys
        )
        let reply = try await client.sendRequest(.init(payload: .surfaceUpsert(hidden)), timeoutSeconds: 2)
        guard case .error(let error) = reply.payload else {

            Issue.record("Expected rejection of a hidden button")
            return

        }
        #expect(error.code == .invalidPayload)
        #expect(server.activeSurfaces == [panel])

        let plain = try JSONDecoder().decode(SurfaceUpsertPayload.self, from: fixture())
        _ = try await client.sendRequest(.init(payload: .surfaceUpsert(plain)), timeoutSeconds: 2)
        #expect(server.activeSurfaces == [plain])

    }

}
