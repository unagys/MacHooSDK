import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Observation
import SwiftUI
import Testing
import UniformTypeIdentifiers
import MacHooSDK
import MacHooSDKTesting
import MacHooSimulator
import MacHooUI

// MARK: - Typed Binding Projection, Permissions, Isolation & Controls Tests

@Suite("Simulator typed bindings & authorization")
struct SimulatorTypedBindingsTests {

    @Test("Default programmatic model leaves permissions unknown and blocks bound surfaces while keeping legacy surfaces")
    @MainActor
    func testDefaultProgrammaticModelUnknownGrantsGate() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-def")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        defer { model.stop() }
        #expect(model.server.resolvePermissions == nil)
        try model.start()

        let legacyNode = MacHooViewNode.text(value: "Static Legacy")
        let boundNode = MacHooVStack {

            MacHooText(.musicTitle, style: .headline)
            MacHooText(.weatherLocation)

        }
        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.legacy",
            permissions: [.ipc, .expandedPanel, .mediaRead, .weather],
            node: legacyNode
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.count == 1 && model.server.activeSurfaces.count == 1
        }

        // Programmatic default has no local permission provider -> grantedPermissions stays nil.
        #expect(model.server.connectedPlugins.first?.grantedPermissions == nil)

        // The server now rejects the write before the renderer sees it. Keep testing both gates.
        #expect(model.bindings.authorization(for: legacyNode, pluginID: plugin.manifest.id) == .notBound)
        try await plugin.checkReplacement(boundNode, runner: runner, model: model, accepted: false)
        let auth = model.bindings.authorization(for: boundNode, pluginID: plugin.manifest.id)
        #expect(auth == .missingGrants(required: [.mediaRead, .weather], granted: nil))
        #expect(!auth.isAllowed)

        // Broadcasting samples while grants are unknown must not project bound values.
        _ = model.runScenario(id: "media")
        _ = model.runScenario(id: "weather")
        #expect(model.bindings.text(.musicTitle, for: plugin.manifest.id) == nil)
        #expect(model.bindings.text(.weatherLocation, for: plugin.manifest.id) == nil)
        #expect(model.bindings.status(for: .mediaRead, pluginID: plugin.manifest.id) == .loading)

        // Granting effective permissions explicitly via setGrantedPermissions enables projection for fresh events.
        #expect(model.server.setGrantedPermissions([.ipc, .expandedPanel, .mediaRead, .weather], for: plugin.manifest.id))
        try await plugin.checkReplacement(boundNode, runner: runner, model: model, accepted: true)
        let grantedAuth = model.bindings.authorization(for: boundNode, pluginID: plugin.manifest.id)
        #expect(grantedAuth.isAllowed)

        // Stale pre-grant broadcasts must not have been retained.
        #expect(model.bindings.text(.musicTitle, for: plugin.manifest.id) == nil)
        #expect(model.bindings.text(.weatherLocation, for: plugin.manifest.id) == nil)

        // Fresh post-grant events project cleanly.
        _ = model.runScenario(id: "media")
        _ = model.runScenario(id: "weather")
        #expect(model.bindings.text(.musicTitle, for: plugin.manifest.id) == "Midnight Groove")
        #expect(model.bindings.text(.weatherLocation, for: plugin.manifest.id) == "Cupertino")

        await runner.stop(preparingForReload: false)

    }

    @Test("Local fixture permission provider grants only declared fixture permissions and excludes host-only privileges")
    @MainActor
    func testLocalFixturePermissionProviderScope() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-fix")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.useLocalFixturePermissionProvider()
        defer { model.stop() }
        try model.start()

        // Declares mediaControl (implies mediaRead), weather, plus excluded privileged permissions.
        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.fixture",
            permissions: [.ipc, .expandedPanel, .mediaControl, .weather, .surfaceOverride, .secrets, .oauth, .files],
            node: MacHooText(.musicTitle)
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.count == 1
        }

        let grants = try #require(model.server.connectedPlugins.first?.grantedPermissions)
        #expect(grants.contains(.ipc))
        #expect(grants.contains(.expandedPanel))
        #expect(grants.contains(.mediaControl))
        #expect(grants.contains(.mediaRead))
        #expect(grants.contains(.weather))

        // Undeclared domains are never granted.
        #expect(!grants.contains(.calendar))
        #expect(!grants.contains(.devices))
        #expect(!grants.contains(.systemStats))

        // Privileged real-host-only permissions are never auto-granted by local fixture provider.
        #expect(!grants.contains(.surfaceOverride))
        #expect(!grants.contains(.secrets))
        #expect(!grants.contains(.oauth))
        #expect(!grants.contains(.files))

        await runner.stop(preparingForReload: false)

    }

    @Test("Projects all closed binding selectors, statuses, branches, anchored media clock, and locale-aware values")
    @MainActor
    func testAllClosedSelectorsStatusesAndBranches() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-all")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.useLocalFixturePermissionProvider()
        defer { model.stop() }
        try model.start()

        let allBindingPermissions: Set<PluginPermission> = [
            .ipc, .expandedPanel,
            .mediaRead, .mediaControl, .systemEvents, .activeApp,
            .weather, .devices, .calendar, .systemStats
        ]
        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.all",
            permissions: allBindingPermissions,
            node: makeComprehensiveBoundTree()
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.count == 1 && model.server.activeSurfaces.count == 1
        }

        let id = plugin.manifest.id
        let enUS = Locale(identifier: "en_US")

        // Before any sample arrives, every domain reports .loading and all boolean conditions are false.
        for domain in MacHooBindingDomain.allCases {

            #expect(model.bindings.status(for: domain, pluginID: id) == .loading)
            #expect(model.bindings.evaluate(.status(domain: domain, state: .loading), for: id) == true)
            #expect(model.bindings.evaluate(.status(domain: domain, state: .available), for: id) == false)

        }
        for condition: MacHooCondition in [.playing, .favorite, .shuffled, .charging, .lowPowerMode, .capsLock, .fullScreen] {

            #expect(model.bindings.evaluate(condition, for: id) == false)

        }

        // Cross-branch authorization succeeds because all domains + mediaControl are effectively granted.
        let surface = try #require(model.server.activeSurfaces.first)
        #expect(model.bindings.authorization(for: surface.node, pluginID: id).isAllowed)

        // Dispatch synthetic deterministic scenarios across all 7 domains.
        #expect(model.runScenario(id: "queue").succeeded)
        #expect(model.runScenario(id: "battery").succeeded)
        #expect(model.runScenario(id: "app").succeeded)
        #expect(model.runScenario(id: "weather").succeeded)
        #expect(model.runScenario(id: "devices").succeeded)
        #expect(model.runScenario(id: "calendar").succeeded)
        #expect(model.runScenario(id: "power").succeeded)

        // Also send Caps Lock event and synthetic PNG artwork bytes for full selector coverage.
        let capsEvent = try HostEventPayload.encode(kind: .capsLockChanged, value: CapsLockEvent(isEnabled: true))
        model.broadcastHostEvent(capsEvent)

        let tinyArtwork = makeSyntheticPNGData(width: 24, height: 24, color: NSColor.systemIndigo)
        let richMedia = MediaPlaybackSnapshot(
            isPlaying: true,
            title: "Midnight Groove",
            artist: "Simulator Trio",
            album: "Fixture Session",
            duration: 200,
            elapsed: 50,
            artworkData: tinyArtwork,
            trackID: "sim-track-01",
            clockAnchorEpoch: SimulatorScenarioCatalog.referenceEpoch,
            playbackRate: 1.0,
            discontinuitySequence: 1,
            isShuffled: true,
            isFavorite: true,
            queue: [
                MediaQueueItem(id: "q1", title: "Track Two", artist: "Simulator Trio", album: "Fixture Session", duration: 180),
                MediaQueueItem(id: "q2", title: "Track Three", artist: "Simulator Quartet", album: "Fixture Session", duration: 210),
                MediaQueueItem(id: "q3", title: "Track Four", artist: "Simulator Quintet", album: "Fixture Session", duration: 195)
            ],
            sessionID: "sim-session-01",
            canFavorite: true,
            canShuffle: true
        )
        model.broadcastHostEvent(try HostEventPayload.encode(kind: .mediaPlayback, value: richMedia))

        // All 7 domains are now .available.
        for domain in MacHooBindingDomain.allCases {

            #expect(model.bindings.status(for: domain, pluginID: id) == .available)
            #expect(model.bindings.evaluate(.status(domain: domain, state: .available), for: id) == true)

        }

        // Verify all 11 MacHooTextSource projections.
        #expect(model.bindings.text(.musicTitle, for: id, locale: enUS) == "Midnight Groove")
        #expect(model.bindings.text(.musicArtist, for: id, locale: enUS) == "Simulator Trio")
        #expect(model.bindings.text(.musicAlbum, for: id, locale: enUS) == "Fixture Session")
        #expect(model.bindings.text(.batteryPercentage, for: id, locale: enUS) == "14%")
        #expect(model.bindings.text(.activeAppName, for: id, locale: enUS) == "Simulator Browser")
        #expect(model.bindings.text(.weatherLocation, for: id, locale: enUS) == "Cupertino")
        #expect(model.bindings.text(.weatherCondition, for: id, locale: enUS) == "Clear")
        let tempC = try #require(model.bindings.text(.temperatureCelsius, for: id, locale: enUS))
        let tempF = try #require(model.bindings.text(.temperatureFahrenheit, for: id, locale: enUS))
        #expect(tempC.contains("20") && tempC.contains("C"))
        #expect(tempF.contains("68") && tempF.contains("F"))
        #expect(model.bindings.text(.cpuPercentage, for: id, locale: enUS) == "86%")
        #expect(model.bindings.text(.memoryPercentage, for: id, locale: enUS) == "68%")

        // Verify both MacHooImageSource projections.
        #expect(model.bindings.artworkData(for: id) == tinyArtwork)
        #expect(model.bindings.activeAppBundleID(for: id) == "com.example.browser")

        // Verify all 3 MacHooSymbolSource projections.
        #expect(model.bindings.symbolName(.playPause, for: id) == "pause.fill")
        #expect(model.bindings.symbolName(.weather, for: id) == "sun.max.fill")
        #expect(model.bindings.symbolName(.battery, for: id).contains("battery"))
        #expect(model.bindings.symbolName(.battery, for: id) == "battery.25percent")

        // Verify all 4 MacHooProgressSource projections including anchored media clock.
        let anchorPlus20 = Date(timeIntervalSince1970: SimulatorScenarioCatalog.referenceEpoch + 20)
        let playbackAt20 = try #require(model.bindings.progress(.playback, for: id, at: anchorPlus20))
        #expect(abs(playbackAt20 - 0.35) < 0.001) // (50 + 20) / 200 = 0.35
        let batteryFrac = try #require(model.bindings.progress(.battery, for: id))
        #expect(abs(batteryFrac - 0.14) < 0.001)
        let cpuFrac = try #require(model.bindings.progress(.cpu, for: id))
        #expect(abs(cpuFrac - 0.86) < 0.001)
        let memFrac = try #require(model.bindings.progress(.memory, for: id))
        #expect(abs(memFrac - (11_200.0 / 16_384.0)) < 0.001)

        // Verify all 3 MacHooListSource projections with strict limit bounds and stable IDs.
        let queueRows = model.bindings.listRows(.queue, limit: 2, for: id, locale: enUS)
        #expect(queueRows.map(\.id) == ["q1", "q2"])
        #expect(queueRows.first?.title == "Track Two")

        let deviceRows = model.bindings.listRows(.devices, limit: 2, for: id, locale: enUS)
        #expect(deviceRows.count == 2)
        #expect(deviceRows.first?.id == "sim-dev-buds")
        #expect(deviceRows.first?.detailSymbolName == nil)
        #expect(deviceRows.last?.id == "sim-dev-kbd")
        #expect(deviceRows.last?.detailSymbolName == "bolt.fill")
        #expect(deviceRows.last?.detail == "64%")

        let calRows = model.bindings.listRows(.calendar, limit: 5, for: id, locale: enUS)
        #expect(calRows.count == 2)
        #expect(calRows.map(\.id).contains("sim-cal-1"))

        // Verify all 7 boolean conditions.
        #expect(model.bindings.evaluate(.playing, for: id) == true)
        #expect(model.bindings.evaluate(.favorite, for: id) == true)
        #expect(model.bindings.evaluate(.shuffled, for: id) == true)
        #expect(model.bindings.evaluate(.charging, for: id) == false) // power scenario sets charging=false, lpm=true
        #expect(model.bindings.evaluate(.lowPowerMode, for: id) == true)
        #expect(model.bindings.evaluate(.capsLock, for: id) == true)
        #expect(model.bindings.evaluate(.fullScreen, for: id) == true)

        // Charging transition flips .charging to true and updates battery symbol to bolt.
        _ = model.runScenario(id: "battery")
        #expect(model.bindings.evaluate(.charging, for: id) == true)
        #expect(model.bindings.symbolName(.battery, for: id).contains("bolt"))
        #expect(model.bindings.symbolName(.battery, for: id) == "battery.100percent.bolt")

        // Invalid binding AST is rejected via validatedBindingRequirements.
        let invalidNode = MacHooViewNode.binding(spec: .when(condition: .playing))
        if case .invalidTree = model.bindings.authorization(for: invalidNode, pluginID: id) {
            // Expected.
        } else {
            Issue.record("Expected invalid binding AST to fail authorization with .invalidTree")
        }

        await runner.stop(preparingForReload: false)

    }

    @Test("Hidden branch or disabled control permission requirement blocks bound surface when grant is missing")
    @MainActor
    func testCrossBranchPermissionValidation() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-branch")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.server.resolvePermissions = { _ in [.ipc, .expandedPanel, .systemEvents, .mediaRead] }
        defer { model.stop() }
        try model.start()

        // Active branch only reads battery, but hidden otherwise branch contains a native control requiring .mediaControl
        // and a weather binding requiring .weather.
        let hiddenBranchTree = MacHooWhen(
            .charging,
            otherwise: MacHooVStack {
                MacHooText(.weatherLocation)
                MacHooPlayPauseButton()
                    .enabled(when: .playing)
            }
        ) {
            MacHooText(.batteryPercentage)
        }

        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.hidden",
            permissions: [.ipc, .expandedPanel, .systemEvents, .mediaRead, .mediaControl, .weather],
            node: .divider
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.count == 1 && model.server.activeSurfaces.count == 1
        }

        let id = plugin.manifest.id
        try await plugin.checkReplacement(hiddenBranchTree, runner: runner, model: model, accepted: false)
        let auth = model.bindings.authorization(for: hiddenBranchTree, pluginID: id)
        if case .missingGrants(let required, let granted) = auth {

            #expect(required == [.systemEvents, .mediaRead, .mediaControl, .weather])
            #expect(granted == [.ipc, .expandedPanel, .systemEvents, .mediaRead])

        } else {

            Issue.record("Expected hidden branch requirements to block surface, got \(auth)")

        }

        // Granting .mediaControl alone still fails because .weather is missing in the hidden branch.
        #expect(model.server.setGrantedPermissions(
            [.ipc, .expandedPanel, .systemEvents, .mediaRead, .mediaControl],
            for: id
        ))
        #expect(!model.bindings.authorization(for: hiddenBranchTree, pluginID: id).isAllowed)
        try await plugin.checkReplacement(hiddenBranchTree, runner: runner, model: model, accepted: false)

        // Granting all cross-branch requirements authorizes the surface.
        #expect(model.server.setGrantedPermissions(
            [.ipc, .expandedPanel, .systemEvents, .mediaRead, .mediaControl, .weather],
            for: id
        ))
        #expect(model.bindings.authorization(for: hiddenBranchTree, pluginID: id).isAllowed)
        try await plugin.checkReplacement(hiddenBranchTree, runner: runner, model: model, accepted: true)

        await runner.stop(preparingForReload: false)

    }

    @Test("Live changes invalidate only relevant bound leaves via fine-grained observation")
    @MainActor
    func testLiveChangesOnlyInvalidateRelevantLeaves() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-leaf")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.useLocalFixturePermissionProvider()
        defer { model.stop() }
        try model.start()

        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.leaves",
            permissions: [.ipc, .expandedPanel, .mediaRead, .mediaControl, .systemEvents, .systemStats, .weather],
            node: MacHooText(.musicTitle)
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) { model.server.connectedPlugins.count == 1 }
        let id = plugin.manifest.id

        // Seed initial state across domains.
        _ = model.runScenario(id: "media")
        _ = model.runScenario(id: "battery")
        _ = model.runScenario(id: "weather")
        model.broadcastHostEvent(try HostEventPayload.encode(
            kind: .systemStatsChanged,
            value: SystemStatsSnapshot(cpuPercent: 25, memoryUsedMB: 8_192, memoryTotalMB: 16_384)
        ))

        // Track individual leaf reads.
        @MainActor
        final class LeafFlag { var fired = false }

        let titleInvalidated    = LeafFlag()
        let favoriteInvalidated = LeafFlag()
        let batteryInvalidated  = LeafFlag()
        let cpuInvalidated      = LeafFlag()
        let memoryInvalidated   = LeafFlag()
        let weatherInvalidated  = LeafFlag()

        withObservationTracking {
            _ = model.bindings.text(.musicTitle, for: id)
        } onChange: {
            MainActor.assumeIsolated { titleInvalidated.fired = true }
        }
        withObservationTracking {
            _ = model.bindings.evaluate(.favorite, for: id)
        } onChange: {
            MainActor.assumeIsolated { favoriteInvalidated.fired = true }
        }
        withObservationTracking {
            _ = model.bindings.text(.batteryPercentage, for: id)
        } onChange: {
            MainActor.assumeIsolated { batteryInvalidated.fired = true }
        }
        withObservationTracking {
            _ = model.bindings.text(.cpuPercentage, for: id)
        } onChange: {
            MainActor.assumeIsolated { cpuInvalidated.fired = true }
        }
        withObservationTracking {
            _ = model.bindings.text(.memoryPercentage, for: id)
        } onChange: {
            MainActor.assumeIsolated { memoryInvalidated.fired = true }
        }
        withObservationTracking {
            _ = model.bindings.text(.weatherLocation, for: id)
        } onChange: {
            MainActor.assumeIsolated { weatherInvalidated.fired = true }
        }

        // 1. Update ONLY CPU percentage (memory unchanged) -> ONLY cpu leaf invalidates!
        model.broadcastHostEvent(try HostEventPayload.encode(
            kind: .systemStatsChanged,
            value: SystemStatsSnapshot(cpuPercent: 61, memoryUsedMB: 8_192, memoryTotalMB: 16_384)
        ))
        #expect(cpuInvalidated.fired == true)
        #expect(memoryInvalidated.fired == false)
        #expect(titleInvalidated.fired == false)
        #expect(favoriteInvalidated.fired == false)
        #expect(batteryInvalidated.fired == false)
        #expect(weatherInvalidated.fired == false)

        // 2. Toggle favorite natively -> ONLY favorite leaf invalidates (not title, battery, memory, weather)!
        let toggleResult = model.bindings.performNativeToggle(.favorite, desiredValue: false, for: id)
        #expect(toggleResult.status == .confirmed)
        #expect(favoriteInvalidated.fired == true)
        #expect(titleInvalidated.fired == false)
        #expect(batteryInvalidated.fired == false)
        #expect(memoryInvalidated.fired == false)
        #expect(weatherInvalidated.fired == false)

        // 3. Battery update -> ONLY battery leaf invalidates!
        model.broadcastHostEvent(try HostEventPayload.encode(
            kind: .batteryChanged,
            value: SystemBatterySnapshot(percentage: 77, isCharging: true)
        ))
        #expect(batteryInvalidated.fired == true)
        #expect(titleInvalidated.fired == false)
        #expect(memoryInvalidated.fired == false)
        #expect(weatherInvalidated.fired == false)

        await runner.stop(preparingForReload: false)

    }

    @Test("Native simulator-only actions and explicit toggles mutate simulator media state without touching real players or plugin actions")
    @MainActor
    func testNativeSimulatorActionsAndToggles() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-ctrl")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.useLocalFixturePermissionProvider()
        defer { model.stop() }
        try model.start()

        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.controls",
            permissions: [.ipc, .expandedPanel, .mediaRead, .mediaControl],
            node: MacHooVStack {
                MacHooText(.musicTitle)
                MacHooPlayPauseButton()
                MacHooViewNode.binding(spec: .action(command: .nextTrack, title: "Next"))
                MacHooViewNode.binding(spec: .action(command: .previousTrack, title: "Previous"))
                MacHooViewNode.binding(spec: .toggle(control: .favorite, title: "Favorite"))
                MacHooViewNode.binding(spec: .toggle(control: .shuffle, title: "Shuffle"))
            }
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) { model.server.connectedPlugins.count == 1 }
        let id = plugin.manifest.id

        // Before media is loaded, controls are rejected cleanly.
        #expect(model.bindings.canPerformNativeMediaControl(for: id) == false)
        #expect(model.bindings.performNativeAction(.playPause, for: id).status == .rejected)
        #expect(model.bindings.performNativeToggle(.favorite, desiredValue: true, for: id).status == .rejected)

        // Load queue scenario (playing, elapsed=58, 3 upcoming queue items).
        #expect(model.runScenario(id: "queue").succeeded)
        #expect(model.bindings.canPerformNativeMediaControl(for: id) == true)
        #expect(model.bindings.evaluate(.playing, for: id) == true)

        var receivedResults: [MediaCommandResult] = []
        let sub = runner.capabilities.onCommandResult.connect { receivedResults.append($0) }
        defer { sub.disconnect() }

        // 1. playPause -> pauses track and broadcasts confirmed readback over real IPC.
        let pauseRes = model.bindings.performNativeAction(.playPause, for: id)
        #expect(pauseRes.status == .confirmed)
        #expect(model.bindings.evaluate(.playing, for: id) == false)
        #expect(model.bindings.symbolName(.playPause, for: id) == "play.fill")

        // 2. Explicit toggles carry desired Bool values.
        #expect(model.bindings.performNativeToggle(.favorite, desiredValue: false, for: id).status == .confirmed)
        #expect(model.bindings.toggleValue(.favorite, for: id) == false)
        #expect(model.bindings.performNativeToggle(.shuffle, desiredValue: true, for: id).status == .confirmed)
        #expect(model.bindings.toggleValue(.shuffle, for: id) == true)

        // 3. nextTrack promotes first queue item ("Track Two") and shrinks queue from 3 -> 2.
        let nextRes = model.bindings.performNativeAction(.nextTrack, for: id)
        #expect(nextRes.status == .confirmed)
        #expect(model.bindings.text(.musicTitle, for: id) == "Track Two")
        #expect(model.bindings.listRows(.queue, limit: 5, for: id).count == 2)

        // 4. previousTrack immediately after (elapsed < 3s) pops history back to "Midnight Groove" & restores queue.
        let prevRes = model.bindings.performNativeAction(.previousTrack, for: id)
        #expect(prevRes.status == .confirmed)
        #expect(model.bindings.text(.musicTitle, for: id) == "Midnight Groove")
        #expect(model.bindings.listRows(.queue, limit: 5, for: id).count == 3)

        // Confirm real IPC delivered the updated playback & confirmed command results without calling plugin.handleAction.
        try await waitUntil(timeoutSeconds: 2.0) {
            receivedResults.count >= 5 && runner.capabilities.currentPlayback?.isShuffled == true
        }
        #expect(plugin.receivedActionIDs.isEmpty)

        // Revoking .mediaControl blocks native controls immediately.
        #expect(model.server.setGrantedPermissions([.ipc, .expandedPanel, .mediaRead], for: id))
        #expect(model.bindings.canPerformNativeMediaControl(for: id) == false)
        #expect(model.bindings.performNativeAction(.playPause, for: id).status == .rejected)
        #expect(model.bindings.performNativeToggle(.shuffle, desiredValue: false, for: id).status == .rejected)

        await runner.stop(preparingForReload: false)

    }

    @Test("Targeted startup scenario replay, cross-plugin isolation, reload reset, and revocation prevent any state leakage")
    @MainActor
    func testIsolationReloadRevocationAndStartupReplay() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-iso")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.useLocalFixturePermissionProvider()
        model.startupScenarioID = "media-playing"
        defer { model.stop() }
        try model.start()

        // Connect Plugin A (has mediaRead) -> receives targeted startupScenarioID on ready.
        let pluginA = BoundSurfaceTestPlugin(
            id: "com.example.bind.alpha",
            permissions: [.ipc, .expandedPanel, .mediaRead, .mediaControl, .weather],
            node: MacHooText(.musicTitle)
        )
        let runnerA = MacHooOutOfProcessRunner(
            plugin: pluginA,
            socketURL: socketURL,
            generation: 1,
            storage: InMemoryPluginStorage(pluginID: pluginA.manifest.id)
        )
        try await runnerA.start()
        try await waitUntil(timeoutSeconds: 2.0) {
            model.bindings.text(.musicTitle, for: pluginA.manifest.id) == "Midnight Groove"
        }

        // Disable startupScenarioID before connecting Plugin B so we prove Plugin A's targeted state never leaks to Plugin B.
        model.startupScenarioID = nil
        let pluginB = BoundSurfaceTestPlugin(
            id: "com.example.bind.beta",
            permissions: [.ipc, .expandedPanel, .mediaRead, .weather],
            node: MacHooText(.musicTitle)
        )
        let runnerB = MacHooOutOfProcessRunner(
            plugin: pluginB,
            socketURL: socketURL,
            generation: 1,
            storage: InMemoryPluginStorage(pluginID: pluginB.manifest.id)
        )
        try await runnerB.start()
        defer { Task { @MainActor in await runnerB.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) { model.server.connectedPlugins.count == 2 }
        #expect(model.bindings.status(for: .mediaRead, pluginID: pluginB.manifest.id) == .loading)
        #expect(model.bindings.text(.musicTitle, for: pluginB.manifest.id) == nil)

        // Targeted weather event for Plugin B must not leak to Plugin A.
        let targetedWeather = try HostEventPayload.encode(
            kind: .weather,
            value: WeatherSnapshot(
                locationName: "Isolated Beta City",
                temperatureCelsius: 15,
                conditionSymbol: "cloud.rain.fill",
                conditionSummary: "Rain"
            ),
            targetPluginID: pluginB.manifest.id
        )
        model.broadcastHostEvent(targetedWeather)
        #expect(model.bindings.text(.weatherLocation, for: pluginB.manifest.id) == "Isolated Beta City")
        #expect(model.bindings.text(.weatherLocation, for: pluginA.manifest.id) == nil)

        // Native action on Plugin A must not mutate Plugin B.
        #expect(model.bindings.performNativeAction(.playPause, for: pluginA.manifest.id).status == .confirmed)
        #expect(model.bindings.status(for: .mediaRead, pluginID: pluginB.manifest.id) == .loading)

        // Synchronous revoke + re-grant on Plugin A must wipe pre-revocation media data without leaking it back.
        #expect(model.server.setGrantedPermissions([.ipc, .expandedPanel, .weather], for: pluginA.manifest.id))
        #expect(model.server.setGrantedPermissions([.ipc, .expandedPanel, .mediaRead, .mediaControl, .weather], for: pluginA.manifest.id))
        #expect(model.bindings.text(.musicTitle, for: pluginA.manifest.id) == nil)
        #expect(model.bindings.status(for: .mediaRead, pluginID: pluginA.manifest.id) == .loading)

        // Reload Plugin A (generation 1 -> generation 2) with startupScenarioID restored -> replays cleanly into gen 2.
        model.broadcastHostEvent(try HostEventPayload.encode(
            kind: .weather,
            value: WeatherSnapshot(locationName: "Gen1 Only", temperatureCelsius: 10, conditionSymbol: "cloud", conditionSummary: "Cloudy"),
            targetPluginID: pluginA.manifest.id
        ))
        #expect(model.bindings.text(.weatherLocation, for: pluginA.manifest.id) == "Gen1 Only")

        model.startupScenarioID = "media-playing"
        await runnerA.stop(preparingForReload: true)

        let pluginAGen2 = BoundSurfaceTestPlugin(
            id: pluginA.manifest.id,
            permissions: pluginA.manifest.requiredPermissions,
            node: MacHooText(.musicTitle)
        )
        let runnerAGen2 = MacHooOutOfProcessRunner(
            plugin: pluginAGen2,
            socketURL: socketURL,
            generation: 2,
            storage: InMemoryPluginStorage(pluginID: pluginA.manifest.id)
        )
        try await runnerAGen2.start()
        defer { Task { @MainActor in await runnerAGen2.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) {
            model.bindings.text(.musicTitle, for: pluginA.manifest.id) == "Midnight Groove"
        }
        // Generation 1 weather must NOT survive reload into generation 2!
        #expect(model.bindings.text(.weatherLocation, for: pluginA.manifest.id) == nil)
        #expect(model.bindings.status(for: .weather, pluginID: pluginA.manifest.id) == .loading)
        // Plugin B was never disturbed by Plugin A's reload or targeted replay.
        #expect(model.bindings.text(.weatherLocation, for: pluginB.manifest.id) == "Isolated Beta City")
        #expect(model.bindings.text(.musicTitle, for: pluginB.manifest.id) == nil)

        await runnerAGen2.stop(preparingForReload: false)
        await runnerB.stop(preparingForReload: false)

    }

    @Test("Display sleep, screen lock, provider loss, and malformed payloads invalidate bindings with distinct statuses")
    @MainActor
    func testDisplayLockAndProviderLossInvalidation() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-inv")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.useLocalFixturePermissionProvider()
        defer { model.stop() }
        try model.start()

        // Intentionally omit .systemEvents from Plugin A to verify host display/lock invalidation still protects bound views!
        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.invalidation",
            permissions: [.ipc, .expandedPanel, .mediaRead, .weather, .devices, .calendar],
            node: MacHooVStack {
                MacHooText(.musicTitle)
                MacHooText(.weatherLocation)
            }
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) { model.server.connectedPlugins.count == 1 }
        let id = plugin.manifest.id

        // Populate media, weather, devices, calendar.
        #expect(model.runScenario(id: "media").succeeded)
        #expect(model.runScenario(id: "weather").succeeded)
        #expect(model.runScenario(id: "devices").succeeded)
        #expect(model.runScenario(id: "calendar").succeeded)
        #expect(model.bindings.text(.musicTitle, for: id) == "Midnight Groove")
        #expect(model.bindings.text(.weatherLocation, for: id) == "Cupertino")
        #expect(!model.bindings.listRows(.devices, limit: 4, for: id).isEmpty)
        #expect(!model.bindings.listRows(.calendar, limit: 4, for: id).isEmpty)

        // 1. Provider loss clears providers and transitions them explicitly to .empty (distinct from .loading/.failed).
        #expect(model.runScenario(id: "provider-loss").succeeded)
        for domain: MacHooBindingDomain in [.mediaRead, .weather, .devices, .calendar] {

            #expect(model.bindings.status(for: domain, pluginID: id) == .empty)
            #expect(model.bindings.evaluate(.status(domain: domain, state: .empty), for: id) == true)

        }
        #expect(model.bindings.text(.musicTitle, for: id) == nil)
        #expect(model.bindings.text(.weatherLocation, for: id) == nil)
        #expect(model.bindings.listRows(.devices, limit: 4, for: id).isEmpty)
        #expect(model.bindings.listRows(.calendar, limit: 4, for: id).isEmpty)

        // 2. Malformed event payload transitions that domain cleanly to .failed.
        model.broadcastHostEvent(HostEventPayload(kind: .weather, data: Data("not-valid-json".utf8)))
        #expect(model.bindings.status(for: .weather, pluginID: id) == .failed)
        #expect(model.bindings.evaluate(.status(domain: .weather, state: .failed), for: id) == true)

        // 3. Re-populate and verify screen lock + display sleep cycle invalidates ALL cached domains back to .loading.
        #expect(model.runScenario(id: "media").succeeded)
        #expect(model.runScenario(id: "weather").succeeded)
        #expect(model.bindings.status(for: .mediaRead, pluginID: id) == .available)
        #expect(model.bindings.status(for: .weather, pluginID: id) == .available)

        #expect(model.runScenario(id: "sleep-lock").succeeded)
        // Even after unlock/wake completes in sleep-lock, stale pre-lock samples must stay invalidated (.loading).
        #expect(model.bindings.status(for: .mediaRead, pluginID: id) == .loading)
        #expect(model.bindings.status(for: .weather, pluginID: id) == .loading)
        #expect(model.bindings.text(.musicTitle, for: id) == nil)
        #expect(model.bindings.text(.weatherLocation, for: id) == nil)

        // Verify standalone display sleep also invalidates fresh samples and suppresses stray events until wake.
        #expect(model.runScenario(id: "weather").succeeded)
        #expect(model.bindings.text(.weatherLocation, for: id) == "Cupertino")
        model.broadcastHostEvent(try HostEventPayload.encode(kind: .displaySleepChanged, value: true))
        #expect(model.bindings.status(for: .weather, pluginID: id) == .loading)
        #expect(model.bindings.text(.weatherLocation, for: id) == nil)
        #expect(model.runScenario(id: "weather").succeeded)
        #expect(model.bindings.status(for: .weather, pluginID: id) == .loading)
        #expect(model.bindings.text(.weatherLocation, for: id) == nil)
        model.broadcastHostEvent(try HostEventPayload.encode(kind: .displaySleepChanged, value: false))
        #expect(model.runScenario(id: "weather").succeeded)
        #expect(model.bindings.text(.weatherLocation, for: id) == "Cupertino")

        await runner.stop(preparingForReload: false)

    }

    @Test("Inspector structurally redacts .binding AST nodes across all branches without leaking labels or live data")
    @MainActor
    func testInspectorStructurallyRedactedBindingAST() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-ast")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL, inspectOnStart: true)
        model.useLocalFixturePermissionProvider()
        defer { model.stop() }
        try model.start()

        let canaryActionLabel = "CANARY_SECRET_PLAY_LABEL"
        let canaryToggleLabel = "CANARY_SECRET_FAV_LABEL"
        let canaryTrackTitle  = "CANARY_PRIVATE_TRACK_TITLE"
        let canaryCity        = "CANARY_HOME_CITY"

        let boundTree = MacHooWhen(
            .playing,
            otherwise: MacHooVStack {
                MacHooText(.weatherLocation).keyed("weather-loc")
                MacHooViewNode.binding(spec: .list(source: .calendar, limit: 3))
            }
        ) {
            MacHooVStack {
                MacHooImage(.musicArtwork, size: 40, cornerRadius: 8).keyed("art")
                MacHooText(.musicTitle, style: .headline)
                MacHooProgress(.playback)
                MacHooViewNode.binding(spec: .symbol(source: .playPause, size: 16))
                MacHooViewNode.binding(spec: .action(command: .playPause, title: canaryActionLabel))
                    .enabled(when: .status(domain: .mediaRead, state: .available))
                    .tint(when: .favorite, active: .positive, inactive: .secondary)
                MacHooViewNode.binding(spec: .toggle(control: .favorite, title: canaryToggleLabel))
            }
        }

        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.inspector",
            permissions: [.ipc, .expandedPanel, .mediaRead, .mediaControl, .weather, .calendar],
            node: boundTree
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) { model.server.activeSurfaces.count == 1 }

        // Push live canary values and invoke a native action while inspector is open.
        model.broadcastHostEvent(try HostEventPayload.encode(
            kind: .mediaPlayback,
            value: MediaPlaybackSnapshot(isPlaying: true, title: canaryTrackTitle, artist: "Canary Artist", duration: 180, elapsed: 20)
        ))
        model.broadcastHostEvent(try HostEventPayload.encode(
            kind: .weather,
            value: WeatherSnapshot(locationName: canaryCity, temperatureCelsius: 22, conditionSymbol: "sun.max.fill", conditionSummary: "Sunny")
        ))
        _ = model.bindings.performNativeAction(.playPause, for: plugin.manifest.id)

        model.inspector.refreshNow()
        let surface = try #require(model.inspector.surfaces.first)
        let tree    = surface.nodeTree

        // Keyed IDs from BOTH active and alternate branches must be discovered.
        #expect(tree.keyedIDs.contains("art"))
        #expect(tree.keyedIDs.contains("weather-loc"))
        #expect(tree.hasRedactedContent == true)

        // Binding domains across both branches and media control requirement must be reported structurally.
        #expect(surface.bindingDomains == [.calendar, .mediaRead, .weather])
        #expect(surface.requiresMediaControl == true)

        let bindingNodes = tree.nodes.filter { $0.kind == "binding" }
        #expect(bindingNodes.count >= 8)

        let allOutput = ([
            tree.nodes.flatMap { [$0.kind, $0.keyedID ?? ""] + $0.structuralBadges },
            model.inspector.events.map(\.redactedSummary),
            model.inspector.errors.map(\.redactedMessage)
        ].flatMap { $0 }).joined(separator: "\n")

        #expect(allOutput.contains("domain=mediaRead"))
        #expect(allOutput.contains("domain=weather"))
        #expect(allOutput.contains("domain=calendar"))
        #expect(allOutput.contains("requiresMediaControl"))
        #expect(allOutput.contains("command=playPause"))
        #expect(allOutput.contains("control=favorite"))
        #expect(allOutput.contains("[label redacted]"))

        for canary in [canaryActionLabel, canaryToggleLabel, canaryTrackTitle, canaryCity] {

            #expect(!allOutput.contains(canary), "Inspector output leaked canary '\(canary)'")

        }

        await runner.stop(preparingForReload: false)

    }

}

// MARK: - Native Offscreen Dynamic Island & Hardware Notch Rendering Tests

@Suite("Simulator typed bindings native offscreen renders")
struct SimulatorBoundOffscreenVisualTests {

    @Test("Renders authorized and revoked bound surfaces natively on Dynamic Island (camera keepout clear) and Hardware Notch")
    @MainActor
    func testBoundSurfaceOffscreenRenders() async throws {

        let tempDir = try makeTempDir(prefix: "mh-bind-vis")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appending(path: "s.sock")

        let model = MacHooSimulatorModel(socketURL: socketURL)
        model.useLocalFixturePermissionProvider()
        defer { model.stop() }
        try model.start()

        let artwork = makeSyntheticPNGData(width: 96, height: 96, color: NSColor.systemTeal)

        // Dynamic Island banner tree flanking the top-center 70x31 camera pill and placing text below it.
        let islandBannerNode = MacHooViewNode.cameraKeepoutRow(
            leading: MacHooHStack(spacing: 8) {
                MacHooImage(.musicArtwork, size: 34, cornerRadius: 8)
                MacHooViewNode.binding(spec: .symbol(source: .weather, size: 15, color: .warning))
                MacHooText(.temperatureCelsius, style: .caption, weight: .semibold, color: .primary)
            },
            centerBelowCamera: MacHooVStack(spacing: 2, alignment: .center) {
                MacHooText(.musicTitle, style: .subheadline, weight: .semibold, color: .primary)
                MacHooHStack(spacing: 6) {
                    MacHooText(.musicArtist, style: .caption, weight: .medium, color: .secondary)
                    MacHooText(.batteryPercentage, style: .caption, weight: .medium, color: .positive)
                }
            },
            trailing: MacHooHStack(spacing: 6) {
                MacHooViewNode.binding(spec: .symbol(source: .battery, size: 14, color: .positive))
                MacHooViewNode.binding(spec: .symbol(source: .playPause, size: 14, color: .primary))
                    .tint(when: .playing, active: .accent, inactive: .secondary)
            }
        )

        // Expanded panel tree exercising text, progress, lists, conditions, actions, and toggles.
        let expandedBoundNode = makeComprehensiveBoundTree()
        let compactExpandedBoundNode = makeCompactExpandedBoundTree()

        let plugin = BoundSurfaceTestPlugin(
            id: "com.example.bind.visual",
            permissions: [
                .ipc, .expandedPanel,
                .mediaRead, .mediaControl, .systemEvents, .activeApp,
                .weather, .devices, .calendar, .systemStats
            ],
            node: expandedBoundNode
        )
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socketURL,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id)
        )
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(preparingForReload: false) } }

        try await waitUntil(timeoutSeconds: 2.0) {
            model.server.connectedPlugins.count == 1 && model.server.activeSurfaces.count == 1
        }

        let id = plugin.manifest.id
        #expect(model.runScenario(id: "queue").succeeded)
        #expect(model.runScenario(id: "battery").succeeded)
        #expect(model.runScenario(id: "app").succeeded)
        #expect(model.runScenario(id: "weather").succeeded)
        #expect(model.runScenario(id: "devices").succeeded)
        #expect(model.runScenario(id: "calendar").succeeded)
        #expect(model.runScenario(id: "power").succeeded)
        model.broadcastHostEvent(try HostEventPayload.encode(
            kind: .mediaPlayback,
            value: MediaPlaybackSnapshot(
                isPlaying: true,
                title: "Midnight Groove",
                artist: "Simulator Trio",
                album: "Fixture Session",
                duration: 214,
                elapsed: 64,
                artworkData: artwork,
                trackID: "sim-track-01",
                clockAnchorEpoch: SimulatorScenarioCatalog.referenceEpoch,
                playbackRate: 1.0,
                isShuffled: false,
                isFavorite: true,
                queue: [
                    MediaQueueItem(id: "sim-q-1", title: "Track Two", artist: "Simulator Trio", duration: 198),
                    MediaQueueItem(id: "sim-q-2", title: "Track Three", artist: "Simulator Trio", duration: 245)
                ]
            )
        ))

        // 1. Dynamic Island banner with camera cutout guide + strict pixel keepout clearance verification.
        let islandBannerView = MacHooNotchPreview(
            surfaceKind: .dynamicIsland,
            tier: .banner,
            showCameraGuide: true,
            prefersReducedMotion: false
        ) {
            MacHooNodeRendererView(node: islandBannerNode, pluginID: id, bindings: model.bindings) { _, _ in }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        let islandBannerImage = try renderSwiftUI(islandBannerView, size: CGSize(width: 456, height: 132), scale: 2)
        #expect(islandBannerImage.width == 912)
        #expect(islandBannerImage.height == 264)

        let keepoutArtifact = try MacHooSnapshotRenderer.render(
            MacHooNodeRendererView(node: islandBannerNode, pluginID: id, bindings: model.bindings) { _, _ in }
                .padding(.horizontal, 16)
                .padding(.vertical, 8),
            size: CGSize(width: 408, height: 84),
            environment: HostEnvironmentInfo(surfaceKind: .dynamicIsland, cameraCutout: .standardPill),
            scale: 2
        )
        try MacHooSnapshotRenderer.assertCameraKeepoutClearance(
            in: keepoutArtifact,
            surfaceWidth: 408,
            cutout: .standardPill
        )

        // 2. Dynamic Island expanded bound panel with camera guide.
        let islandExpandedView = MacHooNotchPreview(
            surfaceKind: .dynamicIsland,
            tier: .expanded,
            showCameraGuide: true,
            prefersReducedMotion: false
        ) {
            MacHooNodeRendererView(node: compactExpandedBoundNode, pluginID: id, bindings: model.bindings) { _, _ in }
                .padding(.top, 38)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        .overlay(alignment: .bottom) { bindingFixtureCaption }
        let islandExpandedImage = try renderAppKitHosted(islandExpandedView, size: CGSize(width: 468, height: 228), scale: 2)
        #expect(islandExpandedImage.width == 936)
        assertActiveControlColorsAndRetinaSharpness(in: islandExpandedImage)
        // Exercise the 1x capture path on Retina development machines as well as virtual displays.
        if (NSScreen.main?.backingScaleFactor ?? 1) > 1 {

            let virtualDisplay = try renderAppKitHosted(
                islandExpandedView, size: CGSize(width: 468, height: 228), scale: 2, backingScale: 1
            )
            #expect(virtualDisplay.width == 936 && virtualDisplay.height == 456)
            assertActiveControlColorsAndRetinaSharpness(in: virtualDisplay)

        }

        // 3. Hardware Notch expanded bound panel with fixed hardware-notch guide.
        let notchExpandedView = MacHooNotchPreview(
            surfaceKind: .hardwareNotch,
            tier: .expanded,
            showCameraGuide: true,
            prefersReducedMotion: false
        ) {
            MacHooNodeRendererView(node: compactExpandedBoundNode, pluginID: id, bindings: model.bindings) { _, _ in }
                .padding(.top, 38)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        .overlay(alignment: .bottom) { bindingFixtureCaption }
        let notchExpandedImage = try renderAppKitHosted(notchExpandedView, size: CGSize(width: 488, height: 244), scale: 2)
        #expect(notchExpandedImage.width == 976)

        // 4. Full MacHooSimulatorView with live bound surface + open Inspector (Surfaces tab showing redacted .binding AST).
        model.previewMode = .surfaces
        model.isInspectorVisible = true
        model.inspector.selectedTab = .surfaces
        model.inspector.refreshNow()
        let fullSimulatorAuthorized = try renderAppKitHosted(
            MacHooSimulatorView(model: model),
            size: CGSize(width: 1180, height: 680),
            scale: 2
        )
        #expect(fullSimulatorAuthorized.width == 2360)

        #expect(model.bindings.symbolName(.playPause, for: id) == "pause.fill")
        #expect(model.bindings.performNativeAction(.playPause, for: id).status == .confirmed)
        #expect(model.bindings.symbolName(.playPause, for: id) == "play.fill")
        let pausedImage = try renderAppKitHosted(islandExpandedView, size: CGSize(width: 468, height: 228), scale: 2)
        #expect(pausedImage.width == islandExpandedImage.width)

        // 5. Revoked state render: revoking .weather blocks the bound surface cleanly without leaking values.
        #expect(model.server.setGrantedPermissions(
            [.ipc, .expandedPanel, .mediaRead, .mediaControl, .systemEvents, .activeApp, .devices, .calendar, .systemStats],
            for: id
        ))
        let revokedIslandView = MacHooNotchPreview(
            surfaceKind: .dynamicIsland,
            tier: .banner,
            showCameraGuide: true,
            prefersReducedMotion: false
        ) {
            MacHooNodeRendererView(node: islandBannerNode, pluginID: id, bindings: model.bindings) { _, _ in }
                .padding(.top, 36)
                .padding(.horizontal, 16)
        }
        let revokedImage = try renderSwiftUI(revokedIslandView, size: CGSize(width: 456, height: 132), scale: 2)
        #expect(revokedImage.width == 912)

        if let captureDir = ProcessInfo.processInfo.environment["MACHOO_SIM_CAPTURE_DIR"], !captureDir.isEmpty {

            let base = URL(fileURLWithPath: captureDir, isDirectory: true)
            try savePNG(islandBannerImage, to: base.appending(path: "bindings_island_banner.png"))
            try savePNG(islandExpandedImage, to: base.appending(path: "bindings_island_expanded.png"))
            try savePNG(pausedImage, to: base.appending(path: "bindings_island_paused.png"))
            try savePNG(notchExpandedImage, to: base.appending(path: "bindings_notch_expanded.png"))
            try savePNG(fullSimulatorAuthorized, to: base.appending(path: "bindings_simulator_inspector.png"))
            try savePNG(revokedImage, to: base.appending(path: "bindings_island_revoked.png"))

        }

        await runner.stop(preparingForReload: false)

    }

}

// MARK: - Private Test Fixtures & Helpers

@MainActor
private var bindingFixtureCaption: some View {

    Text("SDK binding test · Synthetic data · Camera guide on")
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.bottom, 6)

}

private func makeCompactExpandedBoundTree() -> MacHooViewNode {

    MacHooVStack(spacing: 6) {
        MacHooHStack(spacing: 8) {
            MacHooImage(.musicArtwork, size: 30, cornerRadius: 6)
            MacHooVStack(spacing: 1) {
                MacHooText(.musicTitle, style: .subheadline, weight: .semibold)
                MacHooText(.musicArtist, style: .caption, color: .secondary)
            }
            MacHooSpacer()
            MacHooViewNode.binding(spec: .symbol(source: .weather, size: 14, color: .warning))
            MacHooText(.temperatureCelsius, style: .caption, weight: .semibold)
        }
        MacHooProgress(.playback, color: .accent)
        MacHooHStack(spacing: 6) {
            MacHooViewNode.binding(spec: .action(command: .previousTrack, title: "Prev"))
            MacHooPlayPauseButton()
                .enabled(when: .status(domain: .mediaRead, state: .available))
            MacHooViewNode.binding(spec: .action(command: .nextTrack, title: "Next"))
            MacHooViewNode.binding(spec: .toggle(control: .favorite, title: "Fav"))
                .tint(when: .favorite, active: .positive, inactive: .secondary)
        }
        MacHooHStack(spacing: 10) {
            MacHooViewNode.binding(spec: .list(source: .devices, limit: 1))
            MacHooViewNode.binding(spec: .list(source: .calendar, limit: 1))
        }
    }

}

private func makeComprehensiveBoundTree() -> MacHooViewNode {

    MacHooVStack(spacing: 6) {
        MacHooHStack(spacing: 8) {
            MacHooImage(.musicArtwork, size: 32, cornerRadius: 6)
            MacHooVStack(spacing: 2) {
                MacHooText(.musicTitle, style: .subheadline, weight: .semibold)
                MacHooText(.musicArtist, style: .caption, color: .secondary)
            }
            MacHooSpacer()
            MacHooViewNode.binding(spec: .symbol(source: .weather, size: 14, color: .warning))
            MacHooText(.temperatureCelsius, style: .caption, weight: .semibold)
        }
        MacHooProgress(.playback, color: .accent)
        MacHooHStack(spacing: 6) {
            MacHooViewNode.binding(spec: .action(command: .previousTrack, title: "Prev"))
            MacHooPlayPauseButton()
                .enabled(when: .status(domain: .mediaRead, state: .available))
            MacHooViewNode.binding(spec: .action(command: .nextTrack, title: "Next"))
            MacHooViewNode.binding(spec: .toggle(control: .favorite, title: "Fav"))
                .tint(when: .favorite, active: .positive, inactive: .secondary)
        }
        MacHooWhen(
            .status(domain: .devices, state: .available),
            otherwise: MacHooText(.activeAppName, style: .caption, color: .secondary)
        ) {
            MacHooHStack(spacing: 8) {
                MacHooViewNode.binding(spec: .list(source: .devices, limit: 2))
                MacHooVStack(spacing: 2) {
                    MacHooText(.cpuPercentage, style: .caption)
                    MacHooProgress(.cpu, color: .warning)
                }
            }
        }
        MacHooWhen(.status(domain: .calendar, state: .available)) {
            MacHooViewNode.binding(spec: .list(source: .calendar, limit: 1))
        }
    }

}

private func makeSyntheticPNGData(width: Int, height: Int, color: NSColor) -> Data {

    let image = NSImage(size: NSSize(width: width, height: height))
    image.lockFocus()
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    image.unlockFocus()
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:])
    else {

        return Data()

    }
    return png

}

private func makeTempDir(prefix: String) throws -> URL {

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
private func assertActiveControlColorsAndRetinaSharpness(in image: CGImage) {

    let width       = image.width
    let height      = image.height
    let bytesPerRow = width * 4
    // The context retains its own backing store throughout both scans.
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let storage = context.data else {

        Issue.record("Failed to allocate pixel inspection context.")
        return

    }
    defer { withExtendedLifetime(context) {} }
    let pixels = storage.assumingMemoryBound(to: UInt8.self)
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

    var blueProgressPixels = 0
    var greenTogglePixels  = 0
    var strongestGreen = (0, 0, 0)
    // Scan the progress bar and transport/toggle rows below the artwork row so cyan artwork never matches.
    let controlTop    = min(height, Int(Double(height) * 0.42))
    let controlBottom = min(height, Int(Double(height) * 0.68))
    for y in controlTop..<controlBottom {

        for x in 0..<width {

            let offset = y * bytesPerRow + x * 4
            let r      = Int(pixels[offset])
            let g      = Int(pixels[offset + 1])
            let b      = Int(pixels[offset + 2])
            if g - max(r, b) > strongestGreen.1 - max(strongestGreen.0, strongestGreen.2) {

                strongestGreen = (r, g, b)

            }
            if b > 180 && (b - r) > 150 && (b - g) > 60 { blueProgressPixels += 1 }
            if g > 150 && (g - r) > 80 && (g - b) > 60 { greenTogglePixels += 1 }

        }

    }
    #expect(blueProgressPixels >= 200, "Expected active blue ProgressView pixels, found \(blueProgressPixels)")
    #expect(
        greenTogglePixels >= 100,
        "Expected active green Toggle pixels, found \(greenTogglePixels), strongest RGB \(strongestGreen)"
    )

    // Verify native 2x Retina text sharpness in the title band (1x upscaled text smears adjacent pixel jumps).
    var sharpTextEdges = 0
    var maximumJump    = 0
    let titleTop       = min(height, Int(Double(height) * 0.25))
    let titleBottom    = min(height, Int(Double(height) * 0.40))
    for y in titleTop..<titleBottom {

        for x in 0..<max(0, width - 1) {

            let o0 = y * bytesPerRow + x * 4
            let o1 = o0 + 4
            let jump = abs(Int(pixels[o1]) - Int(pixels[o0]))
            maximumJump = max(maximumJump, jump)
            if jump >= 180 { sharpTextEdges += 1 }

        }

    }
    #expect(
        sharpTextEdges >= 80,
        "Expected sharp 2x Retina headline glyph edges, found \(sharpTextEdges), maximum jump \(maximumJump)"
    )

}

@MainActor
private func applyBackingScale(_ scale: CGFloat, to layer: CALayer?) {

    guard let layer else { return }
    if layer.contentsScale != scale {

        layer.contentsScale = scale
        layer.rasterizationScale = scale
        // Invalidate backing stores only. Forcing a redraw on image-only layers erases their SF Symbols.
        if layer.delegate is NSView {

            layer.setNeedsDisplay()
            layer.displayIfNeeded()

        }

    }
    layer.sublayers?.forEach { applyBackingScale(scale, to: $0) }

}

@MainActor
private func renderAppKitHosted<Content: View>(
    _ view: Content,
    size: CGSize,
    scale: CGFloat,
    backingScale: CGFloat = NSScreen.main?.backingScaleFactor ?? 1
) throws -> CGImage {

    // Native controls consult the window's active appearance and scale independently of SwiftUI.
    _ = NSApplication.shared
    let bounds = NSRect(origin: .zero, size: size)
    let window = PresentationOffscreenKeyWindow(
        contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    defer {

        #expect(!window.isVisible)
        window.contentView = nil
        window.close()

    }
    let hosting = NSHostingView(
        rootView: view
            .frame(width: size.width, height: size.height)
            .background(Color(white: 0.14))
            .environment(\.colorScheme, .dark)
            .accentColor(.blue)
            .environment(\.controlActiveState, .key)
            .environment(\.displayScale, scale)
    )
    hosting.sizingOptions = []
    window.contentView = hosting
    hosting.appearance    = NSAppearance(named: .darkAqua)
    hosting.wantsLayer    = true
    hosting.layer?.backgroundColor = NSColor(white: 0.14, alpha: 1.0).cgColor
    hosting.layer?.contentsScale   = backingScale
    hosting.frame                  = bounds
    hosting.layoutSubtreeIfNeeded()
    // An unordered window suppresses the active progress tint. Detach after establishing
    // the Retina layout, then let the hosting view draw with its explicit key control state.
    window.contentView = nil
    hosting.frame = bounds
    hosting.layoutSubtreeIfNeeded()
    let layer = try #require(hosting.layer)
    // Start with the requested display density, including the 1x virtual-display regression case.
    applyBackingScale(backingScale, to: layer)
    // AppKit must draw native controls after detachment to populate their active backing stores.
    // Scaling the resulting flat bitmap would also scale cached 1x glyphs. Composite the layers instead.
    _ = try capture_retina_view(hosting, scale: scale)
    applyBackingScale(scale, to: layer)
    let context = try #require(CGContext(
        data: nil,
        width: Int((size.width * scale).rounded()),
        height: Int((size.height * scale).rounded()),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.scaleBy(x: scale, y: scale)
    if layer.isGeometryFlipped {

        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)

    }
    layer.render(in: context)
    return try #require(context.makeImage())

}

/// Rasterizes the mounted view at the requested density, independent of the main display.
@MainActor
func capture_retina_view(_ host: NSView, scale: CGFloat) throws -> NSBitmapImageRep {

    let size = host.bounds.size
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
    let graphics = try #require(NSGraphicsContext(bitmapImageRep: rep))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    // Ask AppKit to draw into the bitmap context, rather than resampling the screen's cached backing.
    applyBackingScale(scale, to: host.layer)
    host.displayIgnoringOpacity(host.bounds, in: graphics)
    return rep

}

@MainActor
private func renderSwiftUI<Content: View>(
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

private func savePNG(_ image: CGImage, to url: URL) throws {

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
private final class BoundSurfaceTestPlugin: MacHooPlugin {

    let manifest: PluginManifest
    let node: MacHooViewNode
    var receivedActionIDs: [String] = []

    init(id: String, permissions: Set<PluginPermission>, node: MacHooViewNode) {

        self.manifest = PluginManifest(
            id: id,
            name: "Bound Surface Test Plugin",
            version: "1.0.0",
            summary: "Tests simulator typed binding projection over isolated IPC.",
            author: "SDK Tests",
            category: .developer,
            requiredPermissions: permissions
        )
        self.node = node

    }

    func activate(in context: any MacHooHostContext) async throws {

        let surface = SurfaceUpsertPayload(
            pluginID: manifest.id,
            surfaceID: "bound-panel",
            kind: .expandedPanel,
            title: "Bound Surface",
            symbolName: "sparkles",
            cameraCutoutLayout: .belowCamera,
            node: node
        )
        try await context.capabilities.surfaces.publishSurface(surface)

    }

    func checkReplacement(
        _ replacement: MacHooViewNode, runner: MacHooOutOfProcessRunner, model: MacHooSimulatorModel, accepted: Bool
    ) async throws {

        let surface = SurfaceUpsertPayload(
            pluginID: manifest.id, surfaceID: "bound-panel", kind: .expandedPanel, title: "Bound Surface",
            symbolName: "sparkles", cameraCutoutLayout: .belowCamera, node: replacement
        )
        let response = try await runner.client.sendRequest(.init(payload: .surfaceUpsert(surface)), timeoutSeconds: 2)
        switch response.payload {

        case .ack(let ack): #expect(accepted && ack.accepted)
        case .error(let error): #expect(!accepted && error.code == .unauthorizedCapability)
        default: Issue.record("Missing publish acknowledgement or permission denial")

        }
        #expect(model.server.activeSurfaces.map(\.node) == [accepted ? replacement : node])

    }

    func deactivate() async {}

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        receivedActionIDs.append(action.actionID)

    }

}
