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

    /// Preview mode for `MacHooSimulatorView`.
    public enum SimulatorPreviewMode: String, CaseIterable, Sendable {

        /// Displays live declarative `MacHooUI` surfaces when present, falling back to `NotchActivity`.
        case automatic

        /// Displays `NotchActivity` banner/compact previews.
        case activities

        /// Displays live declarative `MacHooUI` surfaces across all 10 surface kinds.
        case surfaces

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

            server.broadcastEvent(event)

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

            server.broadcastEvent(lyricsEvent)

        }

    }

    /// Broadcasts a synthetic connected-accessories snapshot for Device capability testing.
    public func broadcastSimulatedDevices() {

        let devices = [
            ConnectedDeviceSnapshot(id: "sim-buds", name: "Studio Pods", kind: "headphones", batteryPercentage: 88),
            ConnectedDeviceSnapshot(id: "sim-kbd", name: "Wireless Keyboard", kind: "keyboard", batteryPercentage: 64)
        ]
        if let event = try? HostEventPayload.encode(kind: .devicesChanged, value: devices) {

            server.broadcastEvent(event)

        }

    }

    /// Broadcasts a synthetic global hotkey trigger for Hotkey capability testing.
    public func broadcastSimulatedHotkey(id hotkeyID: String = "quick-toggle") {

        if let event = try? HostEventPayload.encode(
            kind: .hotkeyTriggered,
            value: HotkeyTriggeredEvent(hotkeyID: hotkeyID)
        ) {

            server.broadcastEvent(event)

        }

    }

    /// Routes an interactive control action from a rendered declarative `MacHooUI` surface back to its plugin.
    public func triggerSurfaceAction(_ actionID: String, parameters: [String: String], for surface: SurfaceUpsertPayload) {

        _ = server.sendAction(
            PluginAction(
                pluginID: surface.pluginID,
                actionID: actionID,
                activityID: surface.surfaceID,
                parameters: parameters
            )
        )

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

            server.broadcastEvent(event)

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

            server.broadcastEvent(event)

        }

    }

    /// Broadcasts a debounced live Launcher query event to connected plugins.
    public func broadcastLauncherQuery() {

        let trimmed = launcherQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let event = try? HostEventPayload.encode(kind: .launcherQuery, value: LauncherQueryEvent(query: trimmed)) {

            server.broadcastEvent(event)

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

            server.broadcastEvent(event)

        }

    }

    // MARK: - Lifecycle

    /// Creates a simulator model configured to listen on the specified Unix domain socket URL.
    ///
    /// - Parameters:
    ///   - socketURL: Local socket path bound when `start()` is invoked.
    public init(socketURL: URL = MacHooSDK.defaultSocketURL) {

        self.server = MacHooIPCServer(socketURL: socketURL)

    }

    // MARK: - Server Control

    /// Binds `server` and starts accepting local out-of-process plugin connections.
    ///
    /// - Throws: `MacHooError.ipcTransportFailed` if creating, binding, or listening on the socket fails.
    public func start() throws {

        try server.start()

    }

    /// Stops `server`, disconnects all active plugins, and unlinks the bound Unix domain socket.
    public func stop() {

        server.stop()

    }

    // MARK: - Actions

    /// Routes an interactive button action from the simulator UI to the plugin owning `activity`.
    ///
    /// - Parameters:
    ///   - actionID: Action identifier declared by the tapped `NotchContentAction`.
    ///   - activity: Live activity supplying the target `pluginID` and `activityID`.
    public func triggerAction(_ actionID: String, for activity: NotchActivity) {

        // Fire-and-forget button trigger: if the out-of-process plugin dropped mid-click,
        // `sendAction` returns `false` cleanly without stalling `MainActor`.
        _ = server.sendAction(
            PluginAction(
                pluginID: activity.pluginID,
                actionID: actionID,
                activityID: activity.id
            )
        )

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

    /// Renders the live notch preview above surface, presentation tier, and accessibility controls.
    public var body: some View {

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

                    MacHooNodeRendererView(node: surface.node, pluginID: surface.pluginID) { actionID, params in
                        model.triggerSurfaceAction(actionID, parameters: params, for: surface)
                    }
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
                        // Keep idle copy below the 31 pt pill cutout so even the empty state never
                        // overlaps the orange camera guide.
                        .padding(.top, model.surfaceKind == .dynamicIsland ? 34 : 18)

                    }

                }

            }

            Divider()

            VStack(spacing: 12) {

                HStack(spacing: 16) {

                    Picker("Surface", selection: $model.surfaceKind) {

                        Text("Hardware Notch").tag(NotchSurfaceKind.hardwareNotch)
                        Text("Dynamic Island").tag(NotchSurfaceKind.dynamicIsland)
                        Text("Notchless").tag(NotchSurfaceKind.floating)

                    }
                    .pickerStyle(.segmented)

                    Picker("Tier", selection: $model.tier) {

                        Text("Compact").tag(NotchPresentationTier.compact)
                        Text("Banner").tag(NotchPresentationTier.banner)
                        Text("Expanded").tag(NotchPresentationTier.expanded)

                    }
                    .pickerStyle(.segmented)

                }

                HStack(spacing: 16) {

                    Picker("View", selection: $model.previewMode) {

                        Text("Auto").tag(MacHooSimulatorModel.SimulatorPreviewMode.automatic)
                        Text("Activities").tag(MacHooSimulatorModel.SimulatorPreviewMode.activities)
                        Text("Surfaces (\(model.server.activeSurfaces.count))").tag(MacHooSimulatorModel.SimulatorPreviewMode.surfaces)

                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)

                    Toggle("Camera Cutout Guide", isOn: $model.showCameraGuide)
                    Toggle("Reduce Motion", isOn: $model.prefersReducedMotion)
                    if model.hasCameraCutoutCollisionWarning {

                        Label("Camera Keepout Risk", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)

                    }
                    Spacer()
                    Text("Connected: \(model.server.connectedPlugins.count) · Gen #\(model.server.reloadGeneration)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)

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

                                model.server.broadcastEvent(event)

                            }
                        }

                    Toggle("Asleep", isOn: $model.simulatedDisplayAsleep)
                        .onChange(of: model.simulatedDisplayAsleep) { _, asleep in
                            if let event = try? HostEventPayload.encode(kind: .displaySleepChanged, value: asleep) {

                                model.server.broadcastEvent(event)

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

            }
            .padding(16)

        }
        .frame(minWidth: 620, minHeight: 380)

    }

    // MARK: - Private Views

    @ViewBuilder
    private func liveActivityView(_ activity: NotchActivity) -> some View {

        let content        = activity.content
        let isIsland       = model.surfaceKind == .dynamicIsland
        let textTopPadding = isIsland ? CGFloat(CameraCutoutMetrics.standardPill.minimumBelowCameraOffset) : 8

        if model.tier == .compact {

            // Leading symbol and trailing badge flank the top-center camera pill across `Spacer()`.
            HStack {

                if let symbol = content?.symbolName {

                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)

                }
                Spacer()
                if let badge = content?.badgeText {

                    Text(badge)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)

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
