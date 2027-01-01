import Foundation
@testable import MacHooSDK
import MacHooSDKTesting
import MacHooUI
import Testing

@MainActor
@Suite("Declarative overlay content presentation")
struct OverlayContentTests {

    private enum HookFailure: Error, Equatable {

        case rejected

    }

    private func descriptor(
        id: String = "overlay-content-primary",
        pluginID: String = "dev.machoo.test.overlay-content",
        title: String = "Content Overlay",
        level: OverlaySurfaceLevel = .lockOverlay,
        spansAllDisplays: Bool = true,
        releaseOnDisplaySleep: Bool = true
    ) -> OverlaySurfaceDescriptor {

        OverlaySurfaceDescriptor(
            id: id,
            pluginID: pluginID,
            title: title,
            level: level,
            spansAllDisplays: spansAllDisplays,
            releaseOnDisplaySleep: releaseOnDisplaySleep
        )

    }

    private func sampleTree(label: String = "Locked") -> MacHooViewNode {

        .vstack(spacing: 12, alignment: .center, children: [
            .symbol(name: "lock.fill", size: 24, weight: .semibold),
            .text(value: label, style: .title, weight: .semibold),
            .badge(text: "Live", symbolName: "sparkles")
        ])

    }

    private func oversizedValidTree() throws -> MacHooViewNode {

        // 127 markdown nodes of 2,048 characters stay within MacHooUIValidationLimits (128 nodes,
        // depth 2, 2,048 chars per markdown node) while encoding to > 262,144 UTF-8 JSON bytes.
        let chunk = String(repeating: "x", count: MacHooUIValidationLimits.maxMarkdownLength)
        let children = (0..<127).map { _ in MacHooViewNode.markdown(text: chunk) }
        let tree = MacHooViewNode.vstack(spacing: 0, children: children)
        try tree.validateTree()
        return tree

    }

    private func oversizedMultiByteUTF8Tree() throws -> MacHooViewNode {

        // 44 markdown nodes of 2,048 three-byte UTF-8 characters stay far under 262,144 Swift
        // characters (~90,112 chars) while exceeding 262,144 UTF-8 bytes (> 270 KiB).
        let chunk = String(repeating: "€", count: MacHooUIValidationLimits.maxMarkdownLength)
        let children = (0..<44).map { _ in MacHooViewNode.markdown(text: chunk) }
        let tree = MacHooViewNode.vstack(spacing: 0, children: children)
        try tree.validateTree()
        return tree

    }

    @Test("Legacy OverlayCapability conformer remains source-compatible and fails closed by default")
    func legacyConformerDefaultFailsClosed() async throws {

        @MainActor
        final class LegacyOverlayConformer: OverlayCapability {

            var activeOverlays: [OverlaySurfaceDescriptor] = []
            let onOverlayChanged = MacHooSignal<OverlaySurfaceUpdate>()
            var metadataPresentCount = 0

            func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, metadata: [String: String]) async throws {

                metadataPresentCount += 1
                activeOverlays.removeAll { $0.id == descriptor.id }
                activeOverlays.append(descriptor)
                onOverlayChanged.emit(OverlaySurfaceUpdate(descriptor: descriptor, action: .present, metadata: metadata))

            }

            func dismissOverlay(id surfaceID: String) async throws {

                activeOverlays.removeAll { $0.id == surfaceID }

            }

        }

        let legacy = LegacyOverlayConformer()
        var events: [OverlaySurfaceUpdate] = []
        let sub = legacy.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let overlay: any OverlayCapability = legacy
        let desc = descriptor()

        await #expect(throws: MacHooServiceError.unavailable) {

            try await overlay.presentOverlay(desc, content: sampleTree())

        }
        #expect(legacy.metadataPresentCount == 0)
        #expect(legacy.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // Existing metadata API stays unaffected.
        try await overlay.presentOverlay(desc, metadata: ["mode": "legacy"])
        #expect(legacy.metadataPresentCount == 1)
        #expect(legacy.activeOverlays == [desc])

    }

    @Test("Unimplemented content hook fails closed without falling back to metadata or mutating state")
    func unimplementedHookFailsClosedWithoutMetadataFallback() async throws {

        let caps = DefaultHostCapabilities()
        var metadataCalls = 0
        caps.onPresentOverlay = { _, _ in metadataCalls += 1 }

        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let existing = descriptor(id: "existing", title: "Existing")
        try await caps.presentOverlay(existing, metadata: ["origin": "metadata"])
        #expect(metadataCalls == 1)
        #expect(caps.activeOverlays == [existing])

        let target = descriptor(id: "new-content", title: "New Content")
        await #expect(throws: MacHooServiceError.unavailable) {

            try await caps.presentOverlay(target, content: sampleTree())

        }
        #expect(metadataCalls == 1)
        #expect(caps.activeOverlays == [existing])
        #expect(events.count == 1)

        // MockHostCapabilities does not wire onPresentOverlayContent by default and must fail closed too.
        let mock = MockHostCapabilities()
        await #expect(throws: MacHooServiceError.unavailable) {

            try await mock.overlay.presentOverlay(target, content: sampleTree())

        }
        #expect(mock.presentedOverlays.isEmpty)
        #expect(mock.overlay.activeOverlays.isEmpty)

    }

    @Test("Validation errors fail closed before invoking hook and without superseding in-flight work")
    func validationErrorsFailClosedBeforeHookAndPreserveState() async throws {

        let caps = DefaultHostCapabilities()
        let gate = Gate()
        var hookCalls = 0
        caps.onPresentOverlayContent = { _, _ in

            hookCalls += 1
            if hookCalls == 1 { try await gate.wait() }

        }

        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let validDesc = descriptor()
        let validNode = sampleTree(label: "InFlight")

        // Start a valid in-flight content presentation for the same surfaceID.
        let inFlight = Task { try await caps.presentOverlay(validDesc, content: validNode) }
        await gate.waitUntilEntered()
        #expect(hookCalls == 1)

        // 1. Invalid tree failing validateTree() (text over maxTextLength).
        let overlongText = MacHooViewNode.text(value: String(repeating: "a", count: MacHooUIValidationLimits.maxTextLength + 1))
        await #expect(throws: MacHooError.self) {

            try await caps.presentOverlay(validDesc, content: overlongText)

        }

        // 2. Invalid tree failing validateTree() (nesting deeper than maxDepth).
        var deepNode: MacHooViewNode = .text(value: "Leaf")
        for _ in 0..<(MacHooUIValidationLimits.maxDepth + 1) {

            deepNode = .vstack(children: [deepNode])

        }
        await #expect(throws: MacHooError.self) {

            try await caps.presentOverlay(validDesc, content: deepNode)

        }

        // 3. Valid trees whose encoded UTF-8 JSON exceeds 262,144 bytes (both ASCII and multi-byte UTF-8).
        let oversized = try oversizedValidTree()
        await #expect(throws: MacHooError.self) {

            try await caps.presentOverlay(validDesc, content: oversized)

        }
        let oversizedUTF8 = try oversizedMultiByteUTF8Tree()
        await #expect(throws: MacHooError.self) {

            try await caps.presentOverlay(validDesc, content: oversizedUTF8)

        }

        // 4. Invalid descriptor fields (surfaceID, pluginID, title).
        let badDescriptors: [OverlaySurfaceDescriptor] = [
            descriptor(id: ""),
            descriptor(id: "   "),
            descriptor(id: " padded "),
            descriptor(id: String(repeating: "i", count: MacHooUIValidationLimits.maxIdentifierLength + 1)),
            descriptor(pluginID: "not-reverse-dns"),
            descriptor(title: ""),
            descriptor(title: "   "),
            descriptor(title: String(repeating: "t", count: 129))
        ]
        for bad in badDescriptors {

            await #expect(throws: MacHooError.self) {

                try await caps.presentOverlay(bad, content: validNode)

            }

        }

        // None of the invalid calls invoked the hook or superseded the valid in-flight presentation.
        #expect(hookCalls == 1)
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        gate.succeed()
        try await inFlight.value
        #expect(caps.activeOverlays == [validDesc])
        #expect(events == [OverlaySurfaceUpdate(descriptor: validDesc, action: .present, metadata: [:])])

    }

    @Test("Routed overlay.presentContent request succeeds on correlated reply and fails closed on legacy or rejecting hosts")
    func routedWireRequestAndLegacyHostRejection() async throws {

        let shortID = String(UUID().uuidString.prefix(8))
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appending(path: "mh-oc-\(shortID)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }

        let manifest = PluginManifest(
            id: "dev.machoo.test.overlay-content-ipc",
            name: "Overlay Content IPC Probe",
            version: "1.0.0",
            summary: "Verifies routed overlay.presentContent requests and legacy rejection",
            requiredPermissions: [.ipc, .overlay]
        )

        // Phase 1: Supporting 1.8 host using onCapabilityRequestWithResponse.
        let rpcSocket = directory.appending(path: "rpc.sock")
        let rpcServer = MacHooIPCServer(socketURL: rpcSocket)
        defer { rpcServer.stop() }

        enum ServerReplyMode {

            case accept
            case rejectUnsupported
            case throwError
            case wrongPluginAccepted
            case gatedAccept

        }

        let mode = StateBox<ServerReplyMode>(.accept)
        var receivedRequests: [CapabilityRequestPayload] = []
        let inFlightGate = Gate()
        rpcServer.onCapabilityRequestWithResponse = { requestID, request in

            receivedRequests.append(request)
            switch mode.value {
            case .accept:
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
            case .rejectUnsupported:
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: request.pluginID,
                    accepted: false,
                    errorCode: .invalidPayload,
                    errorMessage: "Unknown capability action 'overlay.presentContent'."
                )
            case .throwError:
                throw HookFailure.rejected
            case .wrongPluginAccepted:
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: "dev.machoo.test.other",
                    accepted: true
                )
            case .gatedAccept:
                try await inFlightGate.wait()
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
            }

        }
        try rpcServer.start()

        let plugin = MacHooFeature(manifest: manifest) { _ in }
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: rpcSocket,
            storage: InMemoryPluginStorage(pluginID: manifest.id)
        )
        try await runner.start()

        var events: [OverlaySurfaceUpdate] = []
        let sub = runner.capabilities.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let desc = descriptor(
            id: "fullscreen-stage",
            pluginID: manifest.id,
            title: "Lock Overlay",
            level: .lockOverlay,
            spansAllDisplays: true,
            releaseOnDisplaySleep: false
        )
        let tree = sampleTree(label: "Now Playing")

        // 1. Accepted correlated overlay.presentContent carries exact wire contract and empty metadata update.
        try await runner.capabilities.presentOverlay(desc, content: tree)
        #expect(runner.capabilities.activeOverlays == [desc])
        #expect(events == [OverlaySurfaceUpdate(descriptor: desc, action: .present, metadata: [:])])

        let request = try #require(receivedRequests.last)
        #expect(request.pluginID == manifest.id)
        #expect(request.capabilityAction == "overlay.presentContent")
        #expect(Set(request.arguments.keys) == [
            "surfaceID",
            "title",
            "level",
            "spansAllDisplays",
            "releaseOnDisplaySleep",
            "contentJSON"
        ])
        #expect(request.arguments["surfaceID"] == "fullscreen-stage")
        #expect(request.arguments["title"] == "Lock Overlay")
        #expect(request.arguments["level"] == OverlaySurfaceLevel.lockOverlay.rawValue)
        #expect(request.arguments["spansAllDisplays"] == "true")
        #expect(request.arguments["releaseOnDisplaySleep"] == "false")

        let contentJSON = try #require(request.arguments["contentJSON"])
        #expect(contentJSON.utf8.count <= 262_144)
        let decoded = try JSONDecoder().decode(MacHooViewNode.self, from: Data(contentJSON.utf8))
        #expect(decoded == tree)

        // 2. Host structured rejection fails closed with zero metadata fallback.
        let replacement = descriptor(id: "fullscreen-stage", pluginID: manifest.id, title: "Updated Lock")
        let countBeforeReject = receivedRequests.count
        mode.value = .rejectUnsupported
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(replacement, content: sampleTree(label: "Rejected"))

        }
        #expect(receivedRequests.count == countBeforeReject + 1)
        #expect(receivedRequests.last?.capabilityAction == "overlay.presentContent")
        #expect(!receivedRequests.dropFirst(countBeforeReject).contains { $0.capabilityAction == "overlay.present" })
        #expect(runner.capabilities.activeOverlays == [desc])
        #expect(events.count == 1)

        // 3. Host wire .error fails closed with zero metadata fallback.
        let countBeforeError = receivedRequests.count
        mode.value = .throwError
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(replacement, content: sampleTree(label: "Error"))

        }
        #expect(receivedRequests.count == countBeforeError + 1)
        #expect(runner.capabilities.activeOverlays == [desc])
        #expect(events.count == 1)

        // 4. Correlated response with mismatched pluginID fails closed.
        mode.value = .wrongPluginAccepted
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(replacement, content: sampleTree(label: "WrongReplyPlugin"))

        }
        #expect(runner.capabilities.activeOverlays == [desc])
        #expect(events.count == 1)

        // 5. Wrong descriptor.pluginID fails closed locally before sending any frame and does not clobber in-flight valid work.
        mode.value = .gatedAccept
        let validInFlight = Task { try await runner.capabilities.presentOverlay(replacement, content: sampleTree(label: "Valid")) }
        await inFlightGate.waitUntilEntered()
        let countDuringInFlight = receivedRequests.count

        let sibling = descriptor(id: replacement.id, pluginID: "dev.machoo.test.sibling", title: "Foreign")
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(sibling, content: sampleTree(label: "Foreign"))

        }
        #expect(receivedRequests.count == countDuringInFlight)

        inFlightGate.succeed()
        try await validInFlight.value
        #expect(runner.capabilities.activeOverlays == [replacement])
        #expect(events.count == 2)

        await runner.stop()

        // Phase 2: Legacy ACK-only host (onCapabilityRequest without onCapabilityRequestWithResponse).
        // Must fail closed on overlay.presentContent without falling back to overlay.present,
        // while keeping legacy overlay.present working on the same host.
        let legacySocket = directory.appending(path: "legacy.sock")
        let legacyServer = MacHooIPCServer(socketURL: legacySocket)
        defer { legacyServer.stop() }
        var legacyReceived: [CapabilityRequestPayload] = []
        legacyServer.onCapabilityRequest = { request in
            legacyReceived.append(request)
        }
        try legacyServer.start()

        let legacyPlugin = MacHooFeature(manifest: manifest) { _ in }
        let legacyRunner = MacHooOutOfProcessRunner(
            plugin: legacyPlugin,
            socketURL: legacySocket,
            storage: InMemoryPluginStorage(pluginID: manifest.id)
        )
        try await legacyRunner.start()
        var legacyEvents: [OverlaySurfaceUpdate] = []
        let legacySub = legacyRunner.capabilities.onOverlayChanged.connect { legacyEvents.append($0) }
        defer { legacySub.disconnect() }

        await #expect(throws: MacHooError.self) {

            try await legacyRunner.capabilities.presentOverlay(desc, content: tree)

        }
        #expect(legacyRunner.capabilities.activeOverlays.isEmpty)
        #expect(legacyEvents.isEmpty)
        try await until { legacyReceived.count == 1 }
        #expect(legacyReceived.map(\.capabilityAction) == ["overlay.presentContent"])

        // Legacy metadata path remains distinct and operational.
        try await legacyRunner.capabilities.presentOverlay(desc, metadata: ["source": "legacy-metadata"])
        #expect(legacyRunner.capabilities.activeOverlays == [desc])
        #expect(legacyEvents == [OverlaySurfaceUpdate(descriptor: desc, action: .present, metadata: ["source": "legacy-metadata"])])
        try await until { legacyReceived.count == 2 }
        #expect(legacyReceived.map(\.capabilityAction) == ["overlay.presentContent", "overlay.present"])

        await legacyRunner.stop()

    }

    @Test("Same-ID replacements, cross-mode races, and authoritative host updates keep latest state")
    func sameIDReplacementAndCrossModeRaces() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "V1")
        let v2 = descriptor(title: "V2")
        let v3 = descriptor(title: "V3")
        let hud = descriptor(id: "overlay-hud", title: "HUD", level: .statusHUD, spansAllDisplays: false)

        // Case A: Content v1 vs newer Content v2 (same ID) -> v2 wins; late v1 ignored.
        let contentGate1 = Gate()
        let contentGate2 = Gate()
        var contentCall = 0
        caps.onPresentOverlayContent = { _, _ in

            contentCall += 1
            if contentCall == 1 { try await contentGate1.wait() }
            else { try await contentGate2.wait() }

        }

        let staleContent = Task { try await caps.presentOverlay(v1, content: sampleTree(label: "V1")) }
        await contentGate1.waitUntilEntered()
        let newerContent = Task { try await caps.presentOverlay(v2, content: sampleTree(label: "V2")) }
        await contentGate2.waitUntilEntered()

        contentGate2.succeed()
        try await newerContent.value
        #expect(caps.activeOverlays == [v2])
        #expect(events == [OverlaySurfaceUpdate(descriptor: v2, action: .present, metadata: [:])])

        contentGate1.succeed()
        try await staleContent.value
        #expect(caps.activeOverlays == [v2])
        #expect(events.count == 1)

        // Case B: Cross-mode race — Content in flight superseded by newer Metadata present.
        let crossContentGate = Gate()
        let crossMetaGate = Gate()
        caps.onPresentOverlayContent = { _, _ in try await crossContentGate.wait() }
        caps.onPresentOverlay = { _, _ in try await crossMetaGate.wait() }

        let staleContent2 = Task { try await caps.presentOverlay(v1, content: sampleTree(label: "StaleContent")) }
        await crossContentGate.waitUntilEntered()
        let newerMeta = Task { try await caps.presentOverlay(v3, metadata: ["mode": "meta"]) }
        await crossMetaGate.waitUntilEntered()

        crossMetaGate.succeed()
        try await newerMeta.value
        #expect(caps.activeOverlays == [v3])
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v3, action: .present, metadata: ["mode": "meta"]))

        crossContentGate.succeed()
        try await staleContent2.value
        #expect(caps.activeOverlays == [v3])
        #expect(events.count == 2)

        // Case C: Cross-mode race — Metadata in flight superseded by newer Content present.
        let metaFirstGate = Gate()
        let contentSecondGate = Gate()
        caps.onPresentOverlay = { _, _ in try await metaFirstGate.wait() }
        caps.onPresentOverlayContent = { _, _ in try await contentSecondGate.wait() }

        let staleMeta = Task { try await caps.presentOverlay(v1, metadata: ["mode": "stale-meta"]) }
        await metaFirstGate.waitUntilEntered()
        let winningContent = Task { try await caps.presentOverlay(v2, content: sampleTree(label: "WinningContent")) }
        await contentSecondGate.waitUntilEntered()

        contentSecondGate.succeed()
        try await winningContent.value
        #expect(caps.activeOverlays == [v2])
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v2, action: .present, metadata: [:]))

        metaFirstGate.succeed()
        try await staleMeta.value
        #expect(caps.activeOverlays == [v2])
        #expect(events.count == 3)

        // Case D: Content in flight superseded by dismissOverlay, and dismiss in flight superseded by Content.
        let contentVsDismissGate = Gate()
        let dismissGate = Gate()
        caps.onPresentOverlayContent = { _, _ in try await contentVsDismissGate.wait() }
        caps.onDismissOverlay = { _ in try await dismissGate.wait() }

        let lateContentBeforeDismiss = Task { try await caps.presentOverlay(v1, content: sampleTree(label: "Late")) }
        await contentVsDismissGate.waitUntilEntered()
        let dismissTask = Task { try await caps.dismissOverlay(id: v1.id) }
        await dismissGate.waitUntilEntered()

        dismissGate.succeed()
        try await dismissTask.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v2, action: .dismiss))

        contentVsDismissGate.succeed()
        try await lateContentBeforeDismiss.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.count == 4)

        let staleDismissGate = Gate()
        let quickContentGate = Gate()
        caps.onDismissOverlay = { _ in try await staleDismissGate.wait() }
        caps.onPresentOverlayContent = { _, _ in try await quickContentGate.wait() }

        let staleDismiss = Task { try await caps.dismissOverlay(id: v3.id) }
        await staleDismissGate.waitUntilEntered()
        let repopulateContent = Task { try await caps.presentOverlay(v3, content: sampleTree(label: "Back")) }
        await quickContentGate.waitUntilEntered()

        quickContentGate.succeed()
        try await repopulateContent.value
        #expect(caps.activeOverlays == [v3])

        staleDismissGate.succeed()
        try await staleDismiss.value
        #expect(caps.activeOverlays == [v3])

        // Case E: Authoritative pushOverlayUpdate (async & sync inside hook) supersedes content commit,
        // while an unrelated surface ID commits independently.
        let pushedGate = Gate()
        let hudGate = Gate()
        caps.onPresentOverlayContent = { desc, _ in

            if desc.id == hud.id { try await hudGate.wait() }
            else { try await pushedGate.wait() }

        }

        let supersededByPush = Task { try await caps.presentOverlay(v1, content: sampleTree(label: "Superseded")) }
        let independentHUD = Task { try await caps.presentOverlay(hud, content: sampleTree(label: "HUD")) }
        await pushedGate.waitUntilEntered()
        await hudGate.waitUntilEntered()

        caps.pushOverlayUpdate(OverlaySurfaceUpdate(descriptor: v2, action: .update, metadata: ["host": "authoritative"]))
        #expect(caps.activeOverlays == [v2])

        pushedGate.succeed()
        try await supersededByPush.value
        #expect(caps.activeOverlays == [v2])

        hudGate.succeed()
        try await independentHUD.value
        #expect(caps.activeOverlays == [v2, hud])

        // Synchronous authoritative push inside the hook itself must also win.
        caps.onPresentOverlayContent = { _, _ in

            caps.pushOverlayUpdate(OverlaySurfaceUpdate(descriptor: v3, action: .dismiss))

        }
        try await caps.presentOverlay(v1, content: sampleTree(label: "SyncPush"))
        #expect(caps.activeOverlays == [hud])

        // Case F: A stale operation that fails must not clear a newer same-ID operation's pending token.
        let failingStaleGate = Gate()
        let newerSucceedGate = Gate()
        var staleFailCall = 0
        caps.onPresentOverlayContent = { _, _ in

            staleFailCall += 1
            if staleFailCall == 1 { try await failingStaleGate.wait() }
            else { try await newerSucceedGate.wait() }

        }
        let failingStale = Task { try await caps.presentOverlay(v1, content: sampleTree(label: "StaleFail")) }
        await failingStaleGate.waitUntilEntered()
        let newerWinner = Task { try await caps.presentOverlay(v3, content: sampleTree(label: "NewerWinner")) }
        await newerSucceedGate.waitUntilEntered()

        failingStaleGate.fail(HookFailure.rejected)
        await #expect(throws: HookFailure.rejected) {

            try await failingStale.value

        }
        newerSucceedGate.succeed()
        try await newerWinner.value
        #expect(caps.activeOverlays == [hud, v3])

    }

    @Test("Cancellation, hook failure, permission revocation, and disconnect teardown clean up cleanly")
    func cancellationRevocationFailureAndTeardownCleanup() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "V1")
        let v2 = descriptor(title: "V2")

        // 1. Pre-cancelled task does not invoke the hook.
        var hookCalls = 0
        caps.onPresentOverlayContent = { _, _ in hookCalls += 1 }
        let preCancelled = Task {

            try await Task.sleep(for: .milliseconds(50))
            try await caps.presentOverlay(v1, content: sampleTree())

        }
        preCancelled.cancel()
        await #expect(throws: CancellationError.self) {

            try await preCancelled.value

        }
        #expect(hookCalls == 0)
        #expect(caps.activeOverlays.isEmpty)

        // 2. Mid-flight cancellation when hook ignores cancellation throws and commits nothing.
        let ignoreCancelGate = Gate()
        caps.onPresentOverlayContent = { _, _ in try await ignoreCancelGate.wait() }
        let midFlight = Task { try await caps.presentOverlay(v1, content: sampleTree()) }
        await ignoreCancelGate.waitUntilEntered()
        midFlight.cancel()
        ignoreCancelGate.succeed()
        await #expect(throws: CancellationError.self) {

            try await midFlight.value

        }
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // 3. Hook failure preserves existing active overlay and signal count.
        caps.onPresentOverlayContent = { _, _ in }
        try await caps.presentOverlay(v1, content: sampleTree())
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

        caps.onPresentOverlayContent = { _, _ in throw HookFailure.rejected }
        await #expect(throws: HookFailure.rejected) {

            try await caps.presentOverlay(v2, content: sampleTree(label: "Fail"))

        }
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

        // 4. Permission revocation + immediate re-grant suppresses in-flight content present.
        let revokeGate = Gate()
        caps.onPresentOverlayContent = { _, _ in try await revokeGate.wait() }
        let duringRevoke = Task { try await caps.presentOverlay(v2, content: sampleTree(label: "Revoked")) }
        await revokeGate.waitUntilEntered()

        caps.pushPermissions([.ipc])
        #expect(caps.activeOverlays.isEmpty)
        caps.pushPermissions([.ipc, .overlay])

        revokeGate.succeed()
        try await duringRevoke.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.count == 1)

        // 5. invalidateSession clears activeOverlays and suppresses in-flight content present.
        caps.onPresentOverlayContent = { _, _ in }
        try await caps.presentOverlay(v1, content: sampleTree())
        #expect(caps.activeOverlays == [v1])

        let sessionGate = Gate()
        caps.onPresentOverlayContent = { _, _ in try await sessionGate.wait() }
        let duringSessionReset = Task { try await caps.presentOverlay(v2, content: sampleTree(label: "Reset")) }
        await sessionGate.waitUntilEntered()
        caps.invalidateSession()
        #expect(caps.activeOverlays.isEmpty)
        sessionGate.succeed()
        try await duringSessionReset.value
        #expect(caps.activeOverlays.isEmpty)

        // 6. Live out-of-process runner revocation, disconnect mid-flight, and stop teardown.
        let shortID = String(UUID().uuidString.prefix(8))
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appending(path: "mh-oct-\(shortID)", directoryHint: .isDirectory)
        let socket = directory.appending(path: "overlay-content.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: directory) }

        let liveGate = Gate()
        let holdNext = StateBox(false)
        server.onCapabilityRequestWithResponse = { requestID, request in

            if holdNext.value { try await liveGate.wait() }
            return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)

        }
        try server.start()

        let manifest = PluginManifest(
            id: "dev.machoo.test.overlay-content-lifecycle",
            name: "Overlay Content Lifecycle Probe",
            version: "1.0.0",
            summary: "Verifies overlay.presentContent revocation and teardown",
            requiredPermissions: [.ipc, .overlay]
        )
        let plugin = MacHooFeature(manifest: manifest) { _ in }
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socket,
            storage: InMemoryPluginStorage(pluginID: manifest.id)
        )
        server.resolvePermissions = { [weak server] _ in

            server?.setGrantedPermissions([.ipc, .overlay], for: manifest.id)
            return nil

        }

        try await runner.start()
        try await until { runner.capabilities.permissionReport?.granted == [.ipc, .overlay] }

        var runnerEvents: [OverlaySurfaceUpdate] = []
        let runnerSub = runner.capabilities.onOverlayChanged.connect { runnerEvents.append($0) }
        defer { runnerSub.disconnect() }

        let liveV1 = descriptor(id: "live-content", pluginID: manifest.id, title: "Live Content")
        try await runner.capabilities.presentOverlay(liveV1, content: sampleTree(label: "Live"))
        #expect(runner.capabilities.activeOverlays == [liveV1])

        // Host revokes .overlay -> activeOverlays clears immediately.
        #expect(server.setGrantedPermissions([.ipc], for: manifest.id))
        try await until { runner.capabilities.activeOverlays.isEmpty }

        // Re-grant -> present again -> stop runner -> state clears and subsequent calls fail closed.
        #expect(server.setGrantedPermissions([.ipc, .overlay], for: manifest.id))
        try await until { runner.capabilities.permissionReport?.granted == [.ipc, .overlay] }
        try await runner.capabilities.presentOverlay(liveV1, content: sampleTree(label: "Regranted"))
        #expect(runner.capabilities.activeOverlays == [liveV1])

        // Disconnect server mid-flight on a replacement call -> fails with transport error and clears overlays.
        holdNext.value = true
        let liveV2 = descriptor(id: "live-content", pluginID: manifest.id, title: "MidFlight Disconnect")
        let disconnectedCall = Task { try await runner.capabilities.presentOverlay(liveV2, content: sampleTree(label: "Drop")) }
        await liveGate.waitUntilEntered()
        server.stop()
        liveGate.succeed()
        await #expect(throws: MacHooError.self) {

            try await disconnectedCall.value

        }
        try await until { runner.capabilities.activeOverlays.isEmpty }

        let eventsAfterDisconnect = runnerEvents.count
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(liveV1, content: sampleTree(label: "AfterDisconnect"))

        }
        #expect(runner.capabilities.activeOverlays.isEmpty)
        #expect(runnerEvents.count == eventsAfterDisconnect)

        await runner.stop()

        // 7. Deallocated runner hook fails closed with MacHooServiceError.inactive.
        let orphanSocket = directory.appending(path: "orphan.sock")
        let orphanServer = MacHooIPCServer(socketURL: orphanSocket)
        defer { orphanServer.stop() }
        try orphanServer.start()

        let retainedCapabilities: DefaultHostCapabilities
        do {

            let transientPlugin = MacHooFeature(manifest: manifest) { _ in }
            let transientRunner = MacHooOutOfProcessRunner(
                plugin: transientPlugin,
                socketURL: orphanSocket,
                storage: InMemoryPluginStorage(pluginID: manifest.id)
            )
            try await transientRunner.start()
            retainedCapabilities = transientRunner.capabilities
            await transientRunner.stop()

        }
        await #expect(throws: MacHooServiceError.inactive) {

            try await retainedCapabilities.presentOverlay(liveV1, content: sampleTree(label: "Orphan"))

        }
        #expect(retainedCapabilities.activeOverlays.isEmpty)

    }

    private func until(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {

            if ContinuousClock.now > deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(2))

        }

    }

    @MainActor
    private final class Gate {

        private var arrived: CheckedContinuation<Void, Never>?
        private var release: CheckedContinuation<Void, Error>?
        private var hasArrived = false
        private var outcome: Result<Void, Error>?

        func wait() async throws {

            hasArrived = true
            if let arrived {

                self.arrived = nil
                arrived.resume()

            }
            if let outcome {

                self.outcome = nil
                return try outcome.get()

            }
            try await withCheckedThrowingContinuation { continuation in

                release = continuation

            }

        }

        func waitUntilEntered(sourceLocation: SourceLocation = #_sourceLocation) async {

            guard !hasArrived else { return }
            let timeout = Task { @MainActor [weak self] in

                do {

                    try await Task.sleep(for: .seconds(3), tolerance: .milliseconds(100))

                } catch { return }
                guard let self, let waiter = self.arrived else { return }
                self.arrived = nil
                Issue.record("The overlay hook never started.", sourceLocation: sourceLocation)
                waiter.resume()

            }
            defer { timeout.cancel() }
            await withCheckedContinuation { continuation in

                arrived = continuation

            }

        }

        func succeed() {

            if let release {

                self.release = nil
                release.resume()

            } else {

                outcome = .success(())

            }

        }

        func fail(_ error: any Error) {

            if let release {

                self.release = nil
                release.resume(throwing: error)

            } else {

                outcome = .failure(error)

            }

        }

    }

    @MainActor
    private final class StateBox<Value> {

        var value: Value

        init(_ value: Value) {

            self.value = value

        }

    }

}
