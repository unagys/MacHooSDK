import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
import MacHooSDK
import MacHooSDKTesting
import MacHooSimulator

// MARK: - Launch Options Tests

@Suite("Simulator launch options")
struct SimulatorLaunchOptionsTests {

    @Test("Parses default launch options with inspector disabled and no scenario")
    func testDefaultOptions() throws {

        let defaultSocket = URL(fileURLWithPath: "/tmp/mh-default.sock")
        let options = try SimulatorLaunchOptions.parse([], defaultSocketURL: defaultSocket)

        #expect(options.socketURL == defaultSocket)
        #expect(options.inspect == false)
        #expect(options.scenarioID == nil)
        #expect(options.selfCheck == false)
        #expect(options.listScenarios == false)
        #expect(options.showHelp == false)

    }

    @Test("Parses --inspect, --scenario, --socket, and --self-check flags with alias normalization")
    func testExplicitFlagsAndAliases() throws {

        let options = try SimulatorLaunchOptions.parse([
            "--socket", "/tmp/mh-custom.sock",
            "--inspect",
            "--scenario", "sleep/lock",
            "--self-check"
        ])

        #expect(options.socketURL.path == "/tmp/mh-custom.sock")
        #expect(options.inspect == true)
        #expect(options.scenarioID == "sleep-lock")
        #expect(options.selfCheck == true)

        let equalsForm = try SimulatorLaunchOptions.parse([
            "--socket=/tmp/mh-eq.sock",
            "--scenario=provider_loss"
        ])
        #expect(equalsForm.socketURL.path == "/tmp/mh-eq.sock")
        #expect(equalsForm.scenarioID == "provider-loss")

    }

    @Test("Rejects unknown scenarios, unknown flags, and missing flag values")
    func testInvalidFlagsRejected() {

        #expect(throws: SimulatorLaunchOptionsError.unknownScenario("not-a-real-scenario")) {
            _ = try SimulatorLaunchOptions.parse(["--scenario", "not-a-real-scenario"])
        }
        #expect(throws: SimulatorLaunchOptionsError.missingValue(flag: "--scenario")) {
            _ = try SimulatorLaunchOptions.parse(["--scenario"])
        }
        #expect(throws: SimulatorLaunchOptionsError.missingValue(flag: "--socket")) {
            _ = try SimulatorLaunchOptions.parse(["--socket"])
        }
        #expect(throws: SimulatorLaunchOptionsError.unknownFlag("--bogus")) {
            _ = try SimulatorLaunchOptions.parse(["--bogus"])
        }

    }

}

// MARK: - Bounded Storage, Redaction, Zero Idle Overhead & Honest Availability Tests

@Suite("Simulator inspector telemetry & safety")
struct SimulatorInspectorSafetyTests {

    @Test("Ring buffer enforces strict capacity bounds and tracks dropped count")
    func testRingBufferBounds() {

        var buffer = SimulatorRingBuffer<Int>(capacity: 4)
        for value in 1...10 {

            buffer.append(value)

        }

        #expect(buffer.count == 4)
        #expect(buffer.droppedCount == 6)
        #expect(buffer.elements == [7, 8, 9, 10])
        #expect(buffer.newestFirst == [10, 9, 8, 7])

        buffer.removeAll()
        #expect(buffer.isEmpty)
        #expect(buffer.droppedCount == 0)

    }

    @Test("Inspector has zero active background tasks and records zero telemetry while closed")
    @MainActor
    func testZeroIdleOverheadWhenClosed() throws {

        let tempDir = try makeShortTempDirectory(prefix: "mh-idle")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        defer { model.stop() }

        #expect(model.isInspectorVisible == false)
        #expect(model.inspector.isEnabled == false)
        #expect(model.inspector.hasActiveBackgroundTasks == false)
        #expect(model.inspector.processResources == nil)

        try model.start()
        model.broadcastSimulatedBattery()
        model.broadcastSimulatedMedia()
        _ = model.runScenario(id: "clipboard")

        // Closed inspector must not retain events, errors, or spawn sampling tasks.
        #expect(model.inspector.hasActiveBackgroundTasks == false)
        #expect(model.inspector.events.isEmpty)
        #expect(model.inspector.errors.isEmpty)
        #expect(model.inspector.processResources == nil)

        // Opt-in open starts background observation/sampling; closing cancels everything immediately.
        model.isInspectorVisible = true
        #expect(model.inspector.isEnabled == true)
        #expect(model.inspector.hasActiveBackgroundTasks == true)
        #expect(model.inspector.processResources != nil)

        model.isInspectorVisible = false
        #expect(model.inspector.isEnabled == false)
        #expect(model.inspector.hasActiveBackgroundTasks == false)

    }

    @Test("Inspector redacts secrets, private clipboard, media/user payloads, and file paths by construction")
    @MainActor
    func testRedactionByConstruction() throws {

        let tempDir = try makeShortTempDirectory(prefix: "mh-red")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL, inspectOnStart: true)
        defer { model.stop() }
        try model.start()

        let canarySecret    = "sk-live-CANARY-SECRET-998877"
        let canaryClipboard = "PRIVATE_CLIPBOARD_TOKEN_445566"
        let canaryTrack     = "Confidential Demo Song Title"
        let canaryLyric     = "Ultra Private Lyric Line"
        let canaryPath      = "/Users/private-user/Documents/secret-tax.pdf"
        let canaryURL       = "https://private.example.invalid/oauth?token=secret_abc123"
        let canaryCode      = "948-221-OTP"

        // Broadcast events carrying sensitive payloads.
        let clipEvent = try HostEventPayload.encode(
            kind: .clipboardChanged,
            value: ClipboardEntrySnapshot(text: canaryClipboard, sourceBundleID: "com.example.vault")
        )
        model.broadcastHostEvent(clipEvent)

        let mediaEvent = try HostEventPayload.encode(
            kind: .mediaPlayback,
            value: MediaPlaybackSnapshot(isPlaying: true, title: canaryTrack, artist: "Private Artist", trackID: "t1")
        )
        model.broadcastHostEvent(mediaEvent)

        let lyricsEvent = try HostEventPayload.encode(
            kind: .mediaLyrics,
            value: MediaLyricsSnapshot(
                trackID: "t1",
                lines: [MacHooTimedLyricLine(id: "l1", startSeconds: 0, endSeconds: 5, text: canaryLyric)]
            )
        )
        model.broadcastHostEvent(lyricsEvent)

        // Record inbound capability requests, actions, and errors containing sensitive text.
        model.inspector.recordInboundCapabilityRequest(
            pluginID: "com.example.vault",
            capabilityAction: "secrets.set",
            argumentCount: 2
        )
        model.inspector.recordOutboundAction(
            pluginID: "com.example.vault",
            actionID: "submit.secret",
            activityID: "main",
            parameterCount: 1,
            delivered: false
        )
        model.inspector.recordError(
            source: .capability,
            code: "unauthorizedCapability",
            pluginID: "com.example.vault",
            rawMessage: "Denied access to \(canaryPath) with token \(canarySecret) at \(canaryURL)"
        )

        // Summarize a declarative node tree containing user text, secrets, clipboard codes, media, paths, and links.
        let sensitiveTree = MacHooViewNode.vstack(children: [
            .keyed(id: "header", child: .text(value: canaryTrack, style: .headline)),
            .secureField(key: "apiKey", placeholder: canarySecret, submitActionID: "save.key"),
            .copyableCode(text: canaryCode, label: "2FA", masked: true),
            .textField(key: "note", placeholder: "Note", value: canaryClipboard, submitActionID: "save.note"),
            .textArea(key: "body", placeholder: "Body", value: canaryLyric, submitActionID: "save.body"),
            .markdown(text: "Secret \(canarySecret)"),
            .filePreview(path: canaryPath, size: 32, cornerRadius: 6),
            .link(title: "Private Link", url: canaryURL),
            .timedLyrics(
                lines: [MacHooTimedLyricLine(id: "l1", startSeconds: 0, endSeconds: 10, text: canaryLyric)],
                clockAnchorEpoch: SimulatorScenarioCatalog.referenceEpoch,
                elapsedAtAnchor: 2
            ),
            .mediaArtwork(base64Data: Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString(), motionReference: canarySecret)
        ])
        let summaryTree = SimulatorTelemetryRedactor.summarizeNodeTree(sensitiveTree)

        #expect(summaryTree.totalNodes == 12)
        #expect(summaryTree.keyedIDs == ["header"])
        #expect(summaryTree.hasRedactedContent == true)

        let combinedInspectorOutput = ([
            model.inspector.events.map(\.redactedSummary),
            model.inspector.errors.map(\.redactedMessage),
            summaryTree.nodes.flatMap { [$0.kind, $0.keyedID ?? ""] + $0.structuralBadges }
        ].flatMap { $0 }).joined(separator: "\n")

        for canary in [canarySecret, canaryClipboard, canaryTrack, canaryLyric, canaryPath, canaryURL, canaryCode] {

            #expect(!combinedInspectorOutput.contains(canary), "Inspector leaked canary '\(canary)'")

        }

    }

    @Test("Inspector enforces event and error ring-buffer limits under high volume")
    @MainActor
    func testInspectorStorageCaps() throws {

        let tempDir = try makeShortTempDirectory(prefix: "mh-cap")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let model = MacHooSimulatorModel(socketURL: tempDir.appending(path: "s.sock"), inspectOnStart: true)
        defer { model.stop() }
        try model.start()

        for index in 0..<(SimulatorInspectorLimits.maxEvents + 75) {

            model.inspector.recordOutboundHostEvent(
                kind: .batteryChanged,
                targetPluginID: nil,
                payloadBytes: 32 + (index % 16)
            )

        }

        for index in 0..<(SimulatorInspectorLimits.maxErrors + 40) {

            model.inspector.recordError(
                source: .delivery,
                code: "undelivered",
                pluginID: "com.example.test",
                rawMessage: "Error #\(index)"
            )

        }

        #expect(model.inspector.events.count == SimulatorInspectorLimits.maxEvents)
        #expect(model.inspector.droppedEventCount >= 75)
        #expect(model.inspector.errors.count == SimulatorInspectorLimits.maxErrors)
        #expect(model.inspector.droppedErrorCount == 40)

        // Verify per-plugin observed capability actions stay bounded and stop() syncs inspector visibility.
        for index in 0..<(SimulatorInspectorLimits.maxObservedActionsPerPlugin + 20) {

            model.inspector.recordInboundCapabilityRequest(
                pluginID: "com.example.flood",
                capabilityAction: "cap.action.\(index)",
                argumentCount: 1
            )

        }
        model.stop()
        #expect(model.isInspectorVisible == false)
        #expect(model.inspector.isEnabled == false)
        #expect(model.inspector.hasActiveBackgroundTasks == false)

    }

    @Test("Process resource sampler reports real simulator memory and avoids fabricating initial CPU")
    @MainActor
    func testReliableProcessMeasurementsAndExplicitUnavailableFields() throws {

        let tempDir = try makeShortTempDirectory(prefix: "mh-res")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let model = MacHooSimulatorModel(socketURL: tempDir.appending(path: "s.sock"), inspectOnStart: true)
        defer { model.stop() }
        try model.start()

        let identity = model.inspector.sessionIdentity
        #expect(identity.simulatorPID == ProcessInfo.processInfo.processIdentifier)
        #expect(identity.sdkVersion == MacHooSDK.version)
        #expect(identity.hostWireVersion == MacHooSDK.protocolVersion)
        #expect(identity.isServerRunning == true)

        // First sample must measure real memory and mark CPU unavailable until a delta exists.
        let first = try #require(model.inspector.processResources)
        #expect(first.processID == ProcessInfo.processInfo.processIdentifier)
        if case .measured(let footprint) = first.physicalFootprintBytes {

            #expect(footprint > 0)

        } else {

            Issue.record("Expected measured physical footprint for simulator process")

        }
        if case .unavailable = first.cpuPercent {
            // Expected: no fabricated 0% CPU on sample #1.
        } else {

            Issue.record("Expected CPU percent to be unavailable on the initial sample before a delta window exists")

        }
        if case .unavailable = first.pluginChildTelemetry {
            // Expected: MacHooIPCServer does not expose peer PID / child resources.
        } else {

            Issue.record("Expected plugin child telemetry to remain explicitly unavailable")

        }
        if case .unavailable = model.inspector.throughput.rawWireFrameRate {
            // Expected: MacHooIPCServer does not expose raw socket frame/byte counters.
        } else {

            Issue.record("Expected raw wire frame rate to remain explicitly unavailable")

        }

        // Second sample after real elapsed time computes a real finite CPU percentage.
        Thread.sleep(forTimeInterval: 0.03)
        let second = model.inspector.sampleResourcesNow()
        if case .measured(let cpu) = second.cpuPercent {

            #expect(cpu.isFinite && cpu >= 0)

        } else {

            Issue.record("Expected measured CPU percent on second sample after elapsed window")

        }

    }

}

// MARK: - Deterministic Named Scenarios & Real IPC End-to-End Tests

@Suite("Simulator deterministic scenarios & real IPC inspector")
struct SimulatorScenariosRealIPCTests {

    @Test("A failed preview and stale teardown cannot unlink another host's socket")
    @MainActor
    func testSocketOwnership() throws {

        let temp = try makeShortTempDirectory(prefix: "mh-owner")
        defer { try? FileManager.default.removeItem(at: temp) }
        let endpoint = temp.appending(path: "h.sock")
        let host = MacHooIPCServer(socketURL: endpoint)
        let preview = MacHooIPCServer(socketURL: endpoint)
        try host.start()
        defer { host.stop() }
        let attributes = try FileManager.default.attributesOfItem(atPath: endpoint.path)
        let original = try #require(attributes[.systemFileNumber] as? NSNumber)
        #expect(throws: MacHooError.self) { try preview.start() }
        preview.stop()
        let current = try FileManager.default.attributesOfItem(atPath: endpoint.path)
        #expect(current[.systemFileNumber] as? NSNumber == original)

        try FileManager.default.moveItem(at: endpoint, to: temp.appending(path: "previous.sock"))
        try preview.start()
        defer { preview.stop() }
        host.stop()
        #expect(FileManager.default.fileExists(atPath: endpoint.path))

    }

    @Test("All 17 required scenario categories exist and produce deterministic payloads across runs")
    func testScenarioCatalogCompletenessAndDeterminism() throws {

        let requiredIDs = [
            "media", "queue", "lyrics", "output", "play", "volume",
            "battery", "devices", "clipboard", "calendar", "app", "focus",
            "connectivity", "power", "sleep-lock", "provider-loss", "lifecycle"
        ]

        let descriptors = SimulatorScenarioCatalog.all
        #expect(Set(requiredIDs).isSubset(of: Set(descriptors.map(\.id))))
        for item in descriptors {

            let id = item.id
            let descriptor = try #require(SimulatorScenarioCatalog.scenario(named: id), "Missing scenario '\(id)'")
            let firstRun   = try SimulatorScenarioCatalog.buildSteps(for: descriptor.id)
            let secondRun  = try SimulatorScenarioCatalog.buildSteps(for: descriptor.id)

            #expect(!firstRun.isEmpty, "Scenario '\(id)' produced no events")
            #expect(firstRun.map(\.kind) == descriptor.eventKinds)
            for alias in descriptor.aliases {

                #expect(try SimulatorScenarioCatalog.buildSteps(for: alias) == firstRun)

            }
            #expect(firstRun == secondRun, "Scenario '\(id)' is non-deterministic")

        }

    }

    @Test("Startup samples reach an activated runner and its replacement on an isolated socket")
    @MainActor
    func testScenarioOnReadiness() async throws {

        let temp = try makeShortTempDirectory(prefix: "mh-ready")
        defer { try? FileManager.default.removeItem(at: temp) }
        let socket = temp.appending(path: "s.sock")
        let model = MacHooSimulatorModel(socketURL: socket)
        model.startupScenarioID = "media-playing"
        try model.start()
        defer { model.stop() }

        for generation in 1...2 {

            let plugin = InspectorTestPlugin()
            let runner = MacHooOutOfProcessRunner(
                plugin: plugin,
                socketURL: socket,
                generation: UInt64(generation),
                storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
            )
            try await runner.start()
            try await waitUntil(timeoutSeconds: 2) {

                runner.capabilities.currentPlayback?.trackID == "sim-track-01"
                    && runner.capabilities.currentLyrics != nil
                    && runner.capabilities.currentOutput != nil

            }
            #expect(model.lastScenarioResult?.eventsDispatched == 3)
            await runner.stop()
            try await waitUntil(timeoutSeconds: 2) { model.server.connectedPlugins.isEmpty }

        }

    }

    @Test("Exercises all deterministic scenarios, inspector observation, hot-reload lifecycle, and errors over real AF_UNIX IPC")
    @MainActor
    func testEndToEndRealIPCScenariosAndInspector() async throws {

        let tempDir = try makeShortTempDirectory(prefix: "mh-ipc")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL, inspectOnStart: true)
        defer { model.stop() }
        try model.start()

        let plugin = InspectorTestPlugin()
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.count == 1
                && model.server.activeSurfaces.count == 1
                && model.server.activeActivities.count == 1
                && model.server.contributionsByPlugin[plugin.manifest.id] != nil
        }

        model.inspector.refreshNow()

        // Verify real session identity, requested permissions, explicit unavailable fields, surfaces, and node tree.
        let session = try #require(model.inspector.pluginSessions.first(where: { $0.pluginID == plugin.manifest.id }))
        #expect(session.clientName == plugin.manifest.name)
        #expect(session.clientVersion == plugin.manifest.version)
        #expect(session.connectionState == .connected)
        #expect(session.requestedPermissions.contains(.mediaRead))
        #expect(session.requestedPermissions.contains(.expandedPanel))
        #expect(session.permissionGrantStatus.localizedCaseInsensitiveContains("not enforce"))
        #expect(session.negotiatedWireVersion.measuredValue == .current)
        #expect(session.peerProcessID.measuredValue == getpid())
        #expect(session.launchGeneration == 1)
        #expect(session.isReady)
        #expect(session.grantedPermissions == nil)

        let inspectedSurface = try #require(model.inspector.surfaces.first)
        #expect(inspectedSurface.pluginID == plugin.manifest.id)
        #expect(inspectedSurface.surfaceID == "inspector-panel")
        #expect(inspectedSurface.nodeTree.totalNodes > 0)
        #expect(inspectedSurface.nodeTree.keyedIDs.contains("status-row"))

        let inspectedContrib = try #require(model.inspector.contributions.first)
        #expect(inspectedContrib.mcpToolNames == ["sim.ping"])

        // Execute every single deterministic scenario over real AF_UNIX IPC and assert the plugin receives typed events.
        let caps = runner.capabilities
        var sawMediaCommandResult = false
        let cmdSub = caps.onCommandResult.connect { _ in sawMediaCommandResult = true }
        defer { cmdSub.disconnect() }

        let scenariosToVerify: [String] = [
            "media", "queue", "lyrics", "output", "play", "volume",
            "battery", "devices", "clipboard", "calendar", "app", "focus",
            "connectivity", "power", "sleep-lock", "lifecycle"
        ]

        for id in scenariosToVerify {

            let result = model.runScenario(id: id)
            #expect(result.succeeded == true, "Scenario '\(id)' failed: \(result.errorMessage ?? "unknown")")
            #expect(result.eventsDispatched > 0)

        }

        try await waitUntil(timeoutSeconds: 2.0) {
            caps.currentPlayback != nil
                && caps.currentLyrics != nil
                && caps.currentOutput != nil
                && sawMediaCommandResult
                && caps.battery != nil
                && !caps.connectedDevices.isEmpty
                && caps.latestEntry != nil
                && !caps.upcomingEvents.isEmpty
                && caps.currentApp != nil
                && caps.currentFocus != nil
                && caps.currentNetwork != nil
                && caps.currentStats != nil
        }

        #expect(caps.currentPlayback?.trackID == "sim-track-01")
        #expect(caps.currentLyrics?.hasRomanization == true)
        #expect(caps.currentOutput?.outputDevices?.count == 3)
        #expect(caps.connectedDevices.count >= 3)
        #expect(caps.upcomingEvents.count == 2)
        #expect(caps.currentFocus?.isActive == true)
        #expect(caps.currentStats?.thermalState == "serious")

        // Now run `provider-loss` and verify real IPC clears upstream providers cleanly.
        let lossResult = model.runScenario(id: "provider-loss")
        #expect(lossResult.succeeded == true)

        try await waitUntil(timeoutSeconds: 2.0) {
            caps.currentPlayback == nil
                && caps.currentLyrics == nil
                && caps.currentOutput == nil
                && caps.currentVPN == nil
                && caps.connectedDevices.isEmpty
                && caps.upcomingEvents.isEmpty
                && caps.currentNetwork?.isOnline == false
        }

        #expect(model.server.setGrantedPermissions([.expandedPanel], for: plugin.manifest.id))
        try await waitUntil(timeoutSeconds: 2) { caps.permissionReport?.granted == [.expandedPanel] }
        model.inspector.refreshNow()
        #expect(model.inspector.pluginSessions.first?.grantedPermissions == [.expandedPanel])
        #expect(model.server.setGrantedPermissions(plugin.manifest.requiredPermissions, for: plugin.manifest.id))

        // Trigger a real surface action over IPC back to the plugin.
        let surface = try #require(model.server.activeSurfaces.first)
        model.triggerSurfaceAction("ping.action", parameters: ["secret": "do-not-expose"], for: surface)
        try await waitUntil(timeoutSeconds: 2.0) {
            plugin.receivedActionIDs.contains("ping.action")
        }

        // Emit a real inbound capability request (via correlated responder) and MCP error result from plugin -> simulator.
        model.installCapabilityResponder { requestID, request in
            if request.capabilityAction == "secrets.set" {

                return CapabilityResponsePayload(
                    inReplyTo: requestID,
                    pluginID: request.pluginID,
                    accepted: false,
                    errorCode: .unauthorizedCapability,
                    errorMessage: "Rejected secret 'sk-live-RESPONDER-CANARY' for /Users/private/vault"
                )

            }
            return CapabilityResponsePayload(inReplyTo: requestID, pluginID: request.pluginID, accepted: true)
        }
        do {

            try await caps.secrets.writeSecret("sk-live-RESPONDER-CANARY", forKey: "token")
            Issue.record("Expected rejected capability response to throw")

        } catch {
            // Expected rejection from capability responder.
        }
        model.installCapabilityResponder(nil)

        caps.haptics.play(.subtle)
        try await caps.surfaces.submitMCPResult(
            MCPToolResultPayload(
                pluginID: plugin.manifest.id,
                invocationID: "inv-1",
                toolName: "sim.ping",
                isError: true,
                contentText: "Synthetic MCP error payload"
            )
        )

        try await waitUntil(timeoutSeconds: 2.0) {
            model.inspector.errors.contains(where: { $0.source == .mcp })
                && model.inspector.errors.contains(where: { $0.source == .capability })
        }
        // Verify capability error redacted the canary secret and path.
        let capErrorsText = model.inspector.errors.map(\.redactedMessage).joined(separator: "\n")
        #expect(!capErrorsText.contains("sk-live-RESPONDER-CANARY"))
        #expect(!capErrorsText.contains("/Users/private/vault"))

        // Verify hot-reload lifecycle swap bumps generation and preserves state.
        let generationBeforeReload = model.server.reloadGeneration
        await runner.stop(preparingForReload: true)

        let replacementPlugin = InspectorTestPlugin()
        let replacementRunner = MacHooOutOfProcessRunner(
            plugin: replacementPlugin,
            socketURL: socketURL,
            generation: 2,
            storage: InMemoryPluginStorage(pluginID: replacementPlugin.manifest.id)
        )
        try await replacementRunner.start()

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.reloadGeneration > generationBeforeReload
                && replacementPlugin.didRestoreReloadState
        }

        model.inspector.refreshNow()
        #expect(model.inspector.sessionIdentity.reloadGeneration > generationBeforeReload)
        #expect(model.inspector.throughput.totalOutboundEvents > 0)
        #expect(model.inspector.throughput.totalOutboundActions > 0)
        #expect(model.inspector.throughput.outboundEventsPerSecond > 0)

        // Disconnect replacement plugin and verify delivery error when targeting disconnected plugin.
        await replacementRunner.stop(preparingForReload: false)
        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.isEmpty
        }

        model.inspector.refreshNow()
        let disconnectedSession = try #require(
            model.inspector.pluginSessions.first(where: { $0.pluginID == plugin.manifest.id })
        )
        #expect(disconnectedSession.connectionState == .disconnected)

        model.triggerSurfaceAction("after.disconnect", parameters: [:], for: surface)
        #expect(model.inspector.errors.contains(where: { $0.source == .delivery }))

    }

}

// MARK: - Native Offscreen Visual Verification (ImageRenderer + Island Camera Guide)

@Suite("Simulator native offscreen visual renders")
struct SimulatorOffscreenVisualTests {

    @Test("Renders Dynamic Island simulator with camera guide (closed and open inspector) and checks keepout clearance")
    @MainActor
    func testOffscreenRendersAndCameraKeepout() async throws {

        let tempDir = try makeShortTempDirectory(prefix: "mh-vis")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")
        let model = MacHooSimulatorModel(socketURL: socketURL)
        defer { model.stop() }
        try model.start()

        model.surfaceKind     = .dynamicIsland
        model.tier            = .banner
        model.showCameraGuide = true

        // 1. Default AppKit-hosted view with inspector closed (verifies preserved default design with real AppKit controls).
        let closedWindowImage = try renderAppKitHostedView(
            MacHooSimulatorView(model: model),
            size: CGSize(width: 760, height: 440),
            scale: 2
        )
        #expect(closedWindowImage.width == 1520)
        #expect(closedWindowImage.height == 880)

        // Connect a real out-of-process plugin over temporary AF_UNIX socket so visual renders show real live telemetry.
        model.isInspectorVisible = true
        let plugin = InspectorTestPlugin()
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.count == 1
                && model.server.activeSurfaces.count == 1
                && model.server.activeActivities.count == 1
        }
        _ = model.runScenario(id: "media")
        _ = model.runScenario(id: "clipboard")
        model.inspector.recordError(
            source: .delivery,
            code: "actionUndelivered",
            pluginID: "com.example.offline",
            rawMessage: "No connected peer matched action dispatch."
        )
        model.inspector.refreshNow()
        try await Task.sleep(for: .milliseconds(30), tolerance: .milliseconds(5))
        _ = model.inspector.sampleResourcesNow()

        // 2. Full AppKit-hosted MacHooSimulatorView with opt-in inspector open on Dynamic Island + camera guide.
        model.inspector.selectedTab = .session
        let openWindowImage = try renderAppKitHostedView(
            MacHooSimulatorView(model: model),
            size: CGSize(width: 1180, height: 580),
            scale: 2
        )
        #expect(openWindowImage.width == 2360)
        #expect(openWindowImage.height == 1160)

        // 3. Pure SwiftUI ImageRenderer 2x renders combining Dynamic Island camera-guide preview + inspector tabs.
        let islandPreviewWithGuide = MacHooNotchPreview(
            surfaceKind: .dynamicIsland,
            tier: .banner,
            showCameraGuide: true,
            prefersReducedMotion: false
        ) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Simulator Test")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Active · Dynamic Island")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.top, CGFloat(CameraCutoutMetrics.standardPill.minimumBelowCameraOffset))
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }

        model.inspector.selectedTab = .session
        let sessionBoardImage = try renderSwiftUIView(
            HStack(spacing: 0) {
                VStack {
                    islandPreviewWithGuide
                    Spacer()
                }
                .frame(width: 480)
                .background(Color(white: 0.14))
                Divider()
                SimulatorInspectorView(model: model, inspector: model.inspector, scrollable: false)
            },
            size: CGSize(width: 901, height: 760),
            scale: 2
        )
        #expect(sessionBoardImage.width == 1802)

        model.inspector.selectedTab = .surfaces
        let surfacesBoardImage = try renderSwiftUIView(
            HStack(spacing: 0) {
                VStack {
                    islandPreviewWithGuide
                    Spacer()
                }
                .frame(width: 480)
                .background(Color(white: 0.14))
                Divider()
                SimulatorInspectorView(model: model, inspector: model.inspector, scrollable: false)
            },
            size: CGSize(width: 901, height: 640),
            scale: 2
        )
        #expect(surfacesBoardImage.width == 1802)

        model.inspector.selectedTab = .events
        let eventsBoardImage = try renderSwiftUIView(
            HStack(spacing: 0) {
                VStack {
                    MacHooNotchPreview(
                        surfaceKind: .hardwareNotch,
                        tier: .expanded,
                        showCameraGuide: true,
                        prefersReducedMotion: false
                    ) {
                        VStack(spacing: 4) {
                            Text("Waiting for MacHooSDK plugin…")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.82))
                            Text(model.server.socketURL.path)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                                .lineLimit(1)
                        }
                        .padding(.top, 36)
                    }
                    Spacer()
                }
                .frame(width: 500)
                .background(Color(white: 0.14))
                Divider()
                SimulatorInspectorView(model: model, inspector: model.inspector, scrollable: false)
            },
            size: CGSize(width: 921, height: 680),
            scale: 2
        )
        #expect(eventsBoardImage.width == 1842)

        model.inspector.selectedTab = .errors
        let errorsBoardImage = try renderSwiftUIView(
            HStack(spacing: 0) {
                VStack {
                    islandPreviewWithGuide
                    Spacer()
                }
                .frame(width: 480)
                .background(Color(white: 0.14))
                Divider()
                SimulatorInspectorView(model: model, inspector: model.inspector, scrollable: false)
            },
            size: CGSize(width: 901, height: 480),
            scale: 2
        )
        #expect(errorsBoardImage.width == 1802)

        // 4. Camera keepout clearance check on Dynamic Island content rendered directly at 408x84 pt.
        let keepoutArtifact = try MacHooSnapshotRenderer.render(
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Simulator Media")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Below Camera Cutout")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.top, CGFloat(CameraCutoutMetrics.standardPill.minimumBelowCameraOffset))
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10),
            size: CGSize(width: 408, height: 84),
            environment: HostEnvironmentInfo(surfaceKind: .dynamicIsland, cameraCutout: .standardPill),
            scale: 2
        )
        try MacHooSnapshotRenderer.assertCameraKeepoutClearance(
            in: keepoutArtifact,
            surfaceWidth: 408,
            cutout: .standardPill
        )
        #expect(keepoutArtifact.pixelWidth == 816)
        #expect(keepoutArtifact.pixelHeight == 168)

        // Optionally export visual fixtures when MACHOO_SIM_CAPTURE_DIR is configured for manual inspection.
        if let captureDir = ProcessInfo.processInfo.environment["MACHOO_SIM_CAPTURE_DIR"], !captureDir.isEmpty {

            let base = URL(fileURLWithPath: captureDir, isDirectory: true)
            try writePNG(closedWindowImage, to: base.appending(path: "sim_window_closed.png"))
            try writePNG(openWindowImage, to: base.appending(path: "sim_window_inspector_open.png"))
            try writePNG(sessionBoardImage, to: base.appending(path: "sim_island_inspector_session.png"))
            try writePNG(surfacesBoardImage, to: base.appending(path: "sim_island_inspector_surfaces.png"))
            try writePNG(eventsBoardImage, to: base.appending(path: "sim_notch_inspector_events.png"))
            try writePNG(errorsBoardImage, to: base.appending(path: "sim_island_inspector_errors.png"))

        }

        await runner.stop(preparingForReload: false)

    }

}

// MARK: - Test Helpers

private func makeShortTempDirectory(prefix: String) throws -> URL {

    let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
        .appending(path: "\(prefix)-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir

}

@MainActor
private func waitUntil(
    timeoutSeconds: Double,
    condition: @MainActor () -> Bool
) async throws {

    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {

        if condition() { return }
        try await Task.sleep(for: .milliseconds(20), tolerance: .milliseconds(5))

    }
    Issue.record("Timed out after \(timeoutSeconds)s waiting for asynchronous IPC condition.")

}

@MainActor
private func renderAppKitHostedView<Content: View>(
    _ view: Content,
    size: CGSize,
    scale: CGFloat
) throws -> CGImage {

    let hosting = NSHostingView(
        rootView: view
            .frame(width: size.width, height: size.height)
            .background(Color(white: 0.15))
            .environment(\.colorScheme, .dark)
    )
    hosting.appearance = NSAppearance(named: .darkAqua)
    hosting.wantsLayer = true
    hosting.layer?.backgroundColor = NSColor(white: 0.15, alpha: 1.0).cgColor
    hosting.frame      = NSRect(origin: .zero, size: size)
    hosting.layoutSubtreeIfNeeded()

    let pixelWidth  = Int((size.width * scale).rounded())
    let pixelHeight = Int((size.height * scale).rounded())
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelWidth,
        pixelsHigh: pixelHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {

        throw MacHooError.invalidWirePayload(reason: "Failed to allocate bitmap image rep.")

    }
    rep.size = size
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    guard let image = rep.cgImage else {

        throw MacHooError.invalidWirePayload(reason: "NSHostingView.cacheDisplay produced no CGImage.")

    }
    return image

}

@MainActor
private func renderSwiftUIView<Content: View>(
    _ view: Content,
    size: CGSize,
    scale: CGFloat
) throws -> CGImage {

    let hosted = view
        .frame(width: size.width, height: size.height)
        .background(Color(white: 0.12))
        .environment(\.colorScheme, .dark)

    let renderer = ImageRenderer(content: hosted)
    renderer.scale = scale
    guard let image = renderer.cgImage else {

        throw MacHooError.invalidWirePayload(reason: "ImageRenderer failed to produce CGImage.")

    }
    return image

}

private func writePNG(_ image: CGImage, to url: URL) throws {

    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data as CFMutableData,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {

        throw MacHooError.invalidWirePayload(reason: "Could not create PNG destination.")

    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {

        throw MacHooError.invalidWirePayload(reason: "Could not finalize PNG.")

    }
    try (data as Data).write(to: url, options: .atomic)

}

@MainActor
private final class InspectorTestPlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "com.example.simtest",
        name: "Simulator Test Plugin",
        version: "1.2.3",
        summary: "Exercises simulator inspector and scenarios over real IPC.",
        author: "SDK Tests",
        category: .developer,
        requiredPermissions: [.ipc, .mediaRead, .mediaLyrics, .audioDevice, .expandedPanel, .mcpTools]
    )

    var receivedActionIDs: [String] = []
    var didRestoreReloadState = false

    func activate(in context: any MacHooHostContext) async throws {

        try context.publish(
            NotchActivity(
                id: "status",
                pluginID: manifest.id,
                priority: .normal,
                style: .standard,
                state: .active,
                cameraCutoutLayout: .belowCamera,
                content: NotchContent(
                    title: "Simulator Test",
                    subtitle: "Active",
                    symbolName: "waveform",
                    actions: [NotchContentAction(id: "ping.activity", title: "Ping")]
                )
            )
        )

        let surface = SurfaceUpsertPayload(
            pluginID: manifest.id,
            surfaceID: "inspector-panel",
            kind: .expandedPanel,
            title: "Inspector Test Surface",
            symbolName: "hammer",
            cameraCutoutLayout: .belowCamera,
            node: .vstack(spacing: 8, children: [
                .keyed(id: "status-row", child: .text(value: "Private Surface Body", style: .headline)),
                .button(id: "ping.action", title: "Ping", symbolName: "bolt.fill", role: .primary)
            ])
        )
        try await context.capabilities.surfaces.publishSurface(surface)

        try await context.capabilities.surfaces.syncContributions(
            ContributionSyncPayload(
                pluginID: manifest.id,
                mcpTools: [
                    MCPToolContribution(
                        name: "sim.ping",
                        title: "Simulator Ping",
                        description: "Returns a synthetic ping response."
                    )
                ]
            )
        )

    }

    func deactivate() async {}

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        receivedActionIDs.append(action.actionID)

    }

    func captureReloadState() -> Data? {

        Data("state-v1".utf8)

    }

    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        if String(decoding: data, as: UTF8.self) == "state-v1" {

            didRestoreReloadState = true

        }

    }

}
