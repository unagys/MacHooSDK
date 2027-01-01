import Foundation
import MacHooSDK
import MacHooUI
import Testing

// MARK: - Focused Schema & Wire Compatibility Tests

@Suite("Focused panel wire schema and protocol compatibility")
struct FocusedSchemaTests {

    // MARK: - Fixtures

    private let pluginID = "dev.example.focused-schema"
    private let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)
    private let legacy = MacHooProtocolVersion(major: 1, minor: 7, patch: 0)
    private let singleKey: MacHooFocusedKeys = [.init(key: .enter, actionID: "apply")]

    private func staticPanel(
        surfaceID: String = "pad",
        kind: MacHooSurfaceKind = .expandedPanel,
        buttonTitle: String = "Apply",
        focusedKeys: MacHooFocusedKeys? = nil
    ) -> SurfaceUpsertPayload {

        SurfaceUpsertPayload(
            pluginID: pluginID,
            surfaceID: surfaceID,
            kind: kind,
            title: "Pad",
            node: MacHooViewNode.button(id: "apply", title: buttonTitle).keyed("slot"),
            focusedKeys: focusedKeys
        )

    }

    private func loadSchemaDefs() throws -> [String: Any] {

        let schemaURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "schemas/wire-protocol-v2.schema.json")
        let data = try Data(contentsOf: schemaURL)
        let raw = try JSONSerialization.jsonObject(with: data)
        let root = try #require(raw as? [String: Any])
        return try #require(root["$defs"] as? [String: Any])

    }

    private func encodedJSONObject(_ message: MacHooWireMessage) throws -> [String: Any] {

        let data = try MacHooWireCodec().encode(message)
        let raw = try JSONSerialization.jsonObject(with: data)
        return try #require(raw as? [String: Any])

    }

    private func mutatePayloadData(
        of message: MacHooWireMessage,
        _ transform: (inout [String: Any]) -> Void
    ) throws -> Data {

        var root = try encodedJSONObject(message)
        var payload = try #require(root["payload"] as? [String: Any])
        transform(&payload)
        root["payload"] = payload
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])

    }

    // MARK: - Schema Vocabulary & Runtime Validation Tests

    @Test("Wire schema definitions match Swift vocabulary, encoded keys, and runtime semantic rejections")
    func schema_vocabulary_and_runtime_coverage() throws {

        let defs = try loadSchemaDefs()

        // 1. Schema enum matches MacHooFocusedKey.allCases verbatim (28 semantic keys).
        let keyDef = try #require(defs["MacHooFocusedKey"] as? [String: Any])
        let schemaKeys = try #require(keyDef["enum"] as? [String])
        let swiftKeys = MacHooFocusedKey.allCases.map(\.rawValue)
        #expect(schemaKeys.count == 28)
        #expect(schemaKeys == swiftKeys)

        // 2. Closed item schema uses minLength/maxLength + negated character class (no $-anchor).
        let bindingDef = try #require(defs["MacHooFocusedKeyBinding"] as? [String: Any])
        let bindingRequired = try #require(bindingDef["required"] as? [String])
        let bindingProps = try #require(bindingDef["properties"] as? [String: Any])
        let actionIDDef = try #require(bindingProps["actionID"] as? [String: Any])
        let actionIDNot = try #require(actionIDDef["not"] as? [String: Any])
        #expect(Set(bindingRequired) == ["key", "actionID"])
        #expect(Set(bindingProps.keys) == ["key", "actionID"])
        #expect(bindingDef["additionalProperties"] as? Bool == false)
        #expect(actionIDDef["minLength"] as? Int == 1)
        #expect(actionIDDef["maxLength"] as? Int == 128)
        #expect(actionIDDef["pattern"] == nil)
        #expect(actionIDNot["pattern"] as? String == "[^A-Za-z0-9._:-]")

        // 3. Array bounds, uniqueItems, and conditional expandedPanel constraint on SurfaceUpsertPayload.
        let focusedKeysDef = try #require(defs["MacHooFocusedKeys"] as? [String: Any])
        #expect(focusedKeysDef["minItems"] as? Int == 1)
        #expect(focusedKeysDef["maxItems"] as? Int == 28)
        #expect(focusedKeysDef["uniqueItems"] as? Bool == true)

        let surfaceDef = try #require(defs["SurfaceUpsertPayload"] as? [String: Any])
        let surfaceProps = try #require(surfaceDef["properties"] as? [String: Any])
        let surfaceRequired = try #require(surfaceDef["required"] as? [String])
        let surfaceIf = try #require(surfaceDef["if"] as? [String: Any])
        let surfaceThen = try #require(surfaceDef["then"] as? [String: Any])
        let thenProps = try #require(surfaceThen["properties"] as? [String: Any])
        let thenKind = try #require(thenProps["kind"] as? [String: Any])
        #expect(surfaceDef["additionalProperties"] as? Bool == false)
        #expect(!surfaceRequired.contains("focusedKeys"))
        #expect((surfaceProps["focusedKeys"] as? [String: Any])?["$ref"] as? String == "#/$defs/MacHooFocusedKeys")
        #expect(surfaceIf["required"] as? [String] == ["focusedKeys"])
        #expect(thenKind["const"] as? String == "expandedPanel")

        // 4. Real encoded 28-key keypad (shared target, 1-char & 128-char IDs) aligns with schema keys.
        let minID = "-"
        let maxID = "aZ0._:-" + String(repeating: "x", count: 121)
        #expect(maxID.utf8.count == 128)
        let bindings = MacHooFocusedKey.allCases.map { key -> MacHooFocusedKeyBinding in

            let target: String
            switch key {
            case .enter, .equals:
                target = maxID
            case .clear:
                target = minID
            default:
                target = "act.\(key.rawValue)_1:a-b"
            }
            return MacHooFocusedKeyBinding(key: key, actionID: target)

        }
        let buttons = Array(Set(bindings.map(\.actionID))).sorted().map {
            MacHooViewNode.button(id: $0, title: "Key")
        }
        let fullMessage = MacHooWireMessage(
            requestID: "req-full",
            sentAt: fixedDate,
            payload: .surfaceUpsert(
                SurfaceUpsertPayload(
                    pluginID: pluginID,
                    surfaceID: "keypad",
                    kind: .expandedPanel,
                    title: "Keypad",
                    node: .grid(columns: 4, children: buttons),
                    focusedKeys: MacHooFocusedKeys(bindings: bindings)
                )
            )
        )
        try fullMessage.validate()
        let encodedFull = try encodedJSONObject(fullMessage)
        let encodedPayload = try #require(encodedFull["payload"] as? [String: Any])
        #expect(Set(encodedPayload.keys).isSubset(of: Set(surfaceProps.keys)))
        let encodedKeys = try #require(encodedPayload["focusedKeys"] as? [[String: Any]])
        #expect(encodedKeys.count == 28)
        for entry in encodedKeys {

            #expect(Set(entry.keys) == Set(bindingProps.keys))
            let rawKey = try #require(entry["key"] as? String)
            #expect(schemaKeys.contains(rawKey))

        }
        let codec = MacHooWireCodec()
        #expect(try codec.decode(codec.encodeLine(fullMessage)) == fullMessage)

        // 5. Runtime wire decode rejects duplicate keys with distinct IDs, newline, NUL, U+212A, and extra fields.
        let baseFrame = MacHooWireMessage(
            requestID: "req-base",
            sentAt: fixedDate,
            payload: .surfaceUpsert(staticPanel(focusedKeys: singleKey))
        )
        let runtimeRejections: [Any] = [
            [["key": "enter", "actionID": "apply"], ["key": "enter", "actionID": "other"]],
            [["key": "enter", "actionID": "apply"], ["actionID": "apply", "key": "enter"]],
            [["key": "enter", "actionID": "apply\n"]],
            [["key": "enter", "actionID": "apply\u{0}"]],
            [["key": "enter", "actionID": "\u{212A}"]],
            [["key": "*", "actionID": "apply"]],
            [["key": "enter", "actionID": "apply", "modifiers": "command"]]
        ]
        for badFocused in runtimeRejections {

            let bytes = try mutatePayloadData(of: baseFrame) { $0["focusedKeys"] = badFocused }
            #expect(throws: MacHooError.self) {

                _ = try codec.decode(bytes)

            }

        }

        // Runtime validation rejects U+212A Kelvin sign spoofing ASCII "K" on a button target.
        let kelvinKeys: MacHooFocusedKeys = [.init(key: .enter, actionID: "K")]
        #expect(throws: MacHooError.self) {

            try kelvinKeys.validate(for: .expandedPanel, node: .button(id: "\u{212A}", title: "Kelvin"))

        }
        try kelvinKeys.validate(for: .expandedPanel, node: .button(id: "K", title: "Kelvin"))

        // Non-panel surface kinds fail validation when focusedKeys is present.
        for kind in MacHooSurfaceKind.allCases where kind != .expandedPanel {

            let bytes = try mutatePayloadData(of: baseFrame) { $0["kind"] = kind.rawValue }
            let decoded = try codec.decode(bytes)
            #expect(throws: MacHooError.self) { try decoded.validate() }

        }

    }

    // MARK: - Wire Version & Compatibility Tests

    @Test("Wire validation requires >= 1.8 for any focusedKeys even on static surfaces while preserving plain 1.7")
    func wire_validation_requires_1_8_for_focused_keys_and_preserves_plain_1_7() throws {

        let staticFocused = staticPanel(focusedKeys: singleKey)
        try staticFocused.validate()
        #expect(try staticFocused.node.bindingPermissions().isEmpty)

        // Every 1.0 through 1.7 protocol version (including 1.7.9) rejects static focusedKeys.
        let olderVersions = [
            MacHooProtocolVersion(major: 1, minor: 0, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 1, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 2, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 3, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 4, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 5, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 6, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 7, patch: 0),
            MacHooProtocolVersion(major: 1, minor: 7, patch: 9)
        ]
        for version in olderVersions {

            let frame = MacHooWireMessage(
                protocolVersion: version,
                requestID: "req-old-\(version)",
                sentAt: fixedDate,
                payload: .surfaceUpsert(staticFocused)
            )
            do {

                try frame.validate()
                Issue.record("Expected focusedKeys on static surface to fail wire validation at \(version)")

            } catch let error {

                if case .invalidWirePayload = error {

                    // Expected wire payload validation failure distinct from unsupportedProtocolVersion.

                } else {

                    Issue.record("Expected invalidWirePayload at \(version), got \(error)")

                }

            }

        }

        // Wire 1.8.0 and 1.8.x accept static focusedKeys surfaces.
        for version in [MacHooProtocolVersion.current, MacHooProtocolVersion(major: 1, minor: 8, patch: 1)] {

            let frame = MacHooWireMessage(
                protocolVersion: version,
                requestID: "req-cur-\(version)",
                sentAt: fixedDate,
                payload: .surfaceUpsert(staticFocused)
            )
            try frame.validate()

        }

        // Bound surface with focusedKeys also fails at 1.7 and passes at 1.8.
        let tintedButton = MacHooViewNode.button(id: "apply", title: "Apply")
            .tint(when: .charging, active: .positive)
        let boundFocused = SurfaceUpsertPayload(
            pluginID: pluginID,
            surfaceID: "bound-pad",
            kind: .expandedPanel,
            title: "Bound",
            node: tintedButton,
            focusedKeys: singleKey
        )
        #expect(throws: MacHooError.self) {

            try MacHooWireMessage(
                protocolVersion: legacy,
                requestID: "req-bound-17",
                sentAt: fixedDate,
                payload: .surfaceUpsert(boundFocused)
            ).validate()

        }
        try MacHooWireMessage(
            protocolVersion: .current,
            requestID: "req-bound-18",
            sentAt: fixedDate,
            payload: .surfaceUpsert(boundFocused)
        ).validate()

        // Plain 1.7 surface.upsert (without focusedKeys or bindings) and static surface.patch stay valid.
        for kind in [MacHooSurfaceKind.expandedPanel, .settingsForm] {

            let plain17 = MacHooWireMessage(
                protocolVersion: legacy,
                requestID: "req-plain17-\(kind.rawValue)",
                sentAt: fixedDate,
                payload: .surfaceUpsert(staticPanel(kind: kind, focusedKeys: nil))
            )
            try plain17.validate()
            let encoded = try MacHooWireCodec().encode(plain17)
            let jsonText = try #require(String(data: encoded, encoding: .utf8))
            #expect(!jsonText.contains("focusedKeys"))

        }

        let staticPatch17 = MacHooWireMessage(
            protocolVersion: legacy,
            requestID: "req-patch-static-17",
            sentAt: fixedDate,
            payload: .surfacePatch(.init(
                pluginID: pluginID,
                surfaceID: "pad",
                kind: .expandedPanel,
                patches: [.init(targetNodeID: "slot", replacement: .button(id: "apply", title: "Save"))]
            ))
        )
        try staticPatch17.validate()

        let boundPatch17 = MacHooWireMessage(
            protocolVersion: legacy,
            requestID: "req-patch-bound-17",
            sentAt: fixedDate,
            payload: .surfacePatch(.init(
                pluginID: pluginID,
                surfaceID: "pad",
                kind: .expandedPanel,
                patches: [.init(targetNodeID: "slot", replacement: tintedButton)]
            ))
        )
        #expect(throws: MacHooError.self) { try boundPatch17.validate() }

        // Old 1.7.0 host rejects a 1.8.0 focusedKeys envelope with unsupportedProtocolVersion.
        let encoded18 = try MacHooWireCodec().encodeLine(
            MacHooWireMessage(
                protocolVersion: .current,
                requestID: "req-18-to-17",
                sentAt: fixedDate,
                payload: .surfaceUpsert(staticFocused)
            )
        )
        #expect(
            throws: MacHooError.unsupportedProtocolVersion(received: .current, supported: legacy)
        ) {

            _ = try MacHooWireCodec(hostVersion: legacy).decode(encoded18)

        }

        // Legacy payload reader ignoring optional fields still decodes the original pointer button.
        struct LegacySurfaceReader: Decodable {

            let kind: MacHooSurfaceKind
            let node: MacHooViewNode

        }
        let payloadData = try JSONEncoder().encode(staticFocused)
        let decodedLegacy = try JSONDecoder().decode(LegacySurfaceReader.self, from: payloadData)
        #expect(decodedLegacy.kind == .expandedPanel)
        #expect(decodedLegacy.node == staticFocused.node)

    }

    @Test("IPC server keeps 1.7 wire rejection, negotiated version mismatch, permission denial, and patch validation distinct")
    @MainActor
    func transport_keeps_wire_version_permission_and_patch_checks_distinct() async throws {

        let root = URL.temporaryDirectory.appending(path: "fk-\(UUID().uuidString.prefix(8))")
        let server = MacHooIPCServer(socketURL: root.appending(path: "s"))
        try server.start()
        defer {

            server.stop()
            try? FileManager.default.removeItem(at: root)

        }

        // Phase 1: Legacy 1.7.0 session on a 1.8.0 host.
        do {

            server.resolvePermissions = { _ in [.ipc, .expandedPanel] }
            let client = MacHooIPCClient(socketURL: server.socketURL, protocolVersion: legacy)
            try client.connect()
            defer { client.disconnect() }

            let hello = HandshakePayload(
                pluginID: pluginID,
                clientName: "LegacyClient",
                clientVersion: "1.0.0",
                requestedPermissions: [.ipc, .expandedPanel],
                additionalEvents: [.permissionsChanged]
            )
            let helloReply = try await client.sendRequest(
                .init(protocolVersion: legacy, payload: .handshake(hello)),
                timeoutSeconds: 2
            )
            guard case .ack(let ack) = helloReply.payload, ack.accepted else {

                Issue.record("Legacy 1.7.0 handshake failed.")
                return

            }
            #expect(helloReply.protocolVersion == legacy)

            // Plain 1.7.0 static surface and static patch succeed.
            let plain = staticPanel(buttonTitle: "Apply", focusedKeys: nil)
            let plainReply = try await client.sendRequest(
                .init(protocolVersion: legacy, payload: .surfaceUpsert(plain)),
                timeoutSeconds: 2
            )
            guard case .ack(let plainAck) = plainReply.payload, plainAck.accepted else {

                Issue.record("Plain 1.7.0 static surface should be accepted.")
                return

            }
            #expect(server.activeSurfaces == [plain])

            let plainPatch = SurfacePatchPayload(
                pluginID: pluginID,
                surfaceID: "pad",
                kind: .expandedPanel,
                patches: [.init(targetNodeID: "slot", replacement: .button(id: "apply", title: "Saved"))]
            )
            let patchReply = try await client.sendRequest(
                .init(protocolVersion: legacy, payload: .surfacePatch(plainPatch)),
                timeoutSeconds: 2
            )
            guard case .ack(let patchAck) = patchReply.payload, patchAck.accepted else {

                Issue.record("Plain 1.7.0 static patch should be accepted.")
                return

            }
            let expectedPatched = staticPanel(buttonTitle: "Saved", focusedKeys: nil)
            #expect(server.activeSurfaces == [expectedPatched])

            // 1.7.0 frame with focusedKeys (static button, even with expandedPanel granted) fails
            // wire validation with .invalidPayload (NOT .unauthorizedCapability or .unsupportedVersion).
            let focused17Reply = try await client.sendRequest(
                .init(protocolVersion: legacy, payload: .surfaceUpsert(staticPanel(focusedKeys: singleKey))),
                timeoutSeconds: 2
            )
            #expect(focused17Reply.protocolVersion == legacy)
            guard case .error(let wireError) = focused17Reply.payload else {

                Issue.record("Expected invalidPayload for 1.7.0 focusedKeys surface.")
                return

            }
            #expect(wireError.code == .invalidPayload)
            #expect(server.activeSurfaces == [expectedPatched])

            // Sending a 1.8.0 frame over the 1.7.0-negotiated session fails with .unsupportedVersion
            // (negotiated session version check stays distinct from wire payload validation).
            let mismatchReply = try await client.sendRequest(
                .init(protocolVersion: .current, payload: .surfaceUpsert(staticPanel(focusedKeys: singleKey))),
                timeoutSeconds: 2
            )
            #expect(mismatchReply.protocolVersion == legacy)
            guard case .error(let versionError) = mismatchReply.payload else {

                Issue.record("Expected unsupportedVersion for 1.8.0 frame on 1.7.0 session.")
                return

            }
            #expect(versionError.code == .unsupportedVersion)
            #expect(server.activeSurfaces == [expectedPatched])

        }

        // Phase 2: Modern 1.8.0 session verifying distinct permission vs patch errors.
        do {

            server.resolvePermissions = nil
            let client = MacHooIPCClient(socketURL: server.socketURL, protocolVersion: .current)
            try client.connect()
            defer { client.disconnect() }

            let hello = HandshakePayload(
                pluginID: pluginID,
                clientName: "ModernClient",
                clientVersion: "1.0.0",
                requestedPermissions: [.ipc, .expandedPanel],
                additionalEvents: [.permissionsChanged]
            )
            let helloReply = try await client.sendRequest(.init(payload: .handshake(hello)), timeoutSeconds: 2)
            guard case .ack(let ack) = helloReply.payload, ack.accepted else {

                Issue.record("Modern 1.8.0 handshake failed.")
                return

            }

            // Without expandedPanel grant, a valid 1.8.0 focusedKeys surface fails with .unauthorizedCapability.
            let focused = staticPanel(buttonTitle: "Apply", focusedKeys: singleKey)
            let deniedReply = try await client.sendRequest(.init(payload: .surfaceUpsert(focused)), timeoutSeconds: 2)
            guard case .error(let permError) = deniedReply.payload else {

                Issue.record("Expected unauthorizedCapability before expandedPanel grant.")
                return

            }
            #expect(permError.code == .unauthorizedCapability)

            // After granting expandedPanel, publication succeeds.
            try #require(server.setGrantedPermissions([.ipc, .expandedPanel], for: pluginID))
            let grantedReply = try await client.sendRequest(.init(payload: .surfaceUpsert(focused)), timeoutSeconds: 2)
            guard case .ack(let grantedAck) = grantedReply.payload, grantedAck.accepted else {

                Issue.record("Expected acceptance after expandedPanel grant.")
                return

            }
            #expect(server.activeSurfaces == [focused])

            // Valid 1.8.0 patch preserving an eligible button succeeds and keeps focusedKeys.
            let okPatch = SurfacePatchPayload(
                pluginID: pluginID,
                surfaceID: "pad",
                kind: .expandedPanel,
                patches: [.init(targetNodeID: "slot", replacement: .button(id: "apply", title: "Run"))]
            )
            let okPatchReply = try await client.sendRequest(.init(payload: .surfacePatch(okPatch)), timeoutSeconds: 2)
            guard case .ack(let okAck) = okPatchReply.payload, okAck.accepted else {

                Issue.record("Expected eligible focusedKeys patch to succeed.")
                return

            }
            let afterOkPatch = staticPanel(buttonTitle: "Run", focusedKeys: singleKey)
            #expect(server.activeSurfaces == [afterOkPatch])

            // Patch introducing a textField fails semantic patch validation with .invalidPayload,
            // leaving the prior surface intact.
            let badTargetPatch = SurfacePatchPayload(
                pluginID: pluginID,
                surfaceID: "pad",
                kind: .expandedPanel,
                patches: [.init(
                    targetNodeID: "slot",
                    replacement: .vstack(children: [
                        .button(id: "apply", title: "Run"),
                        .textField(key: "q", placeholder: "", value: "", submitActionID: "search")
                    ])
                )]
            )
            let badTargetReply = try await client.sendRequest(
                .init(payload: .surfacePatch(badTargetPatch)),
                timeoutSeconds: 2
            )
            guard case .error(let patchSemanticError) = badTargetReply.payload else {

                Issue.record("Expected invalidPayload when patch adds text entry to a focusedKeys panel.")
                return

            }
            #expect(patchSemanticError.code == .invalidPayload)
            #expect(server.activeSurfaces == [afterOkPatch])

            // Patch keeping the button eligible (via style-only .tint) but requiring ungranted .mediaRead
            // fails authorization with .unauthorizedCapability, distinct from patch semantic .invalidPayload.
            let ungrantedBindingPatch = SurfacePatchPayload(
                pluginID: pluginID,
                surfaceID: "pad",
                kind: .expandedPanel,
                patches: [.init(
                    targetNodeID: "slot",
                    replacement: MacHooViewNode.button(id: "apply", title: "Run")
                        .tint(when: .playing, active: .positive)
                )]
            )
            let ungrantedPatchReply = try await client.sendRequest(
                .init(payload: .surfacePatch(ungrantedBindingPatch)),
                timeoutSeconds: 2
            )
            guard case .error(let patchPermError) = ungrantedPatchReply.payload else {

                Issue.record("Expected unauthorizedCapability for patch requiring ungranted mediaRead.")
                return

            }
            #expect(patchPermError.code == .unauthorizedCapability)
            #expect(server.activeSurfaces == [afterOkPatch])

        }

    }

}
