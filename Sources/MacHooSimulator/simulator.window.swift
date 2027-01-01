import Observation
import SwiftUI
import MacHooSDK

/// Manages the local `MacHooIPCServer` instance and interactive preview state for the standalone simulator.
@MainActor
@Observable
public final class MacHooSimulatorModel {

    // MARK: - Properties

    /// Local Unix domain socket IPC server accepting out-of-process `MacHooSDK` plugins.
    public let server: MacHooIPCServer

    /// Wire protocol version configured on `server`.
    public let hostProtocolVersion: MacHooProtocolVersion

    /// Opt-in development inspector store (zero background tasks or telemetry retention while closed).
    public let inspector: SimulatorInspectorStore

    /// Per-plugin typed `MacHooBinding` projection store fed by `broadcastHostEvent(_:scenarioID:)`.
    public let bindings: SimulatorBindingStore

    /// Closed set of local fixture permissions eligible for automatic grants in the standalone
    /// `machoo-sim` executable. Excludes real-host privileged capabilities such as `.surfaceOverride`,
    /// `.secrets`, `.oauth`, `.files`, `.fileDialog`, `.windowControl`, `.aiAssist`, and `.openURL`.
    public static let localFixturePermissions: Set<PluginPermission> = [
        .ipc,
        .expandedPanel, .shelfWidget, .menuBarExtra, .lockScreenWidget, .settingsForm,
        .floatingPopover, .hudToast, .compactWing, .commandCenterTile, .pinnedMiniWidget, .overlay,
        .mediaRead, .mediaControl, .mediaLyrics, .audioDevice,
        .systemEvents, .activeApp, .weather, .devices, .calendar, .systemStats,
        .clipboard, .focus, .network, .vpn, .drives, .sleepAssertion,
        .launcher, .actionRing, .mcpTools, .notchDropActions, .extensionIntents,
        .shortcuts, .runShortcuts, .urlRoutes, .notifications, .transfer, .haptics, .audioCue
    ]

    /// Active display surface style previewed in `MacHooSimulatorView`.
    public var surfaceKind: NotchSurfaceKind = .dynamicIsland

    /// Active presentation tier previewed in `MacHooSimulatorView`.
    public var tier: NotchPresentationTier = .banner

    /// A Boolean value indicating whether the camera-cutout guide overlay is visible.
    public var showCameraGuide = true

    /// A Boolean value indicating whether Reduced Motion is enabled in the simulated environment.
    public var prefersReducedMotion = false

    /// Simulated battery percentage pushed to connected plugins (`0...100`).
    public var simulatedBatteryPercent: Double = 82

    /// Simulated CPU percentage pushed to connected plugins (`0...100`).
    public var simulatedCPUPercent: Double = 14

    /// Simulated screen-lock toggle pushed to connected plugins.
    public var simulatedScreenLocked = false

    /// Simulated display-sleep toggle pushed to connected plugins.
    public var simulatedDisplayAsleep = false

    /// Live Launcher query text broadcast to plugins supporting dynamic search.
    public var launcherQueryText = ""

    /// Active preview mode selecting legacy `NotchActivity` cards or declarative `MacHooUI` surfaces.
    public var previewMode: SimulatorPreviewMode = .automatic

    /// Optional selected surface key (`"<pluginID>:<kind>:<surfaceID>"`) when multiple surfaces are live.
    public var selectedSurfaceKey: String?

    /// Controls visibility and activation of the opt-in development inspector.
    public var isInspectorVisible: Bool = false {

        didSet {

            inspector.setEnabled(isInspectorVisible)

        }

    }

    /// Canonical identifier of the scenario currently selected in the simulator scenario picker.
    public var selectedScenarioID: String = "media"

    /// Result summary from the most recently executed deterministic named scenario.
    public private(set) var lastScenarioResult: SimulatorScenarioResult?

    /// The initial fixture is delivered after activation, including replacement runners.
    public var startupScenarioID: String?

    /// Preview mode for `MacHooSimulatorView`.
    public enum SimulatorPreviewMode: String, CaseIterable, Sendable {

        /// Displays live declarative `MacHooUI` surfaces when present, falling back to `NotchActivity`.
        case automatic

        /// Displays `NotchActivity` banner/compact previews.
        case activities

        /// Displays live declarative `MacHooUI` surfaces across all 10 surface kinds.
        case surfaces

    }

    // MARK: - Lifecycle

    /// Creates a simulator model configured to listen on the specified Unix domain socket URL.
    ///
    /// - Parameters:
    ///   - socketURL: Local socket path bound when `start()` is invoked.
    ///   - protocolVersion: Host wire protocol version enforced by `server`; defaults to `.current`.
    ///   - inspectOnStart: Pass `true` to enable the opt-in development inspector immediately; defaults to `false`.
    public init(
        socketURL: URL = MacHooSDK.defaultSocketURL,
        protocolVersion: MacHooProtocolVersion = .current,
        inspectOnStart: Bool = false
    ) {

        self.hostProtocolVersion = protocolVersion
        let server               = MacHooIPCServer(socketURL: socketURL, protocolVersion: protocolVersion)
        let inspector            = SimulatorInspectorStore(server: server, hostWireVersion: protocolVersion)
        self.server              = server
        self.inspector           = inspector
        self.bindings            = SimulatorBindingStore(
            server: server,
            onNativeControlAudit: { pluginID, control, accepted in
                inspector.recordNativeBindingControl(pluginID: pluginID, control: control, accepted: accepted)
            }
        )
        self.bindings.onBroadcastEvent = { [weak self] event in
            self?.broadcastHostEvent(event)
        }
        installDefaultServerObservationHooks()

        if inspectOnStart {

            self.isInspectorVisible = true
            self.inspector.setEnabled(true)

        }

    }

    // MARK: - Local Fixture Permissions (Opt-In)

    /// Configures a local simulator-only permission provider on `server.resolvePermissions` that grants
    /// each connecting plugin only the intersection of its declared permissions and `allowed`.
    ///
    /// Programmatic `MacHooSimulatorModel` instances leave `server.resolvePermissions` unset (`nil`)
    /// by default so legacy unknown-permission behavior stays intact. Simulator grants never convey
    /// authorization to a production host.
    ///
    /// - Parameter allowed: Upper bound of local fixture permissions eligible for simulator grants;
    ///   defaults to `MacHooSimulatorModel.localFixturePermissions`.
    public func useLocalFixturePermissionProvider(
        allowing allowed: Set<PluginPermission> = MacHooSimulatorModel.localFixturePermissions
    ) {

        server.resolvePermissions = { handshake in
            var declared = Set(handshake.requestedPermissions)
            if declared.contains(.mediaControl) { declared.insert(.mediaRead) }
            return declared.intersection(allowed)
        }

    }

    // MARK: - Server Control

    /// Binds `server` and starts accepting local out-of-process plugin connections.
    ///
    /// - Throws: `MacHooError.ipcTransportFailed` if creating, binding, or listening on the socket fails.
    public func start() throws {

        do {

            try server.start()
            bindings.startObserving()
            inspector.recordServerLifecycle(running: true)

        } catch {

            inspector.recordError(
                source: .transport,
                code: "serverStartFailed",
                pluginID: nil,
                rawMessage: error.localizedDescription
            )
            throw error

        }

    }

    /// Stops `server`, disconnects all active plugins, cancels inspector background work, and unlinks the socket.
    public func stop() {

        inspector.recordServerLifecycle(running: false)
        bindings.stop()
        server.stop()
        inspector.stop()
        if isInspectorVisible {

            isInspectorVisible = false

        }

    }

    /// Installs an optional request-response capability handler on `server` while preserving redacted inspector telemetry.
    ///
    /// - Parameter handler: Async responder invoked for `capability.request` frames, or `nil` to restore default `.ack` behavior.
    public func installCapabilityResponder(
        _ handler: (@MainActor (String, CapabilityRequestPayload) async throws -> CapabilityResponsePayload)?
    ) {

        guard let handler else {

            server.onCapabilityRequestWithResponse = nil
            return

        }

        server.onCapabilityRequestWithResponse = { [weak self] requestID, request in
            self?.inspector.recordInboundCapabilityRequest(
                pluginID: request.pluginID,
                capabilityAction: request.capabilityAction,
                argumentCount: request.arguments.count
            )
            do {

                let response = try await handler(requestID, request)
                self?.inspector.recordInboundCapabilityResponse(
                    pluginID: request.pluginID,
                    capabilityAction: request.capabilityAction,
                    accepted: response.accepted,
                    errorCode: response.errorCode,
                    errorMessage: response.errorMessage
                )
                return response

            } catch {

                self?.inspector.recordError(
                    source: .capability,
                    code: "capabilityHandlerFailed",
                    pluginID: request.pluginID,
                    rawMessage: error.localizedDescription
                )
                throw error

            }
        }

    }

    // MARK: - Host Event Broadcasts & Scenarios

    /// Broadcasts `event` over `server` and records redacted telemetry when the inspector is open.
    ///
    /// - Parameters:
    ///   - event: Typed `HostEventPayload` to transmit over IPC.
    ///   - scenarioID: Optional canonical scenario ID tagging the broadcast in the inspector timeline.
    public func broadcastHostEvent(_ event: HostEventPayload, scenarioID: String? = nil) {

        server.broadcastEvent(event)
        bindings.ingest(event)
        if inspector.isEnabled {

            inspector.recordOutboundHostEvent(
                kind: event.kind,
                targetPluginID: event.targetPluginID,
                payloadBytes: event.data.count,
                scenarioID: scenarioID
            )

        }

    }

    /// Executes a deterministic named scenario from `SimulatorScenarioCatalog` over real IPC.
    ///
    /// - Parameter id: Canonical scenario identifier or alias (for example `"media"`, `"sleep-lock"`, `"provider-loss"`).
    ///
    /// - Returns: Execution summary indicating dispatched event count or failure reason.
    @discardableResult
    public func runScenario(id: String, targetPluginID: String? = nil) -> SimulatorScenarioResult {

        guard let canonical = SimulatorScenarioCatalog.canonicalID(for: id) else {

            let failure = SimulatorScenarioResult(
                scenarioID: id,
                succeeded: false,
                eventsDispatched: 0,
                eventKinds: [],
                errorMessage: "Unknown scenario identifier."
            )
            lastScenarioResult = failure
            inspector.recordScenarioExecution(failure)
            return failure

        }

        selectedScenarioID = canonical

        guard server.isRunning else {

            let failure = SimulatorScenarioResult(
                scenarioID: canonical,
                succeeded: false,
                eventsDispatched: 0,
                eventKinds: [],
                errorMessage: "Simulator IPC server is not running."
            )
            lastScenarioResult = failure
            inspector.recordScenarioExecution(failure)
            return failure

        }

        do {

            let steps = try SimulatorScenarioCatalog.buildSteps(
                for: canonical,
                surfaceKind: surfaceKind,
                prefersReducedMotion: prefersReducedMotion
            )
            for step in steps {

                let event = HostEventPayload(
                    kind: step.kind,
                    targetPluginID: targetPluginID ?? step.payload.targetPluginID,
                    data: step.payload.data
                )
                broadcastHostEvent(event, scenarioID: canonical)

            }
            synchronizeSimulatorControls(afterScenario: canonical)

            let result = SimulatorScenarioResult(
                scenarioID: canonical,
                succeeded: true,
                eventsDispatched: steps.count,
                eventKinds: steps.map(\.kind)
            )
            lastScenarioResult = result
            inspector.recordScenarioExecution(result)
            return result

        } catch {

            let failure = SimulatorScenarioResult(
                scenarioID: canonical,
                succeeded: false,
                eventsDispatched: 0,
                eventKinds: [],
                errorMessage: error.localizedDescription
            )
            lastScenarioResult = failure
            inspector.recordScenarioExecution(failure)
            return failure

        }

    }

    /// Broadcasts a synthetic playing media track + word-timed lyrics snapshot for Media v2 widget testing.
    public func broadcastSimulatedMedia() {

        let now = Date().timeIntervalSince1970
        let snap = MediaPlaybackSnapshot(
            isPlaying: true,
            title: "Midnight Groove",
            artist: "Simulator Trio",
            album: "Liquid Glass Sessions",
            duration: 214,
            elapsed: 42,
            trackID: "sim-track-1",
            clockAnchorEpoch: now,
            playbackRate: 1.0,
            isLossless: true,
            repeatMode: .off,
            isShuffled: false,
            isFavorite: true,
            volume: 0.72
        )
        if let event = try? HostEventPayload.encode(kind: .mediaPlayback, value: snap) {

            broadcastHostEvent(event)

        }
        let lyrics = MediaLyricsSnapshot(
            trackID: "sim-track-1",
            lines: [
                MacHooTimedLyricLine(
                    id: "l1",
                    startSeconds: 0,
                    endSeconds: 60,
                    text: "Simulator word-timed line",
                    romanization: "sim-yu-lei-ter",
                    words: [
                        MacHooTimedLyricWord(text: "Simulator", startSeconds: 0, endSeconds: 20),
                        MacHooTimedLyricWord(text: "word-timed", startSeconds: 20, endSeconds: 45),
                        MacHooTimedLyricWord(text: "line", startSeconds: 45, endSeconds: 60)
                    ]
                )
            ],
            hasRomanization: true
        )
        if let lyricsEvent = try? HostEventPayload.encode(kind: .mediaLyrics, value: lyrics) {

            broadcastHostEvent(lyricsEvent)

        }

    }

    /// Broadcasts a synthetic connected-accessories snapshot for Device capability testing.
    public func broadcastSimulatedDevices() {

        let devices = [
            ConnectedDeviceSnapshot(id: "sim-buds", name: "Studio Pods", kind: "headphones", batteryPercentage: 88),
            ConnectedDeviceSnapshot(id: "sim-kbd", name: "Wireless Keyboard", kind: "keyboard", batteryPercentage: 64)
        ]
        if let event = try? HostEventPayload.encode(kind: .devicesChanged, value: devices) {

            broadcastHostEvent(event)

        }

    }

    /// Broadcasts a synthetic global hotkey trigger for Hotkey capability testing.
    public func broadcastSimulatedHotkey(id hotkeyID: String = "quick-toggle") {

        if let event = try? HostEventPayload.encode(
            kind: .hotkeyTriggered,
            value: HotkeyTriggeredEvent(hotkeyID: hotkeyID)
        ) {

            broadcastHostEvent(event)

        }

    }

    /// Flags `true` when an active Dynamic Island activity requests an unsafe layout across the camera pill.
    public var hasCameraCutoutCollisionWarning: Bool {

        guard surfaceKind == .dynamicIsland else { return false }
        return server.activeActivities.contains { $0.cameraCutoutLayout == .automatic && tier == .compact }

    }

    /// Broadcasts the current simulated battery snapshot to connected plugins.
    public func broadcastSimulatedBattery() {

        if let event = try? HostEventPayload.encode(
            kind: .batteryChanged,
            value: SystemBatterySnapshot(percentage: Int(simulatedBatteryPercent.rounded()), isCharging: false)
        ) {

            broadcastHostEvent(event)

        }

    }

    /// Broadcasts the current simulated CPU/memory stats snapshot to connected plugins.
    public func broadcastSimulatedStats() {

        if let event = try? HostEventPayload.encode(
            kind: .systemStatsChanged,
            value: SystemStatsSnapshot(
                cpuPercent: simulatedCPUPercent,
                memoryUsedMB: 6_400,
                memoryTotalMB: 16_384,
                thermalState: simulatedCPUPercent > 80 ? "serious" : "nominal"
            )
        ) {

            broadcastHostEvent(event)

        }

    }

    /// Broadcasts a debounced live Launcher query event to connected plugins.
    public func broadcastLauncherQuery() {

        let trimmed = launcherQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let event = try? HostEventPayload.encode(kind: .launcherQuery, value: LauncherQueryEvent(query: trimmed)) {

            broadcastHostEvent(event)

        }

    }

    /// Broadcasts a synthetic file-drop event to connected plugins for rapid Shelf testing.
    public func broadcastSyntheticFileDrop() {

        if let event = try? HostEventPayload.encode(
            kind: .shelfFileDropped,
            value: ShelfFileDropEvent(
                surfaceID: "shelf",
                dropZoneID: "drop",
                dropToken: UUID().uuidString,
                filePaths: ["/tmp/machoo-sim-sample.png"]
            )
        ) {

            broadcastHostEvent(event)

        }

    }

    // MARK: - Actions

    /// Routes an interactive control action from a rendered declarative `MacHooUI` surface back to its plugin.
    public func triggerSurfaceAction(_ actionID: String, parameters: [String: String], for surface: SurfaceUpsertPayload) {

        dispatchPluginAction(
            PluginAction(
                pluginID: surface.pluginID,
                actionID: actionID,
                activityID: surface.surfaceID,
                parameters: parameters
            )
        )

    }

    /// Routes an interactive button action from the simulator UI to the plugin owning `activity`.
    ///
    /// - Parameters:
    ///   - actionID: Action identifier declared by the tapped `NotchContentAction`.
    ///   - activity: Live activity supplying the target `pluginID` and `activityID`.
    public func triggerAction(_ actionID: String, for activity: NotchActivity) {

        // Fire-and-forget button trigger: if the out-of-process plugin dropped mid-click,
        // `sendAction` returns `false` cleanly without stalling `MainActor`.
        dispatchPluginAction(
            PluginAction(
                pluginID: activity.pluginID,
                actionID: actionID,
                activityID: activity.id
            )
        )

    }

    // MARK: - Private Helpers

    private func dispatchPluginAction(_ action: PluginAction) {

        let delivered = server.sendAction(action)
        if inspector.isEnabled {

            inspector.recordOutboundAction(
                pluginID: action.pluginID,
                actionID: action.actionID,
                activityID: action.activityID,
                parameterCount: action.parameters.count,
                delivered: delivered
            )

        }

    }

    private func synchronizeSimulatorControls(afterScenario id: String) {

        switch id {
        case "battery":
            simulatedBatteryPercent = 22
        case "power":
            simulatedBatteryPercent = 14
            simulatedCPUPercent     = 86
        case "sleep-lock", "lifecycle":
            simulatedScreenLocked  = false
            simulatedDisplayAsleep = false
        default:
            break
        }

    }

    private func installDefaultServerObservationHooks() {

        server.onClientReady = { [weak self] pluginID in

            guard let self, let id = self.startupScenarioID else { return }
            self.runScenario(id: id, targetPluginID: pluginID)

        }

        // When the inspector is closed (`isEnabled == false`), each closure short-circuits on a
        // single boolean branch with zero allocations and without altering wire `.ack` behavior.
        server.onCapabilityRequest = { [weak self] request in
            guard let self, self.inspector.isEnabled else { return }
            self.inspector.recordInboundCapabilityRequest(
                pluginID: request.pluginID,
                capabilityAction: request.capabilityAction,
                argumentCount: request.arguments.count
            )
        }

        server.onPluginAction = { [weak self] action in
            guard let self, self.inspector.isEnabled else { return }
            self.inspector.recordInboundPluginAction(
                pluginID: action.pluginID,
                actionID: action.actionID,
                activityID: action.activityID,
                parameterCount: action.parameters.count
            )
        }

        server.onMCPResult = { [weak self] result in
            guard let self, self.inspector.isEnabled else { return }
            self.inspector.recordInboundMCPResult(
                pluginID: result.pluginID,
                toolName: result.toolName,
                isError: result.isError,
                contentByteCount: result.contentText.utf8.count
            )
        }

        server.onLauncherResult = { [weak self] result in
            guard let self, self.inspector.isEnabled else { return }
            self.inspector.recordInboundLauncherResult(
                pluginID: result.pluginID,
                resultCount: result.results.count
            )
        }

        server.onExtensionIntentResult = { [weak self] result in
            guard let self, self.inspector.isEnabled else { return }
            self.inspector.recordInboundExtensionIntentResult(
                pluginID: result.pluginID,
                intentID: result.intentID,
                isError: result.isError
            )
        }

    }

}

/// Presents an interactive SwiftUI simulator hosting live out-of-process `MacHooSDK` plugins over `MacHooIPCServer`.
public struct MacHooSimulatorView: View {

    // MARK: - Properties

    @Bindable private var model: MacHooSimulatorModel

    // MARK: - Lifecycle

    /// Creates a simulator view bound to `model`.
    ///
    /// - Parameters:
    ///   - model: Observable simulator model managing IPC state and preview controls.
    public init(model: MacHooSimulatorModel) {

        self.model = model

    }

    // MARK: - View Body

    /// Renders the live notch preview, simulation controls, and optional opt-in development inspector.
    public var body: some View {

        HStack(spacing: 0) {

            mainSimulatorPane
                .frame(minWidth: 740)

            if model.isInspectorVisible {

                Divider()
                SimulatorInspectorView(model: model, inspector: model.inspector)

            }

        }
        .frame(minWidth: model.isInspectorVisible ? 1_160 : 740, minHeight: 420)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.simulatorBindingStore, model.bindings)

    }

    // MARK: - Private Views

    private var mainSimulatorPane: some View {

        VStack(spacing: 0) {

            let activeSurface: SurfaceUpsertPayload? = {
                if let key = model.selectedSurfaceKey,
                   let match = model.server.activeSurfaces.first(where: {
                       "\($0.pluginID):\($0.kind.rawValue):\($0.surfaceID)" == key
                   })
                {
                    return match
                }
                return model.server.activeSurfaces.first
            }()

            let showSurfacePreview: Bool = switch model.previewMode {
            case .surfaces: activeSurface != nil
            case .activities: false
            case .automatic: activeSurface != nil && model.server.activeActivities.isEmpty
            }

            if showSurfacePreview, let surface = activeSurface {

                VStack(spacing: 8) {

                    HStack {
                        Label("\(surface.title) (\(surface.kind.rawValue))", systemImage: surface.symbolName ?? "square.stack.3d.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        if model.server.activeSurfaces.count > 1 {
                            Picker("Surface", selection: Binding(
                                get: { model.selectedSurfaceKey ?? "\(surface.pluginID):\(surface.kind.rawValue):\(surface.surfaceID)" },
                                set: { model.selectedSurfaceKey = $0 }
                            )) {
                                ForEach(model.server.activeSurfaces, id: \.surfaceID) { item in
                                    let k = "\(item.pluginID):\(item.kind.rawValue):\(item.surfaceID)"
                                    Text("\(item.kind.rawValue): \(item.surfaceID)").tag(k)
                                }
                            }
                            .frame(maxWidth: 220)
                        }
                    }

                    MacHooNodeRendererView(
                        node: surface.node,
                        pluginID: surface.pluginID,
                        bindings: model.bindings
                    ) { actionID, params in
                        model.triggerSurfaceAction(actionID, parameters: params, for: surface)
                    }
                    .environment(\.macHooEnvironment, HostEnvironmentInfo(
                        surfaceKind: model.surfaceKind,
                        cameraCutout: model.surfaceKind == .dynamicIsland ? .standardPill : .none,
                        prefersReducedMotion: model.prefersReducedMotion
                    ))
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.black.opacity(0.85))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                            )
                    )

                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(Color(white: 0.14))
                .environment(\.colorScheme, .dark)

            } else {

                MacHooNotchPreview(
                    surfaceKind: model.surfaceKind,
                    tier: model.tier,
                    showCameraGuide: model.showCameraGuide,
                    prefersReducedMotion: model.prefersReducedMotion
                ) {

                    if let active = model.server.activeActivities.first {

                        liveActivityView(active)

                    } else {

                        VStack(spacing: 4) {

                            Text("Waiting for MacHooSDK plugin…")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.82))
                            Text(model.server.socketURL.path)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                                .lineLimit(1)

                        }
                        // Keep idle copy below the 31 pt pill cutout and 32 pt hardware notch housing
                        // so the empty state never overlaps either orange camera guide.
                        .padding(.top, model.surfaceKind == .floating ? 18 : 36)

                    }

                }

            }

            Divider()

            VStack(spacing: 12) {

                HStack(spacing: 12) {

                    Picker("Surface", selection: $model.surfaceKind) {

                        Text("Hardware Notch").tag(NotchSurfaceKind.hardwareNotch)
                        Text("Dynamic Island").tag(NotchSurfaceKind.dynamicIsland)
                        Text("Notchless").tag(NotchSurfaceKind.floating)

                    }
                    .pickerStyle(.segmented)
                    .fixedSize(horizontal: true, vertical: false)

                    Picker("Tier", selection: $model.tier) {

                        Text("Compact").tag(NotchPresentationTier.compact)
                        Text("Banner").tag(NotchPresentationTier.banner)
                        Text("Expanded").tag(NotchPresentationTier.expanded)

                    }
                    .pickerStyle(.segmented)
                    .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 0)

                }

                HStack(spacing: 10) {

                    Picker("View", selection: $model.previewMode) {

                        Text("Auto").tag(MacHooSimulatorModel.SimulatorPreviewMode.automatic)
                        Text("Activities").tag(MacHooSimulatorModel.SimulatorPreviewMode.activities)
                        Text("Surfaces (\(model.server.activeSurfaces.count))").tag(MacHooSimulatorModel.SimulatorPreviewMode.surfaces)

                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)

                    Toggle("Camera Guide", isOn: $model.showCameraGuide)
                        .fixedSize()
                    Toggle("Reduce Motion", isOn: $model.prefersReducedMotion)
                        .fixedSize()
                    if model.hasCameraCutoutCollisionWarning {

                        Label("Camera Keepout Risk", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .fixedSize()

                    }
                    Spacer(minLength: 4)
                    Text("Connected: \(model.server.connectedPlugins.count) · Gen #\(model.server.reloadGeneration)")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()

                    Button {
                        model.isInspectorVisible.toggle()
                    } label: {
                        Label("Inspector", systemImage: "sidebar.right")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(model.isInspectorVisible ? .accentColor : nil)
                    .controlSize(.small)
                    .fixedSize()

                }

                Divider()

                // Interactive host-event simulation controls (Simulator v2)
                HStack(spacing: 12) {

                    HStack(spacing: 6) {

                        Text("Battery \(Int(model.simulatedBatteryPercent))%")
                            .font(.caption.monospacedDigit())
                        Slider(value: $model.simulatedBatteryPercent, in: 5...100, step: 1)
                            .frame(width: 90)
                            .onChange(of: model.simulatedBatteryPercent) { _, _ in model.broadcastSimulatedBattery() }

                    }

                    HStack(spacing: 6) {

                        Text("CPU \(Int(model.simulatedCPUPercent))%")
                            .font(.caption.monospacedDigit())
                        Slider(value: $model.simulatedCPUPercent, in: 0...100, step: 1)
                            .frame(width: 90)
                            .onChange(of: model.simulatedCPUPercent) { _, _ in model.broadcastSimulatedStats() }

                    }

                    Toggle("Locked", isOn: $model.simulatedScreenLocked)
                        .onChange(of: model.simulatedScreenLocked) { _, locked in
                            if let event = try? HostEventPayload.encode(kind: .screenLockChanged, value: locked) {

                                model.broadcastHostEvent(event)

                            }
                        }

                    Toggle("Asleep", isOn: $model.simulatedDisplayAsleep)
                        .onChange(of: model.simulatedDisplayAsleep) { _, asleep in
                            if let event = try? HostEventPayload.encode(kind: .displaySleepChanged, value: asleep) {

                                model.broadcastHostEvent(event)

                            }
                        }

                }

                HStack(spacing: 10) {

                    TextField("Simulate Launcher query…", text: $model.launcherQueryText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.broadcastLauncherQuery() }

                    Button("Query") { model.broadcastLauncherQuery() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    Button("Drop Sample File") { model.broadcastSyntheticFileDrop() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    Button("Simulate Media") { model.broadcastSimulatedMedia() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    Button("Simulate Devices") { model.broadcastSimulatedDevices() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    Button("Trigger Hotkey") { model.broadcastSimulatedHotkey() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                }

                HStack(spacing: 10) {

                    Picker("Scenario", selection: $model.selectedScenarioID) {

                        ForEach(SimulatorScenarioCatalog.all) { item in

                            Text("\(item.id) — \(item.title)").tag(item.id)

                        }

                    }
                    .frame(maxWidth: 320)

                    Button("Run Scenario") {
                        _ = model.runScenario(id: model.selectedScenarioID)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    if let last = model.lastScenarioResult {

                        let unit = last.eventsDispatched == 1 ? "event" : "events"
                        Text(
                            last.succeeded
                                ? "Ran \(last.scenarioID) (\(last.eventsDispatched) \(unit))"
                                : "Scenario error: \(last.scenarioID)"
                        )
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(last.succeeded ? Color.secondary : Color.red)
                        .lineLimit(1)

                    }

                    Spacer()

                }

            }
            .padding(16)

        }

    }

    @ViewBuilder
    private func liveActivityView(_ activity: NotchActivity) -> some View {

        let content        = activity.content
        let cutout         = model.surfaceKind.simulator_cutout
        let textTopPadding = cutout.isPresent ? CGFloat(cutout.minimumBelowCameraOffset) : 8

        if model.tier == .compact {

            SimulatorCameraFlanks {

                if let symbol = content?.symbolName {

                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)

                }
            } trailing: {

                if let badge = content?.badgeText {

                    Text(badge)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                }

            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        } else {

            HStack(spacing: 12) {

                if let symbol = content?.symbolName {

                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.14)))

                }

                VStack(alignment: .leading, spacing: 2) {

                    Text(content?.title ?? activity.id)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if let subtitle = content?.subtitle {

                        Text(subtitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)

                    }

                }
                // Drop only the center text column below the pill cutout; leading art and trailing
                // controls stay vertically centered in the shell.
                .padding(.top, textTopPadding)

                Spacer(minLength: 8)

                if let actions = content?.actions, !actions.isEmpty {

                    HStack(spacing: 6) {

                        ForEach(actions) { action in

                            Button(action.title) {
                                model.triggerAction(action.id, for: activity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                        }

                    }

                } else if let progress = content?.progress {

                    ProgressView(value: progress)
                        .progressViewStyle(.circular)
                        .controlSize(.small)

                }

            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

        }

    }

}
