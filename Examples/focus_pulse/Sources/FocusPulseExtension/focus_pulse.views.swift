import AppKit
import MacHooSDK
import SwiftUI

// MARK: - Palette Helper

/// Parses validated 6-digit hex colors into SwiftUI `Color` and AppKit `NSColor` values without external dependencies.
public enum FocusPulsePalette {

    /// Converts a `#RRGGBB` string into RGB components in `0...1`, falling back to system green if malformed.
    private static func rgbComponents(fromHex hex: String) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {

        let trimmed  = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed

        guard stripped.count == 6, let value = UInt64(stripped, radix: 16) else {

            return (0.20, 0.78, 0.35)

        }

        return (
            red: CGFloat((value >> 16) & 0xFF) / 255.0,
            green: CGFloat((value >> 8) & 0xFF) / 255.0,
            blue: CGFloat(value & 0xFF) / 255.0
        )

    }

    /// Converts a `#RRGGBB` string into a SwiftUI `Color`.
    ///
    /// - Parameter hex: Six-digit hex color string with optional leading `#`.
    /// - Returns: The parsed `Color` in the sRGB color space.
    public static func color(fromHex hex: String) -> Color {

        let rgb = rgbComponents(fromHex: hex)
        return Color(red: Double(rgb.red), green: Double(rgb.green), blue: Double(rgb.blue))

    }

    /// Converts a `#RRGGBB` string into an AppKit `NSColor` for Core Animation `CALayer` rendering.
    ///
    /// - Parameter hex: Six-digit hex color string with optional leading `#`.
    /// - Returns: The parsed `NSColor` in the sRGB color space.
    public static func nsColor(fromHex hex: String) -> NSColor {

        let rgb = rgbComponents(fromHex: hex)
        return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)

    }

    /// Resolves the active accent `NSColor` accounting for denied and error states.
    public static func phaseNSColor(phase: FocusPulsePhase, accentHex: String) -> NSColor {

        switch phase {
        case .denied: .systemOrange
        case .error:  .systemRed
        default:      nsColor(fromHex: accentHex)
        }

    }

}

// MARK: - Compact Slots

/// Leading compact slot rendered beside the notch or Dynamic Island camera cutout.
public struct FocusPulseCompactLeadingView: View {

    // MARK: - Properties

    let state: FocusPulseState

    // MARK: - View Body

    /// Renders a status-tinted monochrome symbol aligned for compact wings.
    public var body: some View {

        Image(systemName: symbolName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(symbolTint)
            .accessibilityLabel("FocusPulse \(state.phase.statusLabel)")

    }

    private var symbolName: String {

        switch state.phase {
        case .denied: "lock.slash.fill"
        case .error:  "exclamationmark.triangle.fill"
        default:      state.selectedCadence.symbolName
        }

    }

    private var symbolTint: Color {

        switch state.phase {
        case .denied:  .orange
        case .error:   .red
        case .pulsing: FocusPulsePalette.color(fromHex: state.settings.accentHex)
        default:       .white.opacity(0.86)
        }

    }

}

/// Trailing compact slot rendered opposite `FocusPulseCompactLeadingView`.
public struct FocusPulseCompactTrailingView: View {

    // MARK: - Properties

    let state: FocusPulseState

    // MARK: - View Body

    /// Renders a monospaced pulse counter or short fault badge without horizontal width jitter.
    public var body: some View {

        Group {

            switch state.phase {
            case .denied:
                Text("DENY")
                    .foregroundStyle(.orange)
            case .error:
                Text("ERR")
                    .foregroundStyle(.red)
            default:
                Text("P\(state.pulseCount)")
                    .foregroundStyle(.white)
            }

        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .monospacedDigit()

    }

}

// MARK: - Banner View

/// Renders the compact single-row FocusPulse banner with Dynamic Island camera keepout compliance
/// and explicit Core Animation ring motion.
public struct FocusPulseBannerView: View {

    // MARK: - Properties

    let state: FocusPulseState
    let onAction: @MainActor (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment

    private var motionPolicy: FocusPulseMotionPolicy {

        FocusPulseMotionPolicy(
            reducedMotion: systemReduceMotion || hostEnvironment.prefersReducedMotion,
            isLowPowerMode: state.telemetry.isLowPowerMode
                || hostEnvironment.isLowPowerMode
                || ProcessInfo.processInfo.isLowPowerModeEnabled,
            isDisplayAsleep: state.telemetry.isDisplayAsleep,
            isActive: state.phase != .idle
        )

    }

    private var accentColor: Color {

        FocusPulsePalette.color(fromHex: state.settings.accentHex)

    }

    // MARK: - View Body

    /// Renders the banner layout adapting automatically between Dynamic Island and hardware notch surfaces.
    public var body: some View {

        let cutout     = hostEnvironment.cameraCutout
        let textTopPad = cutout.isPresent ? CGFloat(cutout.minimumBelowCameraOffset) + 5 : 10

        HStack(alignment: .center, spacing: 12) {

            FocusPulseRingRepresentable(
                progress: state.visualProgress,
                beatRevision: state.pulseBeatRevision,
                symbolName: ringSymbolName,
                tintColor: FocusPulsePalette.phaseNSColor(phase: state.phase, accentHex: state.settings.accentHex),
                policy: motionPolicy,
                inspector: state.motionInspector
            )
            .frame(width: 36, height: 36)
            .accessibilityLabel("Focus progress \(Int((state.visualProgress * 100).rounded())) percent")

            VStack(alignment: .leading, spacing: 2) {

                HStack(spacing: 6) {

                    Text(state.settings.sessionLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text("· \(state.selectedCadence.displayName)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)

                }

                Text(bannerSubtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)

            }
            .padding(.top, textTopPad)

            Spacer(minLength: 8)

            Button {
                onAction(primaryActionID)
            } label: {
                Text(primaryActionTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(primaryButtonFill)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(primaryActionTitle)

        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

    }

    private var ringSymbolName: String {

        switch state.phase {
        case .denied:  "lock.slash.fill"
        case .error:   "exclamationmark"
        case .pulsing: "waveform.path.ecg"
        default:       "scope"
        }

    }

    private var bannerSubtitle: String {

        switch state.phase {
        case .denied, .error:
            return state.feedback.message
        default:
            return state.telemetrySummaryLine
        }

    }

    private var subtitleColor: Color {

        switch state.phase {
        case .denied: .orange.opacity(0.95)
        case .error:  .red.opacity(0.95)
        default:      .white.opacity(0.72)
        }

    }

    private var primaryActionID: String {

        switch state.phase {
        case .denied, .error: "recover"
        default:              "pulse"
        }

    }

    private var primaryActionTitle: String {

        switch state.phase {
        case .denied, .error: "Retry"
        default:              "Pulse"
        }

    }

    private var primaryButtonFill: Color {

        switch state.phase {
        case .denied: .orange.opacity(0.85)
        case .error:  .red.opacity(0.85)
        default:      accentColor.opacity(0.85)
        }

    }

}

// MARK: - Expanded Surface & Custom Core Animation Control

/// Renders the expanded native FocusPulse surface using SwiftUI for composition and state
/// while driving all custom control motion through explicit `CALayer` / `CAShapeLayer` animations.
public struct FocusPulseCardView: View {

    // MARK: - Properties

    let state: FocusPulseState
    let variantLabel: String
    let onAction: @MainActor (String, [String: String]) -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment

    // MARK: - Lifecycle

    /// Creates the expanded FocusPulse surface.
    ///
    /// - Parameters:
    ///   - state: Shared observable extension state.
    ///   - variantLabel: Build variant tag displayed in the diagnostic footer.
    ///   - onAction: Callback routing `(actionID, parameters)` back to `FocusPulsePlugin`.
    public init(
        state: FocusPulseState,
        variantLabel: String = FocusPulseBuildIdentity.current.controlVariantLabel,
        onAction: @escaping @MainActor (String, [String: String]) -> Void
    ) {

        self.state        = state
        self.variantLabel = variantLabel
        self.onAction     = onAction

    }

    private var motionPolicy: FocusPulseMotionPolicy {

        FocusPulseMotionPolicy(
            reducedMotion: systemReduceMotion || hostEnvironment.prefersReducedMotion,
            isLowPowerMode: state.telemetry.isLowPowerMode
                || hostEnvironment.isLowPowerMode
                || ProcessInfo.processInfo.isLowPowerModeEnabled,
            isDisplayAsleep: state.telemetry.isDisplayAsleep,
            isActive: state.phase != .idle
        )

    }

    private var accentColor: Color {

        FocusPulsePalette.color(fromHex: state.settings.accentHex)

    }

    private var accentNSColor: NSColor {

        FocusPulsePalette.phaseNSColor(phase: state.phase, accentHex: state.settings.accentHex)

    }

    // MARK: - View Body

    /// Renders the camera-safe expanded panel layout.
    public var body: some View {

        let cutout = hostEnvironment.cameraCutout

        VStack(alignment: .leading, spacing: 10) {

            // Top header flanks the camera cutout in Dynamic Island mode so the top-center
            // 70 x 31 pt keepout band remains strictly clear of glyphs and controls.
            HStack(alignment: .center, spacing: 8) {

                HStack(spacing: 8) {

                    FocusPulseRingRepresentable(
                        progress: state.visualProgress,
                        beatRevision: state.pulseBeatRevision,
                        symbolName: ringSymbolName,
                        tintColor: accentNSColor,
                        policy: motionPolicy,
                        inspector: state.motionInspector
                    )
                    .frame(width: 28, height: 28)
                    .accessibilityLabel("Focus progress \(Int((state.visualProgress * 100).rounded())) percent")

                    Text(state.settings.sessionLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                }
                .frame(maxWidth: cutout.isPresent ? 142 : .infinity, alignment: .leading)

                Spacer(minLength: cutout.isPresent ? CGFloat(cutout.keepoutWidth) + 12 : 8)

                HStack(spacing: 6) {

                    statusPill

                    Text("P\(state.pulseCount)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)

                }
                .frame(maxWidth: cutout.isPresent ? 142 : nil, alignment: .trailing)

            }
            .frame(height: cutout.isPresent ? CGFloat(cutout.height) : 30)

            // Full-width content starts cleanly below the 31 pt camera pill cutout.
            telemetryRow

            FocusPulseMeterControl(
                selectedCadence: state.selectedCadence,
                progress: state.visualProgress,
                accentNSColor: accentNSColor,
                policy: motionPolicy,
                inspector: state.motionInspector
            ) { cadence in
                onAction("setCadence", ["cadence": cadence.rawValue])
            }

            actionBar

            feedbackBar

        }
        .padding(.horizontal, 16)
        .padding(.top, hostEnvironment.surfaceKind == .hardwareNotch ? 36 : (cutout.isPresent ? 4 : 16))
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

    }

    // MARK: - Subviews

    private var ringSymbolName: String {

        switch state.phase {
        case .denied:  "lock.slash.fill"
        case .error:   "exclamationmark"
        case .pulsing: "waveform.path.ecg"
        default:       "scope"
        }

    }

    private var statusPill: some View {

        HStack(spacing: 4) {

            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)

            Text(state.phase.statusLabel)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)

        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(statusColor.opacity(0.20))
        )

    }

    private var telemetryRow: some View {

        HStack(spacing: 10) {

            Label(
                state.telemetry.focusActive ? state.telemetry.focusName : "Focus Off",
                systemImage: state.telemetry.focusSymbolName
            )
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.84))
            .lineLimit(1)

            Text("·")
                .foregroundStyle(.white.opacity(0.35))

            Text(state.telemetry.activeAppName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)

            Spacer(minLength: 4)

            if state.telemetry.isDisplayAsleep {

                Label("Asleep", systemImage: "moon.zzz.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)

            } else if let battery = state.telemetry.batteryPercentage {

                Label(
                    "\(battery)%",
                    systemImage: state.telemetry.isLowPowerMode
                        ? "battery.25percent"
                        : (state.telemetry.isCharging ? "battery.100percent.bolt" : "battery.75percent")
                )
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(state.telemetry.isLowPowerMode ? .orange : .white.opacity(0.74))

            }

        }

    }

    private var actionBar: some View {

        HStack(spacing: 8) {

            Button {
                onAction("pulse", [:])
            } label: {
                Label("Pulse", systemImage: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accentColor.opacity(0.88))
                    )
            }
            .buttonStyle(.plain)

            Button {
                onAction("toggleSession", [:])
            } label: {
                Label(
                    state.phase == .pulsing ? "Pause" : "Resume",
                    systemImage: state.phase == .pulsing ? "pause.fill" : "play.fill"
                )
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.14))
                )
            }
            .buttonStyle(.plain)

            Button {
                onAction("toggleStayAwake", [:])
            } label: {
                Label(
                    state.telemetry.stayAwakeActive ? "Awake On" : "Stay Awake",
                    systemImage: state.telemetry.stayAwakeActive ? "sun.max.fill" : "sun.max"
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(state.telemetry.stayAwakeActive ? .yellow : .white.opacity(0.82))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(state.telemetry.stayAwakeActive ? Color.yellow.opacity(0.20) : Color.white.opacity(0.10))
                )
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Text("\(state.settings.targetMinutes)m")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.58))

        }

    }

    private var feedbackBar: some View {

        HStack(spacing: 6) {

            Image(systemName: feedbackSymbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(feedbackTint)

            Text(state.feedback.message)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(feedbackTextColor)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(variantLabel)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.42))
                .lineLimit(1)

        }

    }

    private var statusColor: Color {

        switch state.phase {
        case .pulsing: accentColor
        case .denied:  .orange
        case .error:   .red
        default:       .white.opacity(0.55)
        }

    }

    private var feedbackSymbol: String {

        switch state.feedback.outcome {
        case .succeeded: "checkmark.circle.fill"
        case .denied:    "lock.slash.fill"
        case .failed:    "exclamationmark.triangle.fill"
        case .info:      "info.circle"
        }

    }

    private var feedbackTint: Color {

        switch state.feedback.outcome {
        case .succeeded: accentColor
        case .denied:    .orange
        case .failed:    .red
        case .info:      .white.opacity(0.65)
        }

    }

    private var feedbackTextColor: Color {

        switch state.feedback.outcome {
        case .denied: .orange.opacity(0.95)
        case .failed: .red.opacity(0.95)
        default:      .white.opacity(0.72)
        }

    }

}

// MARK: - Custom Core Animation Meter Control

/// Custom interactive control pairing native accessible SwiftUI buttons with explicit `CALayer`
/// Core Animation surfaces (`FocusPulseCadencePillRepresentable` and `FocusPulseMeterBarRepresentable`).
public struct FocusPulseMeterControl: View {

    // MARK: - Properties

    let selectedCadence: FocusCadence
    let progress: Double
    let accentNSColor: NSColor
    let policy: FocusPulseMotionPolicy
    let inspector: FocusPulseMotionInspector
    let onSelectCadence: @MainActor (FocusCadence) -> Void

    // MARK: - View Body

    /// Renders the Core Animation cadence selector above the Core Animation intensity bar.
    public var body: some View {

        let allCadences   = FocusCadence.allCases
        let selectedIndex = allCadences.firstIndex(of: selectedCadence) ?? 0

        VStack(alignment: .leading, spacing: 8) {

            ZStack {

                // Explicit Core Animation CALayer capsule slides behind native accessible buttons
                // without overriding system button hit-testing, keyboard focus, or VoiceOver traits.
                FocusPulseCadencePillRepresentable(
                    selectedIndex: selectedIndex,
                    segmentCount: allCadences.count,
                    accentColor: accentNSColor,
                    policy: policy,
                    inspector: inspector
                )

                HStack(spacing: 6) {

                    ForEach(allCadences) { cadence in

                        let isSelected = cadence == selectedCadence

                        Button {
                            onSelectCadence(cadence)
                        } label: {
                            HStack(spacing: 5) {

                                Image(systemName: cadence.symbolName)
                                    .font(.system(size: 10, weight: .semibold))

                                Text(cadence.displayName)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))

                            }
                            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.70))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cadence \(cadence.displayName)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])

                    }

                }
                .padding(3)

            }
            .frame(height: 28)

            FocusPulseMeterBarRepresentable(
                progress: progress,
                accentColor: accentNSColor,
                policy: policy,
                inspector: inspector
            )
            .frame(height: 6)
            .accessibilityLabel("Focus intensity \(Int((progress * 100).rounded())) percent")

        }

    }

}
