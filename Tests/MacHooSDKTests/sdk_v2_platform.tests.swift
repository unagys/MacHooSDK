import Foundation
import SwiftUI
import Testing
@testable import MacHooUI
@testable import MacHooSDK
@testable import MacHooSDKTesting

// MARK: - MacHooSDK v2.0 Full Platform Suite

@Suite("MacHooSDK v1.2-v2.0 Full Platform: Surfaces, Power Capabilities, Sandbox, Watchdog, CRL, Localization & Stateful IPC")
struct MacHooSDKV2PlatformTests {

    // MARK: - Localization, Timed Lyrics & Floating Policies

    @Test("Validates timedLyrics, animated transitions, localizedText, floatingPolicy, and handoffPolicy")
    func validatesV2NodesLocalizationAndFloatingPolicies() throws {

        let lyrics = MacHooTimedLyrics(
            lines: [
                MacHooTimedLyricLine(
                    id: "line-1",
                    startSeconds: 1.0,
                    endSeconds: 4.5,
                    text: "Hello world",
                    romanization: "he-lo",
                    words: [
                        MacHooTimedLyricWord(text: "Hello", startSeconds: 1.0, endSeconds: 2.0),
                        MacHooTimedLyricWord(text: "world", startSeconds: 2.1, endSeconds: 4.5)
                    ]
                )
            ],
            elapsedAtAnchor: 1.2,
            playbackRate: 1.0,
            isPlaying: true,
            showRomanization: true,
            accent: .accent
        )
        let localized = MacHooLocalizedTextNode(
            "Now Playing",
            translations: ["id": "Sedang Diputar", "ko": "재생 중"]
        )
        let tree = MacHooVStack {
            localized.keyed("heading").transition(.crossfade)
            lyrics.keyed("lyrics")
        }

        let floatingPolicy = MacHooFloatingSurfacePolicy(
            isDraggable: true,
            supportedSizePresets: [.compact, .medium, .large],
            activeSizePreset: .medium,
            allowsEdgeStash: true,
            stashSide: .none,
            preservesPositionOnUpdate: true,
            hitTestVisibleCardOnly: true,
            anchorDialogsToVisualCard: true
        )
        let handoffPolicy = MacHooSurfaceHandoffPolicy(
            domain: "floatingMediaPlayer",
            preserveAuxiliaryHostSurfaces: true
        )
        let upsert = SurfaceUpsertPayload(
            pluginID: "dev.machoo.test.player",
            surfaceID: "mini-player",
            kind: .pinnedMiniWidget,
            title: "Player",
            node: tree,
            floatingPolicy: floatingPolicy,
            handoffPolicy: handoffPolicy
        )
        try upsert.validate()

        let data    = try JSONEncoder().encode(upsert)
        let decoded = try JSONDecoder().decode(SurfaceUpsertPayload.self, from: data)
        #expect(decoded == upsert)

        // Localization BCP-47 fallback chain resolution (`id-ID` -> `id`, `fr-CA` -> `en` default).
        let table = MacHooLocalizationTable(
            fallbackLocale: "en",
            tablesByLocale: [
                "en": ["title": "Settings"],
                "id": ["title": "Pengaturan"]
            ]
        )
        #expect(table.resolve(key: "title", for: "id_ID") == "Pengaturan")
        #expect(table.resolve(key: "title", for: "fr-CA") == "Settings")
        #expect(MacHooLocalizedText("Play", translations: ["id": "Putar"]).resolve(for: "id-ID") == "Putar")
        #expect(MacHooLocalizedText("Play", translations: ["id": "Putar"]).resolve(for: "de-DE") == "Play")

        // Rejects invalid timedLyrics ordering (`endSeconds < startSeconds`).
        let invalidLyrics = MacHooViewNode.timedLyrics(
            lines: [MacHooTimedLyricLine(id: "bad", startSeconds: 5.0, endSeconds: 2.0, text: "oops")],
            clockAnchorEpoch: 1000,
            elapsedAtAnchor: 0
        )
        #expect(throws: MacHooUIValidationError.self) { try invalidLyrics.validateTree() }

    }

    // MARK: - Media Control v2, Live Launcher & Power Capabilities

    @Test("Exercises Media v2 confirmed readback, staleTrack guard, Power Capabilities, and Declarative DX")
    @MainActor
    func exercisesMediaV2PowerCapabilitiesAndDeclarativeDX() async throws {

        let mock = MockHostCapabilities()
        mock.simulateMediaPlayback(
            MediaPlaybackSnapshot(
                isPlaying: true,
                title: "Starlight",
                artist: "Artist",
                duration: 240,
                elapsed: 42,
                trackID: "trk-100",
                clockAnchorEpoch: 1_700_000_000,
                playbackRate: 1.0,
                discontinuitySequence: 3,
                isLossless: true,
                isDolbyAtmos: false,
                repeatMode: .off,
                isShuffled: false,
                isFavorite: false,
                volume: 0.75
            )
        )

        // Matching trackID succeeds with confirmed readback.
        let ok = try await mock.media.sendCommand(
            MediaCommandRequest(requestID: "req-1", expectedTrackID: "trk-100", action: .setRepeatMode(.all))
        )
        #expect(ok.status == .confirmed)
        #expect(ok.requestID == "req-1")

        // Stale trackID is rejected without mutating the newer track.
        let stale = try await mock.media.sendCommand(
            MediaCommandRequest(requestID: "req-2", expectedTrackID: "trk-OLD", action: .setFavorite(true))
        )
        #expect(stale.status == .staleTrack)

        // Scoped Keychain Secrets, Global Hotkeys, Window Control, and Inter-Extension Intents.
        try await mock.secrets.writeSecret("ghp_dummy_token", forKey: "github.pat")
        #expect(try await mock.secrets.readSecret(forKey: "github.pat") == "ghp_dummy_token")
        try await mock.secrets.deleteSecret(forKey: "github.pat")
        #expect(try await mock.secrets.readSecret(forKey: "github.pat") == nil)

        try await mock.hotkeys.registerHotkey(
            HotkeyBinding(id: "toggle", title: "Toggle Panel", key: "k", modifiers: ["command", "shift"])
        )
        #expect(mock.registeredHotkeys.count == 1)
        try await mock.windowControl.performSnap(.leftHalf)
        #expect(mock.performedWindowSnaps == [.leftHalf])

        let intentRes = try await mock.extensionIntents.invokeIntent(
            ExtensionIntentInvocation(
                targetPluginID: "dev.machoo.test.compressor",
                intentID: "compress.image",
                payloadJSON: #"{"quality":80}"#
            )
        )
        #expect(!intentRes.isError)
        #expect(mock.invokedExtensionIntents.count == 1)

        // Dynamic live Launcher results with previewNode.
        let launcherPayload = LauncherQueryResultPayload(
            pluginID: "dev.machoo.test.search",
            queryID: "q-1",
            results: [
                LauncherDynamicResult(
                    id: "r1",
                    title: "PR #802",
                    actionID: "open.pr",
                    previewNode: MacHooText("Merged cleanly")
                )
            ]
        )
        try await mock.surfaces.submitLauncherResults(launcherPayload)
        #expect(mock.submittedLauncherResults.count == 1)

        // Zero-dependency @MacHooSetting + MacHooDeclarativePlugin routing.
        final class DemoDeclarativePlugin: MacHooDeclarativePlugin {

            let manifest = PluginManifest(
                id: "dev.machoo.test.declarative",
                name: "Declarative",
                version: "1.0.0",
                summary: "Tests zero-dependency declarative ergonomics.",
                activationPolicy: .onDemand(triggers: [.launcherQuery, .hotkey], idleTimeoutSeconds: 45)
            )
            @MacHooSetting(key: "refreshInterval", title: "Refresh Interval")
            var refreshInterval: Int = 30
            var handledPing = false

            var actionRoutes: [MacHooActionRoute] {
                MacHooActionRoute("ping") { [weak self] _, _ in
                    self?.handledPing = true
                }
            }

            var declarativeMCPTools: [MacHooDeclarativeMCPTool] {
                MacHooDeclarativeMCPTool(
                    name: "demo_echo",
                    title: "Demo Echo",
                    description: "Echoes input."
                ) { event, _ in
                    MCPToolResultPayload(
                        pluginID: "dev.machoo.test.declarative",
                        invocationID: event.invocationID,
                        toolName: event.toolName,
                        contentText: "echo:\(event.argumentsJSON)"
                    )
                }
            }

            var capturedContext: (any MacHooHostContext)?

            func activate(in context: any MacHooHostContext) async throws {
                capturedContext = context
                $refreshInterval.bind(context.storage)
            }

        }

        let harness = PluginTestHarness()
        let demo    = DemoDeclarativePlugin()
        try demo.manifest.validate()
        try await harness.load(demo)
        demo.refreshInterval = 120
        let pluginStorage = harness.storageVault.storage(for: demo.manifest.id)
        #expect(try pluginStorage.value(forKey: "refreshInterval", as: Int.self) == 120)

        try await harness.send(actionID: "ping", to: demo.manifest.id)
        #expect(demo.handledPing)

        let context = try #require(demo.capturedContext)
        let mcpOut  = try await demo.dispatchDeclarativeMCPInvocation(
            MCPToolInvocationEvent(invocationID: "inv-1", toolName: "demo_echo", argumentsJSON: #"{"x":1}"#),
            in: context
        )
        #expect(mcpOut.contentText == #"echo:{"x":1}"#)

    }

    // MARK: - OS Seatbelt Sandbox, Resource Watchdog & Signed CRL

    @Test("Compiles strict Seatbelt SBPL profiles, evaluates watchdog budgets, and verifies Ed25519 CRL")
    func sandboxProfileWatchdogAndSignedCRL() throws {

        // Without `.network` permission, SBPL MUST deny outbound IP traffic and sensitive user dirs.
        let offlineProfile = try MacHooSandboxProfile.compile(
            for: MacHooSandboxRequest(
                pluginID: "dev.machoo.test.offline",
                grantedPermissions: [.ipc, .expandedPanel],
                bundleDirectoryPath: "/tmp/bundles/offline.machooext",
                dataDirectoryPath: "/tmp/data/offline",
                ipcSocketPath: "/tmp/host.sock",
                readOnlyLeasedPaths: ["/tmp/leased/sample.png"]
            )
        )
        #expect(!offlineProfile.allowsOutboundNetwork)
        #expect(offlineProfile.sbplSource.contains("(deny default)"))
        #expect(offlineProfile.sbplSource.contains("(deny network-outbound (remote ip))"))
        #expect(offlineProfile.sbplSource.contains("\\.ssh"))
        #expect(offlineProfile.sbplSource.contains("Keychains"))
        #expect(offlineProfile.sbplSource.contains("/tmp/leased/sample.png"))

        // With `.network` permission, remote TCP/UDP is explicitly enabled.
        let onlineProfile = try MacHooSandboxProfile.compile(
            for: MacHooSandboxRequest(
                pluginID: "dev.machoo.test.online",
                grantedPermissions: [.ipc, .network],
                bundleDirectoryPath: "/tmp/bundles/online.machooext",
                dataDirectoryPath: "/tmp/data/online",
                ipcSocketPath: "/tmp/host.sock"
            )
        )
        #expect(onlineProfile.allowsOutboundNetwork)
        #expect(onlineProfile.sbplSource.contains("(allow network-outbound (remote tcp) (remote udp))"))

        // Injection attempt via quote/newline in path MUST fail closed.
        #expect(throws: MacHooError.self) {
            _ = try MacHooSandboxProfile.compile(
                for: MacHooSandboxRequest(
                    pluginID: "dev.machoo.test.evil",
                    grantedPermissions: [.ipc],
                    bundleDirectoryPath: "/tmp/bad\")(allow default)",
                    dataDirectoryPath: "/tmp/data",
                    ipcSocketPath: "/tmp/host.sock"
                )
            )
        }

        // Resource budget watchdog verdicts.
        let policy = ResourceBudgetPolicy.default
        #expect(policy.evaluate(ExtensionTelemetrySnapshot(pluginID: "a.b", residentBytes: 8 * 1_024 * 1_024)) == .healthy)
        #expect(policy.evaluate(ExtensionTelemetrySnapshot(pluginID: "a.b", residentBytes: 18 * 1_024 * 1_024)) == .warning)
        #expect(policy.evaluate(ExtensionTelemetrySnapshot(pluginID: "a.b", ipcFramesPerSecond: 25)) == .throttle)
        #expect(policy.evaluate(ExtensionTelemetrySnapshot(pluginID: "a.b", residentBytes: 30 * 1_024 * 1_024)) == .hibernate)
        #expect(policy.evaluate(ExtensionTelemetrySnapshot(pluginID: "a.b", residentBytes: 99 * 1_024 * 1_024, isHibernated: true)) == .healthy)

        // Signed Ed25519 CRL verification, revocation lookup, tampering rejection, and anti-rollback.
        let rootKey = try ExtensionPublisherKeyPair.generate(keyID: "root-authority-2026")
        let crl = try ExtensionRevocationList.sign(
            sequence: 7,
            revokedKeys: [RevokedKeyEntry(keyID: "compromised-key", reason: "Leaked CI secret")],
            revokedPlugins: [RevokedPluginEntry(pluginID: "com.evil.plug", version: "1.0.0", reason: "Malware")],
            using: rootKey
        )
        try crl.verify(trustedAuthorityPublicKeys: [rootKey.keyID: rootKey.publicKeyBase64], minimumSequence: 5)
        #expect(crl.revocationReason(keyID: "compromised-key", pluginID: "com.ok.plug", version: "1.0.0") != nil)
        #expect(crl.revocationReason(keyID: "good-key", pluginID: "com.evil.plug", version: "1.0.0") != nil)
        #expect(crl.revocationReason(keyID: "good-key", pluginID: "com.evil.plug", version: "1.0.1") == nil)

        // Anti-rollback rejects older CRL sequence.
        #expect(throws: MacHooError.self) {
            try crl.verify(trustedAuthorityPublicKeys: [rootKey.keyID: rootKey.publicKeyBase64], minimumSequence: 8)
        }

        // Tampered CRL fails Ed25519 verification.
        let tampered = ExtensionRevocationList(
            sequence: 7,
            issuedAt: crl.issuedAt,
            authorityKeyID: crl.authorityKeyID,
            revokedKeys: [],
            revokedPlugins: [],
            ed25519Signature: crl.ed25519Signature
        )
        #expect(throws: MacHooError.self) {
            try tampered.verify(trustedAuthorityPublicKeys: [rootKey.keyID: rootKey.publicKeyBase64])
        }

    }

    // MARK: - Stateful Hot-Reload Over Live Unix Socket & Camera Collision Assertion

    @Test("Round-trips wire reload.saveState -> reconnect -> reload.restoreState and enforces M6 camera clearance")
    @MainActor
    func statefulWireReloadAndCameraCollisionGate() async throws {

        let socketDir = URL(fileURLWithPath: "/tmp/mh-v2-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: socketDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: socketDir) }

        let socketURL = socketDir.appending(path: "host.sock")
        let server    = MacHooIPCServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let client1 = MacHooIPCClient(socketURL: socketURL)
        try client1.connect()
        try client1.send(
            MacHooWireMessage(
                payload: .handshake(
                    HandshakePayload(pluginID: "dev.machoo.test.stateful", clientName: "S1", clientVersion: "1.0.0")
                )
            )
        )
        let savedBytes = Data("timer=42;tab=metrics".utf8)
        try client1.send(
            MacHooWireMessage(
                payload: .reloadSaveState(
                    ReloadStatePayload(pluginID: "dev.machoo.test.stateful", generation: 1, stateData: savedBytes)
                )
            )
        )
        try await Task.sleep(for: .milliseconds(40))
        client1.disconnect()

        var restored: Data?
        let client2 = MacHooIPCClient(socketURL: socketURL)
        client2.onMessage = { msg in
            if case .reloadRestoreState(let payload) = msg.payload {
                restored = try? payload.decodedStateData()
            }
        }
        try client2.connect()
        try client2.send(
            MacHooWireMessage(
                payload: .handshake(
                    HandshakePayload(pluginID: "dev.machoo.test.stateful", clientName: "S2", clientVersion: "1.0.1")
                )
            )
        )

        for _ in 0..<40 where restored == nil {
            try await Task.sleep(for: .milliseconds(15))
        }
        client2.disconnect()
        #expect(restored == savedBytes)

        // Camera collision gate passes when text sits below camera and throws when intruding into keepout.
        let safeArtifact = try MacHooSnapshotRenderer.render(
            VStack { Spacer(); Text("Safe").foregroundStyle(.white) }.padding(.bottom, 6),
            size: CGSize(width: 240, height: 80)
        )
        try MacHooSnapshotRenderer.assertCameraKeepoutClearance(in: safeArtifact, surfaceWidth: 240)

        let collidingArtifact = try MacHooSnapshotRenderer.render(
            Rectangle().fill(Color.white).frame(width: 40, height: 24),
            size: CGSize(width: 240, height: 80)
        )
        #expect(throws: MacHooError.self) {
            try MacHooSnapshotRenderer.assertCameraKeepoutClearance(in: collidingArtifact, surfaceWidth: 240)
        }

    }

    // MARK: - Large Nonblocking IPC Artwork & Null-Clear Decoding

    @Test("Delivers >40 KiB artwork payloads cleanly over AF_UNIX and propagates explicit nil media and lyrics clears")
    @MainActor
    func largeNonblockingArtworkAndNullClearEvents() async throws {

        let tempDir = URL(fileURLWithPath: "/tmp/mh-big-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        final class NullClearTestPlugin: MacHooPlugin {

            let manifest = PluginManifest(
                id: "dev.machoo.test.largeart",
                name: "LargeArt",
                version: "1.0.0",
                summary: "Tests large artwork IPC frames and nil clears.",
                requiredPermissions: [.ipc, .mediaControl, .mediaLyrics]
            )
            func activate(in context: any MacHooHostContext) async throws {}

        }

        let socketURL = tempDir.appending(path: "host.sock")
        let server    = MacHooIPCServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        let runner = MacHooOutOfProcessRunner(
            plugin: NullClearTestPlugin(),
            socketURL: socketURL,
            reloadStateURL: nil,
            storage: InMemoryPluginStorage(pluginID: "dev.machoo.test.largeart")
        )
        try await runner.start()
        defer { runner.client.disconnect() }

        for _ in 0..<60 where !server.isPluginConnected("dev.machoo.test.largeart") {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(server.isPluginConnected("dev.machoo.test.largeart"))

        // 48 KiB binary artwork forces multi-chunk socket writes well past macOS default 8 KiB sendspace.
        let largeArtwork = Data((0..<49_152).map { UInt8($0 & 0xFF) })
        let snapshot = MediaPlaybackSnapshot(
            isPlaying: true,
            title: "Large Art Track",
            artist: "MacHoo",
            duration: 210,
            elapsed: 15,
            artworkData: largeArtwork,
            artworkMotionReference: "motion://track/42",
            trackID: "track-big-42"
        )
        server.broadcastEvent(try HostEventPayload.encode(kind: .mediaPlayback, value: snapshot))
        for _ in 0..<80 where runner.capabilities.currentPlayback?.trackID != "track-big-42" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(runner.capabilities.currentPlayback?.artworkData == largeArtwork)
        #expect(runner.capabilities.currentPlayback?.artworkMotionReference == "motion://track/42")

        let lyrics = MediaLyricsSnapshot(
            trackID: "track-big-42",
            lines: [
                MacHooTimedLyricLine(
                    id: "l1",
                    startSeconds: 0,
                    endSeconds: 4,
                    text: "Hello",
                    words: [MacHooTimedLyricWord(text: "Hello", startSeconds: 0, endSeconds: 2)]
                )
            ]
        )
        server.broadcastEvent(try HostEventPayload.encode(kind: .mediaLyrics, value: lyrics))
        for _ in 0..<80 where runner.capabilities.currentLyrics?.trackID != "track-big-42" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(runner.capabilities.currentLyrics?.lines.count == 1)

        // Explicit JSON `null` clears BOTH currentPlayback AND currentLyrics (guards SE-0230 `try?` flattening).
        let nilPlayback: MediaPlaybackSnapshot? = nil
        let nilLyrics: MediaLyricsSnapshot?     = nil
        server.broadcastEvent(try HostEventPayload.encode(kind: .mediaPlayback, value: nilPlayback))
        server.broadcastEvent(try HostEventPayload.encode(kind: .mediaLyrics, value: nilLyrics))
        for _ in 0..<80 where runner.capabilities.currentPlayback != nil || runner.capabilities.currentLyrics != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(runner.capabilities.currentPlayback == nil)
        #expect(runner.capabilities.currentLyrics == nil)

        // Verify desktop widget floating policy extensions round-trip cleanly.
        let desktopPolicy = MacHooFloatingSurfacePolicy(
            isDraggable: true,
            supportedSizePresets: [.compact, .medium, .large],
            activeSizePreset: .compact,
            allowsEdgeStash: false,
            windowLevel: .desktop,
            allowsHoverElevation: true,
            allowsPinchResize: true
        )
        let encoded = try JSONEncoder().encode(desktopPolicy)
        let decoded = try JSONDecoder().decode(MacHooFloatingSurfacePolicy.self, from: encoded)
        #expect(decoded == desktopPolicy)

        await runner.stop()

    }

}
