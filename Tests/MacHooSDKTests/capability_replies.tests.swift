import Darwin
import Dispatch
import Foundation
import MacHooSDK
import Testing

// MARK: - Acknowledged Async Capability Replies Tests

@Suite("Acknowledged async capability replies over IPC")
@MainActor
struct CapabilityRepliesTests {

    // MARK: - Fixtures

    private let pluginID = "dev.example.capability-replies"

    private static let allRequiredPermissions: Set<PluginPermission> = [
        .ipc,
        .notifications,
        .transfer,
        .mediaControl,
        .haptics,
        .audioCue,
        .vpn,
        .drives,
        .sleepAssertion,
        .overlay,
        .clipboard,
        .runShortcuts,
        .secrets,
        .systemEvents
    ]

    private func makeSocketDir() throws -> URL {

        let dir = URL.temporaryDirectory.appending(path: "cr-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        return dir

    }

    // MARK: - Tests

    @Test("All eleven async capability hooks await host reply and preserve exact wire arguments")
    func all_eleven_async_hooks_await_reply_and_preserve_wire_arguments() async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketURL = dir.appending(path: "ack.sock")

        // Phase 1: Legacy ACK-only host (onCapabilityRequest without onCapabilityRequestWithResponse).
        // ACK confirms host dispatch only.
        let ackServer = MacHooIPCServer(socketURL: socketURL)
        var ackReceived: [CapabilityRequestPayload] = []
        let allDispatched = SignalGate()
        ackServer.onCapabilityRequest = { request in
            ackReceived.append(request)
            if ackReceived.count == 11 { allDispatched.open() }
        }
        try ackServer.start()
        defer { ackServer.stop() }

        let plugin = CapturePlugin(id: pluginID, permissions: Self.allRequiredPermissions)
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socketURL)
        try await runner.start()
        let caps = try #require(plugin.context?.capabilities)

        let sampleFile = dir.appending(path: "sample.txt")
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        let assertion = SleepAssertionState(
            assertionID: "export-1",
            mode: .display,
            reason: "Exporting archive",
            expiresAt: expiresAt
        )
        let overlay = OverlaySurfaceDescriptor(id: "ov-1", pluginID: pluginID, title: "Status HUD")

        try await caps.notifications.respond(to: "notif-1", instanceToken: "inst-1", actionID: "accept")
        try await caps.transfer.revealFile(at: sampleFile)
        try await caps.media.sendTransportCommand(.playPause)
        try await caps.vpn.refreshVPNStatus()
        try await caps.drives.ejectDrive(volumeUUID: "VOL-123", connectionToken: "epoch-7")
        try await caps.sleepAssertion.acquireAssertion(assertion)
        #expect(caps.sleepAssertion.activeAssertion == assertion)
        try await caps.sleepAssertion.releaseAssertion(id: "export-1")
        #expect(caps.sleepAssertion.activeAssertion == nil)
        try await caps.overlay.presentOverlay(overlay, metadata: ["source": "test"])
        try await caps.overlay.dismissOverlay(id: "ov-1")
        try await caps.clipboard.writeText("copied-text")
        try await caps.shortcuts.runShortcut(named: "QuickAction", input: "payload")

        // Legacy onCapabilityRequest runs in an async Task after MacHooIPCServer sends .ack;
        // await deterministic dispatch completion (bounded escape hatch if a regression drops ACKs).
        await allDispatched.wait(timeout: .seconds(2))
        await runner.stop()

        let expectedActions = [
            "notification.respond",
            "transfer.reveal",
            "media.command",
            "vpn.refresh",
            "drive.eject",
            "sleep.acquire",
            "sleep.release",
            "overlay.present",
            "overlay.dismiss",
            "clipboard.write",
            "shortcuts.run"
        ]
        #expect(ackReceived.map(\.capabilityAction) == expectedActions)
        try #require(ackReceived.count == expectedActions.count)
        #expect(ackReceived[0].arguments == ["requestID": "notif-1", "actionID": "accept", "instanceToken": "inst-1"])
        #expect(ackReceived[1].arguments == ["path": sampleFile.path])
        #expect(ackReceived[2].arguments == ["command": "playPause"])
        #expect(ackReceived[3].arguments == [:])
        #expect(ackReceived[4].arguments == ["volumeUUID": "VOL-123", "connectionToken": "epoch-7"])
        #expect(ackReceived[5].arguments["assertionID"] == "export-1")
        #expect(ackReceived[5].arguments["mode"] == "display")
        #expect(ackReceived[5].arguments["reason"] == "Exporting archive")
        #expect(ackReceived[5].arguments["expiresAt"] != nil)
        #expect(ackReceived[6].arguments == ["assertionID": "export-1"])
        #expect(ackReceived[7].arguments["surfaceID"] == "ov-1")
        #expect(ackReceived[7].arguments["title"] == "Status HUD")
        #expect(ackReceived[7].arguments["source"] == "test")
        #expect(ackReceived[8].arguments == ["surfaceID": "ov-1"])
        #expect(ackReceived[9].arguments == ["text": "copied-text"])
        #expect(ackReceived[10].arguments == ["name": "QuickAction", "input": "payload"])

        // Phase 2: Prove async hook actually suspends until host delivers its reply.
        let rpcSocket = dir.appending(path: "rpc.sock")
        let rpcServer = MacHooIPCServer(socketURL: rpcSocket)
        let receivedGate = SignalGate()
        let replyGate = SignalGate()
        defer { replyGate.open() }
        rpcServer.onCapabilityRequestWithResponse = { requestID, request in
            receivedGate.open()
            await replyGate.wait()
            return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
        }
        try rpcServer.start()
        defer { rpcServer.stop() }

        let rpcPlugin = CapturePlugin(id: pluginID, permissions: Self.allRequiredPermissions)
        let rpcRunner = MacHooOutOfProcessRunner(plugin: rpcPlugin, socketURL: rpcSocket)
        try await rpcRunner.start()

        let rpcCaps = try #require(rpcPlugin.context?.capabilities)
        var completed = false
        let call = Task { @MainActor in
            try await rpcCaps.clipboard.writeText("gated")
            completed = true
        }
        await receivedGate.wait()
        // Host has received the frame and has not replied yet; the call must still be suspended.
        #expect(!completed)
        replyGate.open()
        try await call.value
        #expect(completed)
        await rpcRunner.stop()

    }

    @Test("Structured denial, wrong pluginID, host error, and rejected ACK throw and preserve sleep assertion state")
    func denial_wrong_plugin_host_error_and_assertion_state() async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketURL = dir.appending(path: "deny.sock")

        enum HostReplyMode {

            case denyClipboard
            case denySleepAcquire
            case acceptSleepAcquire
            case denySleepRelease
            case wrongPluginAccepted
            case throwHostError

        }
        let mode = StateBox<HostReplyMode>(.denyClipboard)

        let server = MacHooIPCServer(socketURL: socketURL)
        server.onCapabilityRequestWithResponse = { requestID, request in
            switch mode.value {
            case .denyClipboard:
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: request.pluginID,
                    accepted: false,
                    errorCode: .unauthorizedCapability,
                    errorMessage: "Clipboard access denied."
                )
            case .denySleepAcquire:
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: request.pluginID,
                    accepted: false,
                    errorCode: .unauthorizedCapability,
                    errorMessage: "Sleep assertion denied."
                )
            case .acceptSleepAcquire:
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
            case .denySleepRelease:
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: request.pluginID,
                    accepted: false,
                    errorCode: .rateLimited,
                    errorMessage: nil
                )
            case .wrongPluginAccepted:
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: "dev.example.other-plugin",
                    accepted: true
                )
            case .throwHostError:
                throw MacHooError.invalidWirePayload(reason: "Host handler failed.")
            }
        }
        try server.start()
        defer { server.stop() }

        let plugin = CapturePlugin(id: pluginID, permissions: Self.allRequiredPermissions)
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socketURL)
        try await runner.start()
        let caps = try #require(plugin.context?.capabilities)

        // 1. Structured denial throws with errorCode and message preserved.
        do {

            try await caps.clipboard.writeText("secret")
            Issue.record("Expected structured denial to throw.")

        } catch let error as MacHooError {

            if case .invalidWirePayload(let reason) = error {

                #expect(reason.contains("unauthorizedCapability"))
                #expect(reason.contains("Clipboard access denied."))

            } else {

                Issue.record("Expected invalidWirePayload, got \(error)")

            }

        }

        // 2. Denied sleep.acquire throws and leaves activeAssertion nil.
        let assertion = SleepAssertionState(assertionID: "s-1", mode: .system, reason: "Sync")
        mode.value = .denySleepAcquire
        await #expect(throws: MacHooError.self) {

            try await caps.sleepAssertion.acquireAssertion(assertion)

        }
        #expect(caps.sleepAssertion.activeAssertion == nil)

        // 3. Accepted sleep.acquire updates activeAssertion; denied sleep.release throws and preserves it.
        mode.value = .acceptSleepAcquire
        try await caps.sleepAssertion.acquireAssertion(assertion)
        #expect(caps.sleepAssertion.activeAssertion == assertion)

        mode.value = .denySleepRelease
        do {

            try await caps.sleepAssertion.releaseAssertion(id: "s-1")
            Issue.record("Expected denied sleep.release to throw.")

        } catch let error as MacHooError {

            if case .invalidWirePayload(let reason) = error {

                #expect(reason.contains("rateLimited"))

            } else {

                Issue.record("Expected invalidWirePayload, got \(error)")

            }

        }
        #expect(caps.sleepAssertion.activeAssertion == assertion)

        // 4. Wrong pluginID in capabilityResponse is rejected even when accepted == true (both new and existing RPCs).
        mode.value = .wrongPluginAccepted
        await #expect(throws: MacHooError.self) {

            try await caps.shortcuts.runShortcut(named: "Demo", input: nil)

        }
        await #expect(throws: MacHooError.self) {

            try await caps.secrets.writeSecret("val", forKey: "k")

        }

        // 5. Host .error frame (thrown by server handler -> .internalError) propagates as MacHooError.
        mode.value = .throwHostError
        do {

            try await caps.vpn.refreshVPNStatus()
            Issue.record("Expected host .error reply to throw.")

        } catch let error as MacHooError {

            if case .invalidWirePayload(let reason) = error {

                #expect(reason.contains("internalError"))

            } else {

                Issue.record("Expected invalidWirePayload, got \(error)")

            }

        }

        await runner.stop()

        // 6. Rejected ACK (ack.accepted == false) throws on a legacy ACK peer.
        let rejectedSocket = dir.appending(path: "nack.sock")
        let peer = RawWirePeer(socketURL: rejectedSocket) { incoming in
            switch incoming.payload {
            case .handshake, .reloadNotice:
                return MacHooWireMessage(
                    protocolVersion: incoming.protocolVersion,
                    payload: .ack(WireAckPayload(inReplyTo: incoming.requestID, accepted: true))
                )
            case .capabilityRequest:
                return MacHooWireMessage(
                    protocolVersion: incoming.protocolVersion,
                    payload: .ack(WireAckPayload(inReplyTo: incoming.requestID, accepted: false, message: "Policy denied"))
                )
            default:
                return nil
            }
        }
        try peer.start()
        defer { peer.stop() }

        let nackPlugin = CapturePlugin(id: pluginID, permissions: Self.allRequiredPermissions)
        let nackRunner = MacHooOutOfProcessRunner(plugin: nackPlugin, socketURL: rejectedSocket)
        try await nackRunner.start()
        let nackCaps = try #require(nackPlugin.context?.capabilities)
        do {

            try await nackCaps.transfer.revealFile(at: dir.appending(path: "f.txt"))
            Issue.record("Expected rejected ACK to throw.")

        } catch let error as MacHooError {

            if case .invalidWirePayload(let reason) = error {

                #expect(reason.contains("Policy denied"))

            } else {

                Issue.record("Expected invalidWirePayload, got \(error)")

            }

        }
        await nackRunner.stop()

    }

    @Test("Cancellation, late replies, in-flight disconnect, and absent runner fail cleanly without leaks")
    func cancellation_late_reply_disconnect_and_absent_runner() async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketURL = dir.appending(path: "cancel.sock")

        let receivedFirst = SignalGate()
        let releaseLateReply = SignalGate()
        let receivedDisconnectTarget = SignalGate()
        let disconnectHoldGate = SignalGate()
        defer {

            releaseLateReply.open()
            disconnectHoldGate.open()

        }
        var requestCount = 0

        let server = MacHooIPCServer(socketURL: socketURL)
        server.onCapabilityRequestWithResponse = { requestID, request in
            requestCount += 1
            if request.arguments["text"] == "cancel-in-flight" {

                receivedFirst.open()
                await releaseLateReply.wait()
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)

            }
            if request.arguments["name"] == "hang-until-disconnect" {

                receivedDisconnectTarget.open()
                await disconnectHoldGate.wait()

            }
            return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
        }
        try server.start()
        defer { server.stop() }

        let plugin = CapturePlugin(id: pluginID, permissions: Self.allRequiredPermissions)
        var runner: MacHooOutOfProcessRunner? = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socketURL)
        try await runner?.start()
        let caps = try #require(plugin.context?.capabilities)

        // 1. Pre-cancelled task throws CancellationError without sending a frame.
        let preCancelled = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await caps.clipboard.writeText("never-sent")
        }
        await #expect(throws: CancellationError.self) { try await preCancelled.value }
        #expect(requestCount == 0)

        // 2. In-flight cancellation throws CancellationError; late reply is dropped safely; next call succeeds.
        let inFlight = Task { @MainActor in
            try await caps.clipboard.writeText("cancel-in-flight")
        }
        await receivedFirst.wait()
        inFlight.cancel()
        await #expect(throws: CancellationError.self) { try await inFlight.value }

        // Release the late reply from the host and prove a subsequent request still correlates cleanly.
        releaseLateReply.open()
        try await caps.clipboard.writeText("after-late-reply")
        #expect(requestCount == 2)

        // 3. Server disconnect while a request is in flight throws MacHooError.ipcTransportFailed.
        let disconnectedCall = Task { @MainActor in
            try await caps.shortcuts.runShortcut(named: "hang-until-disconnect", input: nil)
        }
        await receivedDisconnectTarget.wait()
        server.stop()
        do {

            try await disconnectedCall.value
            Issue.record("Expected disconnect while in flight to throw ipcTransportFailed.")

        } catch let error as MacHooError {

            if case .ipcTransportFailed = error {

                // Expected disconnect failure.

            } else {

                Issue.record("Expected ipcTransportFailed, got \(error)")

            }

        }

        // 4. Subsequent call after disconnect throws ipcTransportFailed.
        await #expect(throws: MacHooError.self) {

            try await caps.clipboard.writeText("after-disconnect")

        }

        // 5. Absent (deallocated) runner must throw MacHooServiceError.inactive across all eleven hooks
        //    and never mutate sleep assertion state.
        let retainedCapabilities = try #require(runner?.capabilities)
        await runner?.stop()
        runner = nil
        let orphanFile = dir.appending(path: "orphan.txt")
        let orphanAssertion = SleepAssertionState(assertionID: "orphan", mode: .system, reason: "Detached")
        let orphanOverlay = OverlaySurfaceDescriptor(id: "ov-orphan", pluginID: pluginID, title: "Orphan")
        let absentCalls: [@MainActor () async throws -> Void] = [
            { try await retainedCapabilities.respond(to: "r1", instanceToken: nil, actionID: "ok") },
            { try await retainedCapabilities.revealFile(at: orphanFile) },
            { try await retainedCapabilities.sendTransportCommand(.playPause) },
            { try await retainedCapabilities.refreshVPNStatus() },
            { try await retainedCapabilities.ejectDrive(volumeUUID: "VOL-0", connectionToken: nil) },
            { try await retainedCapabilities.acquireAssertion(orphanAssertion) },
            { try await retainedCapabilities.releaseAssertion(id: "orphan") },
            { try await retainedCapabilities.presentOverlay(orphanOverlay, metadata: [:]) },
            { try await retainedCapabilities.dismissOverlay(id: "ov-orphan") },
            { try await retainedCapabilities.writeText("orphaned") },
            { try await retainedCapabilities.runShortcut(named: "Detached", input: nil) }
        ]
        for call in absentCalls {

            await #expect(throws: MacHooServiceError.inactive) { try await call() }

        }
        #expect(retainedCapabilities.activeAssertion == nil)

    }

    @Test("Sync haptics and audio cues stay best-effort while typed media command path stays distinct")
    func sync_feedback_best_effort_and_typed_media_distinct() async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketURL = dir.appending(path: "media.sock")

        let feedbackReceived = SignalGate()
        var feedbackActions: [String] = []

        let server = MacHooIPCServer(socketURL: socketURL)
        server.onCapabilityRequestWithResponse = { [weak server] requestID, request in
            switch request.capabilityAction {
            case "haptic.play", "audioCue.play":
                feedbackActions.append(request.capabilityAction)
                if feedbackActions.count == 2 { feedbackReceived.open() }
                // Even a denial on haptics/audio must not block or throw in sync callers.
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: request.pluginID,
                    accepted: false,
                    errorCode: .unauthorizedCapability,
                    errorMessage: "Feedback denied"
                )
            case "media.command":
                if let mediaReqID = request.arguments["requestID"] {

                    // Typed media path expects a correlated MediaCommandResult host event, not just RPC ack.
                    let event = try HostEventPayload.encode(
                        kind: .mediaCommandResult,
                        value: MediaCommandResult(requestID: mediaReqID, status: .confirmed),
                        targetPluginID: request.pluginID
                    )
                    server?.broadcastEvent(event)
                    return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)

                }
                // Legacy sendTransportCommand (no requestID argument) fails when denied.
                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: request.pluginID,
                    accepted: false,
                    errorCode: .unauthorizedCapability,
                    errorMessage: "Legacy transport denied"
                )
            default:
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
            }
        }
        try server.start()
        defer { server.stop() }

        let plugin = CapturePlugin(id: pluginID, permissions: Self.allRequiredPermissions)
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socketURL)
        try await runner.start()
        let caps = try #require(plugin.context?.capabilities)

        // Sync haptics and audio cue return immediately (best-effort) without blocking or throwing.
        caps.haptics.play(.subtle)
        caps.haptics.playSoundCue(.success)
        await feedbackReceived.wait()
        #expect(feedbackActions == ["haptic.play", "audioCue.play"])

        // Typed media path still resolves MediaCommandResult via .mediaCommandResult event.
        let typedResult = try await caps.media.sendCommand(MediaCommandRequest(action: .playPause))
        #expect(typedResult.status == .confirmed)

        // Legacy async sendTransportCommand awaits host reply and throws on denial.
        await #expect(throws: MacHooError.self) {

            try await caps.media.sendTransportCommand(.nextTrack)

        }

        await runner.stop()
        // Sync calls after stop stay no-op best-effort.
        caps.haptics.play(.error)
        caps.haptics.playSoundCue(.warning)

    }

    @Test("Activation awaits capability calls, delivers interleaved callbacks, and rolls back on denial")
    func activation_callbacks_and_denial_propagation() async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Accepted capability during activate(in:) with interleaved host event & buffered action.
        let okSocket = dir.appending(path: "act-ok.sock")
        let actionRan = SignalGate()
        let okServer = MacHooIPCServer(socketURL: okSocket)
        okServer.onCapabilityRequestWithResponse = { [weak okServer] requestID, request in
            if request.capabilityAction == "sleep.acquire" {

                let battery = try HostEventPayload.encode(
                    kind: .batteryChanged,
                    value: SystemBatterySnapshot(percentage: 88, isCharging: true),
                    targetPluginID: request.pluginID
                )
                okServer?.broadcastEvent(battery)
                _ = okServer?.sendAction(PluginAction(pluginID: request.pluginID, actionID: "boot-ping"))
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)

            }
            return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
        }
        try okServer.start()
        defer { okServer.stop() }

        let initAssertion = SleepAssertionState(assertionID: "boot-hold", mode: .system, reason: "Startup")
        var observedBatteryDuringActivate: Int?
        var handledActions: [String] = []
        var subscription: MacHooSubscription?
        let okPlugin = CapturePlugin(
            id: pluginID,
            permissions: Self.allRequiredPermissions,
            onActivate: { context in
                subscription = context.capabilities.system.onBatteryChanged.connect { snap in
                    observedBatteryDuringActivate = snap.percentage
                }
                try await context.capabilities.sleepAssertion.acquireAssertion(initAssertion)
            },
            onAction: { action in
                handledActions.append(action.actionID)
                actionRan.open()
            }
        )
        let okRunner = MacHooOutOfProcessRunner(plugin: okPlugin, socketURL: okSocket)
        try await okRunner.start()
        #expect(okPlugin.context?.capabilities.sleepAssertion.activeAssertion == initAssertion)
        #expect(observedBatteryDuringActivate == 88)
        await actionRan.wait()
        #expect(handledActions == ["boot-ping"])
        subscription?.disconnect()
        await okRunner.stop()

        // 2. Denied capability during activate(in:) aborts startup, calls deactivate, and disconnects.
        let denySocket = dir.appending(path: "act-deny.sock")
        let denyServer = MacHooIPCServer(socketURL: denySocket)
        denyServer.onCapabilityRequestWithResponse = { requestID, request in
            CapabilityResponsePayload(
                inReplyTo: requestID,
                pluginID: request.pluginID,
                accepted: false,
                errorCode: .unauthorizedCapability,
                errorMessage: "Denied during activation"
            )
        }
        try denyServer.start()
        defer { denyServer.stop() }

        let denyPlugin = CapturePlugin(
            id: pluginID,
            permissions: Self.allRequiredPermissions,
            onActivate: { context in
                try await context.capabilities.clipboard.writeText("boot-copy")
            }
        )
        let denyRunner = MacHooOutOfProcessRunner(plugin: denyPlugin, socketURL: denySocket)
        await #expect(throws: MacHooError.self) {

            try await denyRunner.start()

        }
        #expect(denyPlugin.deactivatedCount == 1)
        #expect(!denyRunner.client.isConnected)

    }

    @Test("Legacy 1.5 hosts and clients remain compatible and unanswered requests fail within bounded timeout")
    func old_version_compatibility_and_bounded_timeout() async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let legacy15 = MacHooProtocolVersion(major: 1, minor: 5, patch: 0)

        // 1. Runner against a wire 1.5.0 ACK-only host (dispatch acknowledgement only).
        let legacyHostSocket = dir.appending(path: "v15-host.sock")
        var legacyHostSeenActions: [String] = []
        let legacyPeer = RawWirePeer(socketURL: legacyHostSocket) { incoming in
            switch incoming.payload {
            case .handshake, .reloadNotice:
                return MacHooWireMessage(
                    protocolVersion: legacy15,
                    payload: .ack(WireAckPayload(inReplyTo: incoming.requestID, accepted: true))
                )
            case .capabilityRequest(let req):
                legacyHostSeenActions.append(req.capabilityAction)
                return MacHooWireMessage(
                    protocolVersion: legacy15,
                    payload: .ack(WireAckPayload(inReplyTo: incoming.requestID, accepted: true))
                )
            default:
                return nil
            }
        }
        try legacyPeer.start()
        defer { legacyPeer.stop() }

        let runnerPlugin = CapturePlugin(id: pluginID, permissions: Self.allRequiredPermissions)
        let runner = MacHooOutOfProcessRunner(plugin: runnerPlugin, socketURL: legacyHostSocket)
        try await runner.start()
        let runnerCaps = try #require(runnerPlugin.context?.capabilities)
        try await runnerCaps.clipboard.writeText("legacy-15-ack")
        #expect(legacyHostSeenActions == ["clipboard.write"])
        await runner.stop()

        // 2. Old 1.5.0 client speaking to current MacHooIPCServer (both ACK and capabilityResponse paths)
        //    plus bounded timeout on an unanswered request.
        let serverSocket = dir.appending(path: "v18-srv.sock")
        let server = MacHooIPCServer(socketURL: serverSocket)
        try server.start()
        defer { server.stop() }

        let oldClient = MacHooIPCClient(socketURL: serverSocket, protocolVersion: legacy15)
        try oldClient.connect()
        defer { oldClient.disconnect() }

        let hello = HandshakePayload(
            pluginID: pluginID,
            clientName: "Legacy15",
            clientVersion: "1.0.0",
            requestedPermissions: [.ipc, .clipboard]
        )
        let hsReply = try await oldClient.sendRequest(.init(protocolVersion: legacy15, payload: .handshake(hello)))
        #expect(hsReply.protocolVersion == legacy15)

        let capReq = CapabilityRequestPayload(
            pluginID: pluginID,
            capabilityAction: "clipboard.write",
            arguments: ["text": "from-15"]
        )
        let ackReply = try await oldClient.sendRequest(
            .init(protocolVersion: legacy15, payload: .capabilityRequest(capReq))
        )
        #expect(ackReply.protocolVersion == legacy15)
        guard case .ack(let ack) = ackReply.payload else {

            Issue.record("Expected legacy ACK reply.")
            return

        }
        #expect(ack.accepted)

        // Unanswered capability request hits bounded client timeout (minimum clamped 0.2s) and cleans up.
        let silentGate = SignalGate()
        server.onCapabilityRequestWithResponse = { requestID, request in
            if request.arguments["text"] == "timeout-me" {

                await silentGate.wait()

            }
            return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
        }
        defer { silentGate.open() }

        let timeoutReq = CapabilityRequestPayload(
            pluginID: pluginID,
            capabilityAction: "clipboard.write",
            arguments: ["text": "timeout-me"]
        )
        do {

            _ = try await oldClient.sendRequest(
                .init(protocolVersion: legacy15, payload: .capabilityRequest(timeoutReq)),
                timeoutSeconds: 0.2
            )
            Issue.record("Expected bounded timeout error.")

        } catch let error as MacHooError {

            if case .ipcTransportFailed(let reason) = error {

                #expect(reason.contains("Timed out"))

            } else {

                Issue.record("Expected ipcTransportFailed timeout, got \(error)")

            }

        }

        // Subsequent request after timeout succeeds cleanly on the same connection.
        let followUp = try await oldClient.sendRequest(
            .init(protocolVersion: legacy15, payload: .capabilityRequest(capReq))
        )
        #expect(followUp.protocolVersion == legacy15)
        guard case .capabilityResponse(let resp) = followUp.payload else {

            Issue.record("Expected capabilityResponse after timeout recovery.")
            return

        }
        #expect(resp.accepted)

    }

    @Test("Cancelling after the provider commits releases the live lease even on timeout", arguments: [false, true])
    func cancellationBeforeSleepReply(dropReply: Bool) async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socket = dir.appending(path: "pending.sock")
        let server = MacHooIPCServer(socketURL: socket)
        let reply = SignalGate()
        var requests: [String] = []
        server.resolvePermissions = { Set($0.requestedPermissions) }
        server.onCapabilityRequestWithResponse = { [weak server] requestID, request in

            requests.append(request.capabilityAction)
            let acquiring = request.capabilityAction == "sleep.acquire"
            let value: SleepAssertionState? = acquiring
                ? .init(assertionID: "pending", mode: .system, reason: "Work")
                : nil
            if let event = try? HostEventPayload.encode(
                kind: .sleepAssertionChanged, value: value, targetPluginID: request.pluginID
            ) {

                server?.broadcastEvent(event)

            }
            if acquiring { await reply.wait(timeout: .seconds(20)) }
            return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)

        }
        try server.start()
        defer { server.stop() }
        defer { reply.open() }
        let feature = MacHooFeature(manifest: PluginManifest(
            id: pluginID, name: "Power", version: "1.0.0", summary: "Pending lease", category: .system,
            symbolName: "bolt", requiredPermissions: [.ipc, .sleepAssertion]
        )) { _ in }
        let runner = MacHooOutOfProcessRunner(plugin: feature, socketURL: socket)
        try await runner.start()
        let power = try #require(feature.services).power
        let task = Task { @MainActor in

            try await power.withSleepAssertion(id: "pending", mode: .system, reason: "Work") {

                Issue.record("A cancelled acquisition must not start work.")

            }

        }
        try await waitUntil { power.activeSleepAssertion?.assertionID == "pending" }
        task.cancel()
        await Task.yield()
        if !dropReply { reply.open() }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(requests == ["sleep.acquire", "sleep.release"])
        #expect(power.activeSleepAssertion == nil)
        reply.open()
        await runner.stop()

    }

    @Test("Sleep assertion events preserve legacy handshakes, authoritative expiry and revocation")
    func sleep_assertion_events_opt_in_authoritative_state_validation_and_revocation() async throws {

        let dir = try makeSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketURL = dir.appending(path: "sleep-events.sock")

        var handshakes: [HandshakePayload] = []
        let server = MacHooIPCServer(socketURL: socketURL)
        server.resolvePermissions = { handshake in
            handshakes.append(handshake)
            return Set(handshake.requestedPermissions)
        }

        let hostExpiry1 = Date(timeIntervalSince1970: 1_900_000_000)
        let hostExpiry2 = Date(timeIntervalSince1970: 1_900_014_400)
        let hostExpiry3 = Date(timeIntervalSince1970: 1_900_028_800)

        let mode = StateBox<String>("push-before-ack")
        let pendingEvent = StateBox<HostEventPayload?>(nil)
        server.onCapabilityRequestWithResponse = { [weak server] requestID, request in
            switch request.capabilityAction {
            case "sleep.acquire":
                let id     = request.arguments["assertionID"] ?? ""
                let rawMod = request.arguments["mode"] ?? "display"
                let reason = request.arguments["reason"] ?? ""
                let parsed = SleepAssertionMode(rawValue: rawMod) ?? .display
                let expiry: Date = switch id {
                case "lease-1": hostExpiry1
                case "lease-2": hostExpiry2
                default: hostExpiry3
                }
                let committed = SleepAssertionState(assertionID: id, mode: parsed, reason: reason, expiresAt: expiry)
                if mode.value == "push-before-ack" {

                    if let event = try? HostEventPayload.encode(
                        kind: .sleepAssertionChanged, value: Optional.some(committed), targetPluginID: request.pluginID
                    ) {

                        server?.broadcastEvent(event)

                    }

                } else if mode.value == "push-after-ack" {

                    pendingEvent.value = try? HostEventPayload.encode(
                        kind: .sleepAssertionChanged, value: Optional.some(committed), targetPluginID: request.pluginID
                    )

                }
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)

            case "sleep.release":
                if let event = try? HostEventPayload.encode(
                    kind: .sleepAssertionChanged,
                    value: Optional<SleepAssertionState>.none,
                    targetPluginID: request.pluginID
                ) {

                    server?.broadcastEvent(event)

                }
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)

            default:
                return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
            }
        }
        try server.start()
        defer { server.stop() }

        // 1. Plugin WITHOUT .sleepAssertion must not opt into .sleepAssertionChanged and must reject targeted frames.
        let plainID = "dev.example.no-sleep"
        let plainPlugin = CapturePlugin(id: plainID, permissions: [.ipc])
        let plainRunner = MacHooOutOfProcessRunner(plugin: plainPlugin, socketURL: socketURL)
        try await plainRunner.start()
        let plainHS = try #require(handshakes.last { $0.pluginID == plainID })
        #expect(plainHS.sleepAssertionEvents == nil)

        let unsolicited = SleepAssertionState(assertionID: "leak", mode: .system, reason: "Denied", expiresAt: hostExpiry1)
        server.broadcastEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(unsolicited), targetPluginID: plainID
        ))
        try await Task.sleep(for: .milliseconds(30))
        #expect(plainRunner.capabilities.activeAssertion == nil)
        await plainRunner.stop()

        // 2. Authorized MacHooFeature plugin WITH .sleepAssertion opts in and tracks authoritative host state.
        let sleepID = "dev.example.sleep-service"
        let manifest = PluginManifest(
            id: sleepID,
            name: "SleepService",
            version: "1.0.0",
            summary: "Authoritative sleep assertion probe",
            category: .system,
            symbolName: "bolt",
            requiredPermissions: [.ipc, .sleepAssertion]
        )
        let feature = MacHooFeature(manifest: manifest) { _ in }
        let runner = MacHooOutOfProcessRunner(plugin: feature, socketURL: socketURL)
        try await runner.start()
        let services = try #require(feature.services)

        let sleepHS = try #require(handshakes.last { $0.pluginID == sleepID })
        // The previous Swift server decodes additionalEvents as a closed enum, including on ACK-only hosts.
        struct LegacyHandshake: Decodable {

            enum Event: String, Decodable { case permissionsChanged }
            let additionalEvents: [Event]

        }
        let oldHost = try JSONDecoder().decode(LegacyHandshake.self, from: JSONEncoder().encode(sleepHS))
        #expect(oldHost.additionalEvents == [.permissionsChanged])
        #expect(sleepHS.sleepAssertionEvents == true)

        // Initial null snapshot from host establishes authoritative mode without spurious emission.
        var observed: [SleepAssertionState?] = []
        let sub = services.power.sleepAssertion.changes.connect { observed.append($0) }
        defer { sub.disconnect() }

        server.broadcastEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional<SleepAssertionState>.none, targetPluginID: sleepID
        ))
        try await Task.sleep(for: .milliseconds(30))
        #expect(services.power.sleepAssertion.current == nil)
        #expect(observed.isEmpty)

        // 3a. Push arrives BEFORE ack: ack (nil expiry) must not overwrite host-assigned future expiry.
        mode.value = "push-before-ack"
        try await services.power.preventSleep(id: "lease-1", mode: .system, reason: "ProbeReason", expiresAt: nil)
        try await waitUntil { observed.count == 1 }
        let first = try #require(observed[0])
        #expect(first.assertionID == "lease-1")
        #expect(first.mode == .system)
        #expect(first.reason == "ProbeReason")
        #expect(first.expiresAt == hostExpiry1)
        #expect(services.power.sleepAssertion.current == first)

        // Duplicate identical host event produces zero duplicate callbacks.
        server.broadcastEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(first), targetPluginID: sleepID
        ))
        try await Task.sleep(for: .milliseconds(30))
        #expect(observed.count == 1)

        // Explicit release emits JSON null -> nil state.
        try await services.power.allowSleep(id: "lease-1")
        try await waitUntil { observed.count == 2 }
        #expect(observed[1] == nil)
        #expect(services.power.sleepAssertion.current == nil)

        // 3b. Ack arrives BEFORE push: no synthetic local signal, authoritative event arrives after ack.
        mode.value = "push-after-ack"
        try await services.power.preventSleep(id: "lease-2", mode: .system, reason: "Line one\nLine two")
        #expect(services.power.sleepAssertion.current == nil)
        #expect(observed.count == 2)
        server.broadcastEvent(try #require(pendingEvent.value))
        try await waitUntil { observed.count == 3 }
        let second = try #require(observed[2])
        #expect(second.reason == "Line one\nLine two")
        #expect(second.assertionID == "lease-2")
        #expect(second.expiresAt == hostExpiry2)
        #expect(services.power.sleepAssertion.current == second)

        // 4. Reject broadcast (targetPluginID == nil), foreign targetPluginID, and malformed payloads.
        let rogue = SleepAssertionState(assertionID: "rogue", mode: .display, reason: "Bad", expiresAt: hostExpiry3)
        server.broadcastEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(rogue), targetPluginID: nil
        ))
        server.broadcastEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(rogue), targetPluginID: "dev.example.foreign"
        ))
        let malformedPayloads: [Data] = [
            Data("{not-json".utf8),
            Data(#"{"assertionID":"","mode":"system","reason":"ok"}"#.utf8),
            Data(#"{"assertionID":"bad\nid","mode":"system","reason":"ok"}"#.utf8),
            Data(#"{"assertionID":"ok","mode":"turbo","reason":"ok"}"#.utf8),
            Data(#"{"assertionID":"ok","mode":"system","reason":"   "}"#.utf8),
            Data(#"{"assertionID":"ok","mode":"system","reason":"ok","expiresAt":"not-a-date"}"#.utf8),
        ]
        for raw in malformedPayloads {

            server.broadcastEvent(HostEventPayload(kind: .sleepAssertionChanged, targetPluginID: sleepID, data: raw))

        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(services.power.sleepAssertion.current == second)
        #expect(observed.count == 3)

        // 5. Revocation clears state, disconnects scoped listener, blocks events and commands.
        #expect(server.setGrantedPermissions([.ipc], for: sleepID))
        try await waitUntil { services.status(for: .sleepAssertion) == .denied }
        #expect(services.power.sleepAssertion.current == nil)
        #expect(services.power.activeSleepAssertion == nil)
        server.broadcastEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(rogue), targetPluginID: sleepID
        ))
        try await Task.sleep(for: .milliseconds(30))
        #expect(services.power.sleepAssertion.current == nil)
        #expect(observed.count == 3)
        await #expect(throws: MacHooServiceError.denied(.sleepAssertion)) {
            try await services.power.preventSleep(id: "denied", mode: .system, reason: "Blocked")
        }

        // 6. Re-grant -> fresh state lifetime -> re-acquire -> stop/disconnect clears session state.
        #expect(server.setGrantedPermissions([.ipc, .sleepAssertion], for: sleepID))
        try await waitUntil { services.status(for: .sleepAssertion) == .granted }
        var afterRegrant: [SleepAssertionState?] = []
        let sub2 = services.power.sleepAssertion.changes.connect { afterRegrant.append($0) }
        defer { sub2.disconnect() }

        mode.value = "push-before-ack"
        try await services.power.preventSleep(id: "lease-3", mode: .system, reason: "ProbeReason", expiresAt: nil)
        try await waitUntil { afterRegrant.count == 1 }
        #expect(afterRegrant[0]?.assertionID == "lease-3")
        #expect(afterRegrant[0]?.expiresAt == hostExpiry3)

        await runner.stop()
        #expect(runner.capabilities.activeAssertion == nil)
        #expect(runner.capabilities.onAssertionChanged.listenerCount == 0)

        // 7. Legacy ACK-only host (never pushes sleepAssertionChanged): local current-state fallback still works without synthetic signals.
        let legacySocket = dir.appending(path: "sleep-legacy.sock")
        let legacyServer = MacHooIPCServer(socketURL: legacySocket)
        legacyServer.onCapabilityRequest = { _ in }
        try legacyServer.start()
        defer { legacyServer.stop() }

        let legacyFeature = MacHooFeature(manifest: manifest) { _ in }
        let legacyRunner = MacHooOutOfProcessRunner(plugin: legacyFeature, socketURL: legacySocket)
        try await legacyRunner.start()
        let legacyServices = try #require(legacyFeature.services)
        var legacySignals: [SleepAssertionState?] = []
        let legacySub = legacyServices.power.sleepAssertion.changes.connect { legacySignals.append($0) }
        defer { legacySub.disconnect() }

        try await legacyServices.power.preventSleep(id: "legacy-lease", mode: .display, reason: "LegacyHost")
        #expect(legacyServices.power.sleepAssertion.current?.assertionID == "legacy-lease")
        #expect(legacyServices.power.activeSleepAssertion?.assertionID == "legacy-lease")
        #expect(legacySignals.isEmpty)

        try await legacyServices.power.allowSleep(id: "legacy-lease")
        #expect(legacyServices.power.sleepAssertion.current == nil)
        #expect(legacySignals.isEmpty)
        await legacyRunner.stop()

        // 8. Raw AF_UNIX wire delivery (bypassing MacHooIPCServer filtering) verifies client-side
        //    rejection of undeclared, foreign-target, broadcast, malformed, and post-revocation frames.
        let rawSocket = dir.appending(path: "sleep-raw.sock")
        let rawPeer = RawWirePeer(socketURL: rawSocket) { incoming in
            switch incoming.payload {
            case .handshake, .reloadNotice:
                return MacHooWireMessage(
                    payload: .ack(WireAckPayload(inReplyTo: incoming.requestID, accepted: true))
                )
            default:
                return nil
            }
        }
        try rawPeer.start()
        defer { rawPeer.stop() }

        let rawPlainPlugin = CapturePlugin(id: plainID, permissions: [.ipc])
        let rawPlainRunner = MacHooOutOfProcessRunner(plugin: rawPlainPlugin, socketURL: rawSocket)
        try await rawPlainRunner.start()
        rawPeer.send(.init(payload: .hostEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(unsolicited), targetPluginID: plainID
        ))))
        try await Task.sleep(for: .milliseconds(30))
        #expect(rawPlainRunner.capabilities.activeAssertion == nil)
        await rawPlainRunner.stop()

        let rawFeature = MacHooFeature(manifest: manifest) { _ in }
        let rawRunner = MacHooOutOfProcessRunner(plugin: rawFeature, socketURL: rawSocket)
        try await rawRunner.start()
        let rawServices = try #require(rawFeature.services)
        var rawObserved: [SleepAssertionState?] = []
        let rawSub = rawServices.power.sleepAssertion.changes.connect { rawObserved.append($0) }
        defer { rawSub.disconnect() }

        rawPeer.send(.init(payload: .hostEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(unsolicited), targetPluginID: sleepID
        ))))
        rawPeer.send(.init(payload: .hostEvent(HostEventPayload(
            kind: .permissionsChanged,
            targetPluginID: sleepID,
            data: Data(#"{"granted":["ipc","sleepAssertion"]}"#.utf8)
        ))))
        try await waitUntil { rawServices.status(for: .sleepAssertion) == .granted }
        #expect(rawObserved.isEmpty)
        #expect(rawRunner.capabilities.activeAssertion == nil)

        let validRaw = SleepAssertionState(assertionID: "lease-raw", mode: .system, reason: "RawValid", expiresAt: hostExpiry1)
        rawPeer.send(.init(payload: .hostEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(validRaw), targetPluginID: sleepID
        ))))
        try await waitUntil { rawObserved.count == 1 }
        #expect(rawServices.power.sleepAssertion.current == validRaw)

        // Direct wire delivery of foreign target, broadcast (nil target), and malformed payload must be ignored.
        rawPeer.send(.init(payload: .hostEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(rogue), targetPluginID: "dev.example.foreign"
        ))))
        rawPeer.send(.init(payload: .hostEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(rogue), targetPluginID: nil
        ))))
        rawPeer.send(.init(payload: .hostEvent(HostEventPayload(
            kind: .sleepAssertionChanged,
            targetPluginID: sleepID,
            data: Data(#"{"assertionID":"bad\nid","mode":"system","reason":"ok"}"#.utf8)
        ))))
        try await Task.sleep(for: .milliseconds(40))
        #expect(rawServices.power.sleepAssertion.current == validRaw)
        #expect(rawObserved.count == 1)

        // Direct wire revocation followed by targeted push must remain cleared.
        rawPeer.send(.init(payload: .hostEvent(HostEventPayload(
            kind: .permissionsChanged,
            targetPluginID: sleepID,
            data: Data(#"{"granted":["ipc"]}"#.utf8)
        ))))
        try await waitUntil { rawServices.status(for: .sleepAssertion) == .denied }
        #expect(rawServices.power.sleepAssertion.current == nil)
        rawPeer.send(.init(payload: .hostEvent(try HostEventPayload.encode(
            kind: .sleepAssertionChanged, value: Optional.some(rogue), targetPluginID: sleepID
        ))))
        try await Task.sleep(for: .milliseconds(30))
        #expect(rawServices.power.sleepAssertion.current == nil)
        #expect(rawObserved.count == 1)
        await rawRunner.stop()

    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {

            if ContinuousClock.now > deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(10), tolerance: .milliseconds(2))

        }

    }

}

// MARK: - Deterministic Synchronization & Test Helpers

@MainActor
private final class StateBox<Value> {

    var value: Value

    init(_ value: Value) { self.value = value }

}

@MainActor
private final class SignalGate {

    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {

        guard !opened else { return }
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }

    }

    func wait(timeout: Duration = .seconds(4), sourceLocation: SourceLocation = #_sourceLocation) async {

        if opened { return }
        let deadline = Task { @MainActor [weak self] in

            do {

                try await Task.sleep(for: timeout, tolerance: .milliseconds(50))

            } catch { return }
            guard let self, !self.opened else { return }
            Issue.record("Timed out waiting for the IPC test signal.", sourceLocation: sourceLocation)
            self.open()

        }
        defer { deadline.cancel() }
        await withCheckedContinuation { continuation in

            waiters.append(continuation)

        }

    }

}

@MainActor
private final class CapturePlugin: MacHooPlugin {

    let manifest: PluginManifest
    var context: (any MacHooHostContext)?
    var deactivatedCount = 0

    private let onActivate: (@MainActor (any MacHooHostContext) async throws -> Void)?
    private let onAction: (@MainActor (PluginAction) async throws -> Void)?

    init(
        id: String,
        permissions: Set<PluginPermission>,
        onActivate: (@MainActor (any MacHooHostContext) async throws -> Void)? = nil,
        onAction: (@MainActor (PluginAction) async throws -> Void)? = nil
    ) {

        self.manifest = PluginManifest(
            id: id,
            name: "Capability Replies Fixture",
            version: "1.0.0",
            summary: "Verifies acknowledged async capability replies over IPC.",
            category: .utilities,
            symbolName: "bolt",
            requiredPermissions: permissions
        )
        self.onActivate = onActivate
        self.onAction = onAction

    }

    func activate(in context: any MacHooHostContext) async throws {

        self.context = context
        if let onActivate { try await onActivate(context) }

    }

    func deactivate() async {

        deactivatedCount += 1

    }

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        if let onAction { try await onAction(action) }

    }

}

/// Minimal AF_UNIX NDJSON peer for testing wire replies that `MacHooIPCServer` does not emit directly
/// (such as `ack(accepted: false)` or a legacy wire `1.5.0` host responding to a `1.8.0` runner).
@MainActor
private final class RawWirePeer {

    private let socketURL: URL
    private let codec = MacHooWireCodec(hostVersion: .current)
    private let responder: @MainActor (MacHooWireMessage) -> MacHooWireMessage?
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clientSources: [Int32: DispatchSourceRead] = [:]
    private var buffers: [Int32: Data] = [:]

    init(socketURL: URL, responder: @escaping @MainActor (MacHooWireMessage) -> MacHooWireMessage?) {

        self.socketURL = socketURL
        self.responder = responder

    }

    func start() throws {

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MacHooError.ipcTransportFailed(reason: "socket() failed.") }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {

            close(fd)
            throw MacHooError.ipcTransportFailed(reason: "Could not configure the test listener.")

        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = socketURL.path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {

            close(fd)
            throw MacHooError.ipcTransportFailed(reason: "Socket path exceeds Unix domain limit.")

        }
        withUnsafeMutableBytes(of: &address.sun_path) { dest in
            bytes.withUnsafeBytes { src in dest.copyMemory(from: src) }
        }
        let bound = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(socketURL.path, 0o600) == 0, Darwin.listen(fd, 4) == 0 else {

            close(fd)
            throw MacHooError.ipcTransportFailed(reason: "bind/listen failed.")

        }

        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.acceptClients() }
        }
        source.setCancelHandler { [fd] in close(fd) }
        source.resume()
        acceptSource = source

    }

    func stop() {

        for source in clientSources.values { source.cancel() }
        clientSources.removeAll()
        buffers.removeAll()
        if let source = acceptSource {

            acceptSource = nil
            listenFD = -1
            source.cancel()

        } else if listenFD >= 0 {

            close(listenFD)
            listenFD = -1

        }
        unlink(socketURL.path)

    }

    func send(_ message: MacHooWireMessage) {

        guard let wire = try? codec.encodeLine(message) else {

            Issue.record("Could not encode raw wire test frame.")
            return

        }
        for fd in clientSources.keys {

            let written = wire.withUnsafeBytes { raw in

                guard let base = raw.baseAddress else { return 0 }
                return Darwin.write(fd, base, raw.count)

            }
            if written != wire.count {

                Issue.record("Incomplete raw push write from the test peer.")

            }

        }

    }

    private func acceptClients() {

        guard listenFD >= 0 else { return }
        while true {

            var addr = sockaddr_un()
            var len = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(listenFD, $0, &len) }
            }
            if clientFD < 0 { break }
            var noSigPipe: Int32 = 1
            _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let flags = fcntl(clientFD, F_GETFL)
            guard flags >= 0, fcntl(clientFD, F_SETFL, flags | O_NONBLOCK) == 0 else {

                close(clientFD)
                Issue.record("Could not configure a nonblocking test connection.")
                continue

            }

            let source = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: .main)
            clientSources[clientFD] = source
            buffers[clientFD] = Data()
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.read(from: clientFD) }
            }
            source.setCancelHandler { [clientFD] in close(clientFD) }
            source.resume()

        }

    }

    private func read(from fd: Int32) {

        var chunk = [UInt8](repeating: 0, count: 4_096)
        while true {

            let count = Darwin.read(fd, &chunk, chunk.count)
            if count > 0 {

                // The legacy fixtures exchange only short handshake and command frames.
                guard buffers[fd, default: Data()].count + count <= 64 * 1024 else {

                    Issue.record("The test peer received an oversized frame.")
                    clientSources.removeValue(forKey: fd)?.cancel()
                    buffers.removeValue(forKey: fd)
                    return

                }
                buffers[fd, default: Data()].append(contentsOf: chunk[0..<count])
                while let newline = buffers[fd]?.firstIndex(of: 0x0A) {

                    guard var buf = buffers[fd] else { break }
                    let line = Data(buf[..<newline])
                    buf.removeSubrange(...newline)
                    buffers[fd] = buf
                    guard !line.isEmpty,
                          let incoming = try? codec.decode(line, validateVersion: false),
                          let reply = responder(incoming),
                          let wire = try? codec.encodeLine(reply)
                    else { continue }
                    let written = wire.withUnsafeBytes { raw in

                        guard let base = raw.baseAddress else { return 0 }
                        return Darwin.write(fd, base, raw.count)

                    }
                    guard written == wire.count else {

                        Issue.record("Incomplete write from the test peer.")
                        clientSources.removeValue(forKey: fd)?.cancel()
                        buffers.removeValue(forKey: fd)
                        return

                    }

                }

            } else if count == 0 {

                clientSources.removeValue(forKey: fd)?.cancel()
                buffers.removeValue(forKey: fd)
                return

            } else {

                break

            }

        }

    }

}
