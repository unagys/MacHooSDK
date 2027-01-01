import Foundation
import Testing
import MacHooUI
import MacHooSDK
import MacHooSDKTesting
import MacHooSimulator

@Suite("MacHooSDK v2.1 Complete Parity: Correlated RPCs, Wire Error Codes, Universal UI Nodes & Mock Testing")
struct MacHooSDKV21CompleteTests {

    @Test("Validates and patches all 8 new MacHooUI v2.1 nodes and rejects unsafe link schemes or bounds")
    func testMacHooUIV21NodesValidationAndPatching() throws {

        let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let tree = MacHooVStack(spacing: 10) {
            MacHooHoverOverlay(scrimOpacity: 0.4, transition: .smooth) {
                MacHooMediaArtwork(imageData: samplePNG, motionReference: "host://motion/track-1", size: 216, cornerRadius: 12)
            } overlay: {
                MacHooHStack {
                    MacHooButton(id: "play", title: "Play", symbolName: "play.fill", role: .primary)
                    MacHooButton(id: "next", title: "Next", symbolName: "forward.fill")
                }
            }
            .keyed("artwork-box")

            MacHooMediaProgress(
                clockAnchor: Date(timeIntervalSince1970: 1_750_000_000),
                elapsedAtAnchor: 42,
                duration: 214,
                playbackRate: 1.0,
                isPlaying: true,
                seekActionID: "media.seek",
                color: .accent
            )
            .keyed("timeline")

            MacHooStyled(minWidth: 160, maxWidth: 360, opacity: 0.92, cornerRadius: 14, background: .secondary, border: .accent, borderWidth: 1, clipped: true) {
                MacHooLink("Open Docs", url: "https://example.com/docs", symbolName: "book")
            }
            .contextMenu([
                MacHooMenuItem(id: "copy", title: "Copy Link", symbolName: "doc.on.doc", actionID: "ctx.copy"),
                MacHooMenuItem(id: "remove", title: "Remove", symbolName: "trash", role: .destructive, actionID: "ctx.remove")
            ])

            MacHooColorPicker(key: "tint", title: "Tint", hexValue: "#0A84FF", actionID: "pick.color")
            MacHooDatePicker(
                key: "alarm",
                title: "Alarm",
                date: Date(timeIntervalSince1970: 1_750_000_000),
                components: .time,
                actionID: "pick.time"
            )
        }

        try tree.validateTree()

        // Atomic keyed patch inside hoverOverlay & timeline preserves identity and validates post-patch.
        let patched = try tree.applying(patches: [
            MacHooNodePatch(
                targetNodeID: "timeline",
                replacement: MacHooMediaProgress(
                    clockAnchor: Date(timeIntervalSince1970: 1_750_000_010),
                    elapsedAtAnchor: 52,
                    duration: 214,
                    isPlaying: false,
                    seekActionID: "media.seek"
                )
            )
        ])
        try patched.validateTree()

        // Unsafe URL schemes (`file:`, `javascript:`) MUST fail validation.
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooLink("Bad", url: "file:///etc/passwd").validateTree()
        }
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooLink("XSS", url: "javascript:alert(1)").validateTree()
        }
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooColorPicker(key: "c", title: "Color", hexValue: "not-hex", actionID: "a").validateTree()
        }
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooText("x").contextMenu([]).validateTree()
        }

        // Round-trip Codable serialization matches wire codec cleanly.
        let encoded = try JSONEncoder().encode(patched)
        let decoded = try JSONDecoder().decode(MacHooViewNode.self, from: encoded)
        #expect(decoded == patched)

    }

    @Test("WireErrorCode decodes rateLimited, unauthorizedCapability, timeout, and unknown forward-compat codes")
    func testWireErrorCodeForwardCompatibility() throws {

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for (raw, expected) in [
            ("rateLimited", WireErrorCode.rateLimited),
            ("unauthorizedCapability", WireErrorCode.unauthorizedCapability),
            ("timeout", WireErrorCode.timeout),
            ("futureHostError2099", WireErrorCode.unknown),
        ] {

            let json = """
            {"protocolVersion":"1.6.0","requestID":"r1","sentAt":"2026-12-31T00:00:00Z","type":"error","payload":{"inReplyTo":"req-1","code":"\(raw)","message":"detail"}}
            """
            let msg = try decoder.decode(MacHooWireMessage.self, from: Data(json.utf8))
            guard case .error(let err) = msg.payload else {

                Issue.record("Expected error payload for '\(raw)'")
                return

            }
            #expect(err.code == expected)

        }

    }

    @Test("MacHooOutOfProcessRunner bridges ALL v2.0 & v2.1 request-response capability RPCs over live AF_UNIX")
    @MainActor
    func testOutOfProcessRunnerFullCorrelatedRPCs() async throws {

        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "mh-v21-rpc-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketURL = tempDir.appending(path: "host.sock")
        let server    = MacHooIPCServer(socketURL: socketURL)
        defer { server.stop() }

        var secretsStore: [String: String] = [:]
        var openedURLs: [String]           = []
        var openedApps: [String]           = []
        var postedTitles: [String]         = []
        var soundCues: [String]            = []

        server.onCapabilityRequestWithResponse = { [weak server] requestID, req in
            switch req.capabilityAction {
            case "secrets.set":
                secretsStore[req.arguments["key"] ?? ""] = req.arguments["value"] ?? ""
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "secrets.get":
                struct Reply: Encodable { let value: String? }
                return try CapabilityResponsePayload.encode(
                    inReplyTo: requestID,
                    pluginID: req.pluginID,
                    value: Reply(value: secretsStore[req.arguments["key"] ?? ""])
                )

            case "secrets.delete":
                secretsStore.removeValue(forKey: req.arguments["key"] ?? "")
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "oauth.authorize":
                let provider = req.arguments["providerID"] ?? "github"
                return try CapabilityResponsePayload.encode(
                    inReplyTo: requestID,
                    pluginID: req.pluginID,
                    value: OAuthTokenStatus(providerID: provider, isAuthorized: true, grantedScopes: ["repo"])
                )

            case "oauth.status":
                let provider = req.arguments["providerID"] ?? "github"
                return try CapabilityResponsePayload.encode(
                    inReplyTo: requestID,
                    pluginID: req.pluginID,
                    value: OAuthTokenStatus(providerID: provider, isAuthorized: true, grantedScopes: ["repo"])
                )

            case "oauth.revoke":
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "window.active":
                return try CapabilityResponsePayload.encode(
                    inReplyTo: requestID,
                    pluginID: req.pluginID,
                    value: WindowFrameSnapshot(
                        ownerBundleID: "com.apple.Safari",
                        x: 100,
                        y: 120,
                        width: 1200,
                        height: 800,
                        displayID: "main"
                    )
                )

            case "fileDialog.pick":
                return try CapabilityResponsePayload.encode(
                    inReplyTo: requestID,
                    pluginID: req.pluginID,
                    value: FileDialogResult(cancelled: false, leaseToken: "lease-123", selectedPaths: ["/tmp/demo.png"])
                )

            case "ai.assist":
                return try CapabilityResponsePayload.encode(
                    inReplyTo: requestID,
                    pluginID: req.pluginID,
                    value: AIAssistResponse(outputText: "Summary: ok", isOnDevice: true)
                )

            case "notification.post":
                postedTitles.append(req.arguments["title"] ?? "")
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "system.openURL":
                openedURLs.append(req.arguments["url"] ?? "")
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "system.openApp":
                openedApps.append(req.arguments["bundleID"] ?? "")
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "audioCue.play":
                soundCues.append(req.arguments["cue"] ?? "")
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "media.command":
                let corrID = req.arguments["requestID"] ?? requestID
                let cmd    = req.arguments["command"] ?? ""
                Task { @MainActor in
                    let result = MediaCommandResult(
                        requestID: corrID,
                        status: cmd == "seek" ? .confirmed : .staleTrack,
                        activeTrackID: "track-42"
                    )
                    if let ev = try? HostEventPayload.encode(kind: .mediaCommandResult, value: result, targetPluginID: req.pluginID) {
                        server?.broadcastEvent(ev)
                    }
                }
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            case "extensionIntent.invoke":
                let invID  = req.arguments["invocationID"] ?? requestID
                let target = req.arguments["targetPluginID"] ?? ""
                let intent = req.arguments["intentID"] ?? ""
                Task { @MainActor in
                    let res = ExtensionIntentResult(
                        invocationID: invID,
                        pluginID: target,
                        intentID: intent,
                        isError: false,
                        outputJSON: #"{"compressed":true}"#
                    )
                    if let ev = try? HostEventPayload.encode(kind: .extensionIntentResult, value: res, targetPluginID: req.pluginID) {
                        server?.broadcastEvent(ev)
                    }
                }
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: req.pluginID, accepted: true)

            default:
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: req.pluginID,
                    accepted: false,
                    errorCode: .notFound,
                    errorMessage: "Unknown action"
                )
            }
        }

        try server.start()

        final class DummyRPCPlugin: MacHooPlugin {
            let manifest = PluginManifest(
                id: "dev.machoo.test.rpc-v21",
                name: "RPC Probe",
                version: "1.0.0",
                summary: "Exercises every correlated IPC capability RPC.",
                requiredPermissions: [
                    .ipc, .mediaControl, .secrets, .oauth, .windowControl, .fileDialog,
                    .aiAssist, .extensionIntents, .notifications, .openURL, .audioCue
                ]
            )
            var capturedContext: (any MacHooHostContext)?
            func activate(in context: any MacHooHostContext) async throws {
                capturedContext = context
            }
        }

        let plugin = DummyRPCPlugin()
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socketURL)
        try await runner.start()
        defer { Task { @MainActor in await runner.stop() } }

        let caps = try #require(plugin.capturedContext?.capabilities)

        // 1. Secrets round-trip.
        try await caps.secrets.writeSecret("tok-secret-99", forKey: "api-key")
        let readBack = try await caps.secrets.readSecret(forKey: "api-key")
        #expect(readBack == "tok-secret-99")
        try await caps.secrets.deleteSecret(forKey: "api-key")
        #expect((try await caps.secrets.readSecret(forKey: "api-key")) == nil)

        // 2. OAuth2 PKCE authorize / status / revoke.
        let authStatus = try await caps.oauth.authorize(
            OAuthTokenRequest(
                providerID: "github",
                authorizationURL: "https://github.com/login/oauth/authorize",
                tokenURL: "https://github.com/login/oauth/access_token",
                clientID: "cid-1",
                scopes: ["repo"],
                callbackScheme: "machoo"
            )
        )
        #expect(authStatus.isAuthorized)
        #expect((try await caps.oauth.tokenStatus(for: "github")).grantedScopes == ["repo"])
        try await caps.oauth.revoke(providerID: "github")

        // 3. WindowControl active window query.
        let win = try await caps.windowControl.activeWindowFrame()
        #expect(win?.ownerBundleID == "com.apple.Safari")
        #expect(win?.width == 1200)

        // 4. Scoped File Dialog picker.
        let picked = try await caps.fileDialog.presentFileDialog(FileDialogRequest(prompt: "Pick Image"))
        #expect(!picked.cancelled)
        #expect(picked.leaseToken == "lease-123")
        #expect(picked.selectedPaths == ["/tmp/demo.png"])

        // 5. On-device AI Assist.
        let aiReply = try await caps.aiAssist.run(AIAssistRequest(task: .summarize, inputText: "Long note text"))
        #expect(aiReply.isOnDevice)
        #expect(aiReply.outputText == "Summary: ok")

        // 6. Media v2 correlated confirmed readback.
        let mediaRes = try await caps.media.sendCommand(
            MediaCommandRequest(expectedTrackID: "track-42", action: .seek(positionSeconds: 88))
        )
        #expect(mediaRes.status == .confirmed)
        #expect(mediaRes.activeTrackID == "track-42")

        // 7. Inter-extension intent correlated invocation.
        let intentRes = try await caps.extensionIntents.invokeIntent(
            ExtensionIntentInvocation(
                targetPluginID: "dev.machoo.feature.compressor",
                intentID: "compress",
                payloadJSON: #"{"quality":80}"#
            )
        )
        #expect(!intentRes.isError)
        #expect(intentRes.outputJSON == #"{"compressed":true}"#)

        // 8. Local notification, openURL, openApplication, and sound cue.
        try await caps.notifications.postNotification(
            LocalNotificationRequest(title: "Timer Done", body: "Take a break", soundCue: .timerComplete)
        )
        try await caps.system.openURL(URL(string: "https://example.com")!)
        // The cue is one-way. The next correlated reply on this socket fences its delivery.
        caps.haptics.playSoundCue(.timerComplete)
        try await caps.system.openApplication(bundleID: "com.apple.Calendar")

        #expect(postedTitles == ["Timer Done"])
        #expect(openedURLs == ["https://example.com"])
        #expect(openedApps == ["com.apple.Calendar"])
        #expect(soundCues == ["timerComplete"])

    }

    @Test("MockHostCapabilities records and simulates all v2.0 & v2.1 capabilities cleanly")
    @MainActor
    func testMockHostCapabilitiesV21Coverage() async throws {

        let mock = MockHostCapabilities()
        mock.stubActiveWindowFrame = WindowFrameSnapshot(
            ownerBundleID: "com.apple.Notes",
            x: 0, y: 0, width: 800, height: 600, displayID: "d1"
        )
        mock.stubFileDialogResult = FileDialogResult(cancelled: false, leaseToken: "tok", selectedPaths: ["/tmp/a.txt"])
        mock.stubAIAssistResponse = AIAssistResponse(outputText: "Work", isOnDevice: true)

        let oauth = try await mock.oauth.authorize(
            OAuthTokenRequest(
                providerID: "linear",
                authorizationURL: "https://linear.app/oauth/authorize",
                tokenURL: "https://api.linear.app/oauth/token",
                clientID: "c1",
                scopes: ["read"],
                callbackScheme: "machoo"
            )
        )
        #expect(oauth.isAuthorized)
        #expect(mock.oauthAuthorizeRequests.count == 1)
        #expect((try await mock.windowControl.activeWindowFrame())?.ownerBundleID == "com.apple.Notes")
        #expect((try await mock.fileDialog.presentFileDialog(FileDialogRequest())).leaseToken == "tok")
        #expect((try await mock.aiAssist.run(AIAssistRequest(task: .classify, inputText: "Sprint review", labels: ["Work", "Personal"]))).outputText == "Work")

        try await mock.notifications.postNotification(LocalNotificationRequest(title: "Ping"))
        try await mock.system.openURL(URL(string: "https://example.org")!)
        try await mock.system.openApplication(bundleID: "com.apple.Mail")
        mock.haptics.playSoundCue(.success)

        #expect(mock.postedNotifications.count == 1)
        #expect(mock.openedURLs.count == 1)
        #expect(mock.openedAppBundleIDs == ["com.apple.Mail"])
        #expect(mock.playedSoundCues == [.success])

        var gotLyrics = false
        var gotHotkey = false
        var gotDevices = false
        var gotIntent = false
        let c1 = mock.media.onLyricsChanged.connect { if $0?.hasRomanization == true { gotLyrics = true } }
        let c2 = mock.hotkeys.onHotkeyTriggered.connect { if $0.hotkeyID == "hk-1" { gotHotkey = true } }
        let c3 = mock.devices.onDevicesChanged.connect { if $0.count == 1 { gotDevices = true } }
        let c4 = mock.extensionIntents.onIntentInvoked.connect { if $0.intentID == "run" { gotIntent = true } }
        defer { _ = (c1, c2, c3, c4) }

        mock.simulateMediaLyrics(MediaLyricsSnapshot(trackID: "t1", lines: [], hasRomanization: true))
        mock.simulateHotkeyTriggered(HotkeyTriggeredEvent(hotkeyID: "hk-1"))
        mock.simulateConnectedDevices([ConnectedDeviceSnapshot(id: "d1", name: "Pods", kind: "headphones", batteryPercentage: 90)])
        mock.simulateExtensionIntent(ExtensionIntentInvocation(targetPluginID: "dev.machoo.a", intentID: "run"))

        #expect(gotLyrics)
        #expect(gotHotkey)
        #expect(gotDevices)
        #expect(gotIntent)

    }

}
