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

            Divider()

            VStack(spacing: 12) {

                HStack(spacing: 16) {

                    Picker("Surface", selection: $model.surfaceKind) {

                        Text("Hardware Notch").tag(NotchSurfaceKind.hardwareNotch)
                        Text("Dynamic Island").tag(NotchSurfaceKind.dynamicIsland)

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

                    Toggle("Camera Cutout Guide", isOn: $model.showCameraGuide)
                    Toggle("Reduce Motion", isOn: $model.prefersReducedMotion)
                    Spacer()
                    Text("Connected: \(model.server.connectedPlugins.count) · Gen #\(model.server.reloadGeneration)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)

                }

            }
            .padding(16)

        }
        .frame(minWidth: 540, minHeight: 280)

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
