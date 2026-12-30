import Observation
import SwiftUI
import MacHooSDK

@MainActor
@Observable
public final class MacHooSimulatorModel {

    public let server: MacHooIPCServer
    public var surfaceKind: NotchSurfaceKind = .dynamicIsland
    public var tier: NotchPresentationTier = .banner
    public var showCameraGuide = true
    public var prefersReducedMotion = false

    public init(socketURL: URL = MacHooSDK.defaultSocketURL) {

        self.server = MacHooIPCServer(socketURL: socketURL)

    }

    public func start() throws {

        try server.start()

    }

    public func stop() {

        server.stop()

    }

    public func triggerAction(_ actionID: String, for activity: NotchActivity) {

        _ = server.sendAction(
            PluginAction(
                pluginID: activity.pluginID,
                actionID: actionID,
                activityID: activity.id
            )
        )

    }

}

/// Standalone interactive SwiftUI simulator hosting live out-of-process `MacHooSDK` plugins
/// over `MacHooIPCServer`, enabling third-party development without any proprietary host app.
public struct MacHooSimulatorView: View {

    @Bindable private var model: MacHooSimulatorModel

    public init(model: MacHooSimulatorModel) {

        self.model = model

    }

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

    @ViewBuilder
    private func liveActivityView(_ activity: NotchActivity) -> some View {

        let content        = activity.content
        let isIsland       = model.surfaceKind == .dynamicIsland
        let textTopPadding = isIsland ? CGFloat(CameraCutoutMetrics.standardPill.minimumBelowCameraOffset) : 8

        if model.tier == .compact {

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
