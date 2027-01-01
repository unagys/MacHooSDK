import AppKit
import SwiftUI
import MacHooSDK

// MARK: - Native MacHooUI AST Renderer for Simulator

/// Renders any declarative `MacHooViewNode` tree natively in SwiftUI inside `MacHooSimulator`,
/// forwarding interactive control callbacks back to the owning plugin over `MacHooIPCServer`.
public struct MacHooNodeRendererView: View {

    // MARK: - Properties

    @Environment(\.simulatorBindingStore) private var environmentBindings
    private let node: MacHooViewNode
    private let pluginID: String
    private let explicitBindings: SimulatorBindingStore?
    private let onAction: (String, [String: String]) -> Void

    // MARK: - Lifecycle

    /// Creates a native SwiftUI renderer for a declarative `MacHooViewNode`.
    ///
    /// - Parameters:
    ///   - node: Declarative AST subtree to render.
    ///   - pluginID: Owning plugin reverse-DNS identifier for action callbacks and binding authorization.
    ///   - bindings: Optional simulator binding store; falls back to `@Environment(\.simulatorBindingStore)`.
    ///   - onAction: Callback receiving `(actionID, parameters)` when the user interacts with a control.
    public init(
        node: MacHooViewNode,
        pluginID: String,
        bindings: SimulatorBindingStore? = nil,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        self.node             = node
        self.pluginID         = pluginID
        self.explicitBindings = bindings
        self.onAction         = onAction

    }

    // MARK: - View Body

    /// Validates cross-branch binding requirements once at the root and renders `node` natively.
    public var body: some View {

        let activeBindings  = explicitBindings ?? environmentBindings
        let reserves_camera = if case .cameraKeepoutRow = node { true } else { false }
        switch Result(catching: { try node.validatedBindingRequirements() }) {
        case .failure:
            SimulatorBoundUnavailableView(
                reserves_camera: reserves_camera,
                symbolName: "exclamationmark.triangle",
                title: "Bound Surface Invalid",
                subtitle: "Binding layout validation failed."
            )

        case .success(let requirements) where requirements.hasBindings:
            if let activeBindings {

                SimulatorBoundSurfaceGateView(
                    pluginID: pluginID,
                    reserves_camera: reserves_camera,
                    requirements: requirements,
                    bindings: activeBindings
                ) {

                    SimulatorNodeBodyView(
                        node: node,
                        pluginID: pluginID,
                        bindings: activeBindings,
                        onAction: onAction
                    )

                }

            } else {

                SimulatorBoundUnavailableView(
                    reserves_camera: reserves_camera,
                    symbolName: "lock.shield",
                    title: "Permissions Required",
                    subtitle: "Bound surfaces require effective host grants."
                )

            }

        case .success:
            SimulatorNodeBodyView(
                node: node,
                pluginID: pluginID,
                bindings: activeBindings,
                onAction: onAction
            )
        }

    }

}

// MARK: - Preview Camera Layout

extension NotchSurfaceKind {

    /// Mirrors the guide drawn by the simulator preview, including the hardware housing.
    var simulator_cutout: CameraCutoutMetrics {

        switch self {
        case .dynamicIsland: .standardPill
        case .hardwareNotch: CameraCutoutMetrics(width: 185, height: 32, horizontalClearance: 0)
        case .floating: .none
        }

    }

}

private extension HostEnvironmentInfo {

    var preview_cutout: CameraCutoutMetrics {

        cameraCutout.isPresent ? cameraCutout : surfaceKind.simulator_cutout

    }

}

/// Keeps the opening centered even when one flank is empty or much wider than its peer.
struct SimulatorCameraFlanks<Leading: View, Trailing: View>: View {

    @Environment(\.macHooEnvironment) private var environment
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {

        let cutout = environment.preview_cutout
        HStack(spacing: 0) {

            // A child can insist on its own minimum width. Clip overflowing pixels to this flank
            // without adding an outer `.contentShape`, which inflates child button AX and hit frames
            // across empty flank space all the way to the camera cutout edge.
            ZStack { leading() }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()

            // A flexible spacer only separates its neighbors. It can slide off the lens entirely.
            Spacer(minLength: 0)
                .frame(width: cutout.keepoutWidth, height: cutout.minimumBelowCameraOffset)

            ZStack { trailing() }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                .clipped()

        }

    }

}

// MARK: - Internal Recursive AST Body Renderer

private struct SimulatorNodeBodyView: View {

    @Environment(\.simulatorPresentation) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    @Environment(\.simulatorTransitionHint) private var transitionHint
    let node: MacHooViewNode
    let pluginID: String
    let bindings: SimulatorBindingStore?
    let onAction: (String, [String: String]) -> Void

    private var effectiveReduceMotion: Bool {

        SimulatorMotionPolicy.isReducedMotion(osReduceMotion: reduceMotion, environment: hostEnvironment)

    }

    private static func clockLabel(_ position: Double) -> String {

        let seconds = position.isFinite ? Int(min(max(0, position), 86_400)) : 0
        return String(format: "%d:%02d", seconds / 60, seconds % 60)

    }

    var body: some View {

        // On macOS 15 SwiftUI follows the recursive child type while counting list rows, even
        // for a finite tree. Erase only this simulator boundary so a child ends the static walk.
        AnyView(render(node))

    }

    // MARK: - Recursive Dispatch

    @ViewBuilder
    private func render(_ current: MacHooViewNode) -> some View {

        switch current {

        case .binding(let spec, let content, let alternate):
            if let bindings {

                renderBinding(spec: spec, content: content, alternate: alternate, bindings: bindings)

            }

        case .vstack(let spacing, let alignment, let children):
            VStack(alignment: horizontalAlignment(alignment), spacing: CGFloat(spacing)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                }
            }

        case .hstack(let spacing, let alignment, let children):
            HStack(alignment: verticalAlignment(alignment), spacing: CGFloat(spacing)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                }
            }

        case .zstack(let alignment, let children):
            ZStack(alignment: zAlignment(alignment)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                }
            }

        case .glassCard(let cornerRadius, let padding, let accentHex, let child):
            SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                .padding(CGFloat(padding))
                .background(
                    RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
                                .strokeBorder(
                                    (accentHex.flatMap(colorFromHex) ?? Color.white).opacity(0.2),
                                    lineWidth: 0.75
                                )
                        )
                )

        case .cameraKeepoutRow(let leading, let centerBelowCamera, let trailing):
            VStack(spacing: 4) {
                SimulatorCameraFlanks {
                    if let leading {
                        SimulatorNodeBodyView(node: leading, pluginID: pluginID, bindings: bindings, onAction: onAction)
                    }
                } trailing: {
                    if let trailing {
                        SimulatorNodeBodyView(node: trailing, pluginID: pluginID, bindings: bindings, onAction: onAction)
                    }
                }
                if let centerBelowCamera {
                    SimulatorNodeBodyView(node: centerBelowCamera, pluginID: pluginID, bindings: bindings, onAction: onAction)
                }
            }

        case .scroll(let axis, let maxHeight, let child):
            ScrollView(axis == .horizontal ? .horizontal : .vertical) {
                SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
            }
            .frame(maxHeight: maxHeight.map { CGFloat($0) })

        case .text(let value, let style, let weight, let colorHex, let lineLimit):
            let baseFont   = fontFor(style: style, weight: weight)
            let useTabular = transitionHint == .numericText && !effectiveReduceMotion
            Text(value)
                .font(useTabular ? baseFont.monospacedDigit() : baseFont)
                .foregroundStyle(colorHex.flatMap(colorFromHex) ?? .primary)
                .lineLimit(lineLimit)

        case .symbol(let name, let size, let weight, let colorHex):
            let reducedMotion = effectiveReduceMotion
            let symbolPolicy  = transitionHint.map {
                SimulatorMotionPolicy.resolve(hint: $0, reducedMotion: reducedMotion)
            }
            let symbolTransition: ContentTransition = {
                if let symbolPolicy {

                    if symbolPolicy.curve == .none { return .identity }
                    if reducedMotion || symbolPolicy.hint == .crossfade { return symbolPolicy.contentTransition }
                    if presentation?.replaceSymbols == true { return .symbolEffect(.replace) }
                    return symbolPolicy.contentTransition

                }
                return presentation?.replaceSymbols == true && !reducedMotion ? .symbolEffect(.replace) : .identity
            }()
            let symbolAnimation: Animation? = {
                if let symbolPolicy { return symbolPolicy.animation }
                return presentation?.replaceSymbols == true && !reducedMotion ? .default : nil
            }()
            Image(systemName: name)
                .contentTransition(symbolTransition)
                .animation(symbolAnimation, value: name)
                .font(.system(size: CGFloat(size), weight: fontWeight(weight)))
                .foregroundStyle(colorHex.flatMap(colorFromHex) ?? .primary)

        case .badge(let text, let colorHex, let symbolName):
            HStack(spacing: 4) {
                if let symbolName {
                    Image(systemName: symbolName).font(.caption2.weight(.semibold))
                }
                Text(text).font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill((colorHex.flatMap(colorFromHex) ?? .accentColor).opacity(0.22)))
            .foregroundStyle(colorHex.flatMap(colorFromHex) ?? .accentColor)

        case .progress(let value, let label, let colorHex, let circular):
            if let value {
                if circular {
                    ProgressView(value: min(max(value, 0), 1))
                        .progressViewStyle(.circular)
                        .tint(colorHex.flatMap(colorFromHex) ?? .accentColor)
                } else {
                    ProgressView(value: min(max(value, 0), 1)) {
                        if let label { Text(label).font(.caption) }
                    }
                    .tint(colorHex.flatMap(colorFromHex) ?? .accentColor)
                }
            } else {
                ProgressView {
                    if let label { Text(label).font(.caption) }
                }
            }

        case .gauge(let value, let minVal, let maxVal, let label, let unit, let colorHex):
            let clamped = min(max(value, minVal), maxVal)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(label).font(.caption.weight(.medium))
                    Spacer()
                    Text(unit.map { "\(Int(clamped.rounded()))\($0)" } ?? String(format: "%.1f", clamped))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: clamped - minVal, total: max(1e-6, maxVal - minVal))
                    .tint(colorHex.flatMap(colorFromHex) ?? .accentColor)
            }

        case .sparkline(let samples, let colorHex, let height):
            SimulatorSparklineView(samples: samples, color: colorHex.flatMap(colorFromHex) ?? .accentColor)
                .frame(height: CGFloat(height))

        case .image(let base64Data, let width, let height, let cornerRadius):
            if let data = Data(base64Encoded: base64Data), let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: CGFloat(width), height: CGFloat(height))
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: CGFloat(width), height: CGFloat(height))
            }

        case .button(let id, let title, let symbolName, let role, let parameters):
            Button(role: role == .destructive ? .destructive : nil) {
                onAction(id, parameters)
            } label: {
                HStack(spacing: 4) {
                    if let symbolName { Image(systemName: symbolName) }
                    Text(title)
                }
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .tint(role == .primary ? .accentColor : nil)
            .controlSize(.small)

        case .toggle(let key, let title, let isOn, let actionID):
            Toggle(title, isOn: Binding(
                get: { isOn },
                set: { next in onAction(actionID, ["key": key, "value": next ? "true" : "false"]) }
            ))
            .font(.caption)

        case .slider(let key, let title, let value, let minVal, let maxVal, let step, let actionID):
            SimulatorSliderView(
                key: key,
                title: title,
                value: value,
                minVal: minVal,
                maxVal: maxVal,
                step: step,
                actionID: actionID,
                onAction: onAction
            )

        case .picker(let key, let title, let options, let selectedID, let actionID):
            Picker(title, selection: Binding(
                get: { selectedID },
                set: { next in onAction(actionID, ["key": key, "value": next]) }
            )) {
                ForEach(options) { option in
                    Text(option.label).tag(option.id)
                }
            }
            .font(.caption)

        case .textField(let key, let placeholder, let value, let submitActionID):
            SimulatorTextInputRow(
                placeholder: placeholder,
                initialValue: value,
                isSecure: false,
                onSubmit: { submitted in onAction(submitActionID, ["key": key, "value": submitted]) }
            )

        case .dropZone(let id, let title, let subtitle, _, let actionID):
            Button {
                onAction(actionID, ["dropZoneID": id])
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.title3)
                    Text(title).font(.caption.weight(.semibold))
                    if let subtitle { Text(subtitle).font(.caption2).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary)
                )
            }
            .buttonStyle(.plain)

        case .divider:
            Divider()

        case .spacer(let minLength):
            Spacer(minLength: minLength.map { CGFloat($0) })

        case .padded(let top, let leading, let bottom, let trailing, let child):
            SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                .padding(
                    EdgeInsets(
                        top: CGFloat(top),
                        leading: CGFloat(leading),
                        bottom: CGFloat(bottom),
                        trailing: CGFloat(trailing)
                    )
                )

        case .keyed(let id, let child):
            let keyedPolicy = transitionHint.map {
                SimulatorMotionPolicy.resolve(hint: $0, reducedMotion: effectiveReduceMotion)
            }
            SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                .transition(keyedPolicy?.branchTransition ?? .identity)
                .id(id)

        case .liveTimer(let referenceEpochSeconds, let style, _, let fontStyle, let color):
            let refDate = Date(timeIntervalSince1970: referenceEpochSeconds)
            let textStyle: Text.DateStyle = switch style {
            case .timer: .timer
            case .relative: .relative
            case .offset: .offset
            }
            Text(refDate, style: textStyle)
                .font(fontFor(style: fontStyle, weight: .medium))
                .foregroundStyle(color.map(resolveColorToken) ?? .primary)

        case .waveform(let levels, let color, let height):
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule(style: .continuous)
                        .fill(color.map(resolveColorToken) ?? .accentColor)
                        .frame(width: 3, height: max(3, CGFloat(min(max(level, 0), 1)) * CGFloat(height)))
                }
            }
            .frame(height: CGFloat(height))

        case .activityRings(let rings, let size, let lineWidth):
            ZStack {
                ForEach(Array(rings.enumerated()), id: \.offset) { idx, ring in
                    let inset = CGFloat(idx) * (CGFloat(lineWidth) + 2)
                    Circle()
                        .stroke(resolveColorToken(ring.color).opacity(0.22), lineWidth: CGFloat(lineWidth))
                        .padding(inset)
                    Circle()
                        .trim(from: 0, to: CGFloat(min(max(ring.value, 0), 1)))
                        .stroke(
                            resolveColorToken(ring.color),
                            style: StrokeStyle(lineWidth: CGFloat(lineWidth), lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .padding(inset)
                }
            }
            .frame(width: CGFloat(size), height: CGFloat(size))

        case .appIcon(let bundleID, let size, let cornerRadius):
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: CGFloat(size), height: CGFloat(size))
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous))
            } else {
                Image(systemName: "app.dashed")
                    .frame(width: CGFloat(size), height: CGFloat(size))
            }

        case .filePreview(let path, let size, let cornerRadius):
            let icon = NSWorkspace.shared.icon(forFile: path)
            Image(nsImage: icon)
                .resizable()
                .frame(width: CGFloat(size), height: CGFloat(size))
                .clipShape(RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous))

        case .grid(let columns, let spacing, let children):
            let gridItems = Array(repeating: GridItem(.flexible(), spacing: CGFloat(spacing)), count: max(1, columns))
            LazyVGrid(columns: gridItems, spacing: CGFloat(spacing)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                }
            }

        case .segmented(let key, let options, let selectedID, let actionID):
            Picker("", selection: Binding(
                get: { selectedID },
                set: { next in onAction(actionID, ["key": key, "value": next]) }
            )) {
                ForEach(options) { option in
                    Text(option.label).tag(option.id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

        case .disclosure(let id, let title, let symbolName, let isExpanded, let actionID, let child):
            SimulatorDisclosureView(
                disclosureID: id,
                title: title,
                symbolName: symbolName,
                initialExpanded: isExpanded,
                actionID: actionID,
                onAction: onAction
            ) {
                SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
            }

        case .secureField(let key, let placeholder, let submitActionID):
            SimulatorTextInputRow(
                placeholder: placeholder,
                initialValue: "",
                isSecure: true,
                onSubmit: { submitted in onAction(submitActionID, ["key": key, "value": submitted]) }
            )

        case .textArea(let key, let placeholder, let value, let maxHeight, let submitActionID):
            SimulatorTextAreaRow(
                placeholder: placeholder,
                initialValue: value,
                maxHeight: CGFloat(maxHeight),
                onSubmit: { submitted in onAction(submitActionID, ["key": key, "value": submitted]) }
            )

        case .stepper(let key, let title, let value, let minVal, let maxVal, let step, let unit, let actionID):
            Stepper(
                value: Binding(
                    get: { min(max(value, minVal), maxVal) },
                    set: { next in onAction(actionID, ["key": key, "value": String(next)]) }
                ),
                in: minVal...maxVal,
                step: step
            ) {
                Text("\(title): \(Int(value.rounded()))\(unit ?? "")").font(.caption)
            }

        case .markdown(let text, let maxLines, let color):
            let attributed = (try? AttributedString(markdown: text)) ?? AttributedString(text)
            Text(attributed)
                .font(.caption)
                .foregroundStyle(color.map(resolveColorToken) ?? .primary)
                .lineLimit(maxLines)

        case .copyableCode(let text, let label, let masked):
            HStack(spacing: 6) {
                if let label { Text(label).font(.caption2).foregroundStyle(.secondary) }
                Text(masked ? String(repeating: "•", count: min(8, text.count)) : text)
                    .font(.caption.monospaced())
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc").font(.caption2)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.08)))

        case .timedLyrics(let lines, _, let elapsedAtAnchor, _, _, let showRomanization, let accent):
            let index = lines.lastIndex(where: { elapsedAtAnchor >= $0.startSeconds }) ?? 0
            let compact = presentation?.lyricLines ?? (presentation == nil ? 1 : nil)
            let start = compact == nil ? 0 : index
            let count = compact ?? lines.count
            let rows = LazyVStack(alignment: .leading, spacing: 3) {

                ForEach(lines.dropFirst(start).prefix(max(0, count))) { line in

                    let label = VStack(alignment: .leading, spacing: 3) {

                        Text(verbatim: line.text)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(line.id == lines[index].id ? accent.map(resolveColorToken) ?? .primary : .secondary)
                        if showRomanization, let rom = line.romanization, !rom.isEmpty {

                            Text(verbatim: rom).font(.caption).foregroundStyle(.secondary)

                        }

                    }
                    if let action = presentation?.lyricSeekActionID {

                        Button { onAction(action, ["seconds": String(line.startSeconds)]) } label: { label }
                            .buttonStyle(.plain)

                    } else {

                        label

                    }

                }
                if lines.isEmpty { Text("No timed lyrics").font(.caption).foregroundStyle(.secondary) }

            }
            if compact == nil {

                ScrollViewReader { reader in

                    ScrollView { rows }
                        .onChange(of: lines.indices.contains(index) ? lines[index].id : nil, initial: true) { _, id in

                            if let id { reader.scrollTo(id, anchor: .center) }

                        }

                }

            } else {

                rows

            }

        case .animated(let hint, let child):
            SimulatorAnimatedView(
                hint: hint,
                child: child,
                pluginID: pluginID,
                bindings: bindings,
                onAction: onAction
            )

        case .localizedText(let content, let style, let weight, let color, let lineLimit):
            Text(content.resolve(for: Locale.current.identifier))
                .font(fontFor(style: style, weight: weight))
                .foregroundStyle(color.map(resolveColorToken) ?? .primary)
                .lineLimit(lineLimit)

        case .styled(
            let minWidth, let maxWidth, let minHeight, let maxHeight,
            let opacity, let cornerRadius, let background, let border,
            let borderWidth, let clipped, let child
        ):
            let shape = RoundedRectangle(cornerRadius: CGFloat(cornerRadius ?? 0), style: .continuous)
            SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                .frame(
                    minWidth: minWidth.map { CGFloat($0) },
                    maxWidth: maxWidth.map { CGFloat($0) },
                    minHeight: minHeight.map { CGFloat($0) },
                    maxHeight: maxHeight.map { CGFloat($0) }
                )
                .background {
                    if let background {
                        shape.fill(resolveColorToken(background))
                    }
                }
                .overlay {
                    if let border, borderWidth > 0 {
                        shape.strokeBorder(resolveColorToken(border), lineWidth: CGFloat(borderWidth))
                    }
                }
                .clipShape(clipped ? AnyShape(shape) : AnyShape(Rectangle()))
                .opacity(opacity)

        case .presentation(let style, let child, let detail):
            SimulatorPresentation(
                style: style,
                child: child,
                detail: detail,
                pluginID: pluginID,
                bindings: bindings,
                onAction: onAction
            )

        case .hoverOverlay(let scrimOpacity, let transition, let content, let overlay):
            SimulatorHoverOverlayView(
                scrimOpacity: scrimOpacity,
                transition: transition,
                contentNode: content,
                overlayNode: overlay,
                pluginID: pluginID,
                bindings: bindings,
                onAction: onAction
            )

        case .mediaArtwork(let base64Data, _, let size, let cornerRadius):
            if let base64Data, let data = Data(base64Encoded: base64Data), let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: CGFloat(size), height: CGFloat(size))
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
                        .fill(Color.white.opacity(0.1))
                    Image(systemName: "music.note")
                        .font(.system(size: CGFloat(size) * 0.28))
                        .foregroundStyle(.secondary)
                }
                .frame(width: CGFloat(size), height: CGFloat(size))
            }

        case .mediaProgress(_, let elapsedAtAnchor, let duration, _, _, let seekActionID, let color):
            let total = max(1e-6, duration)
            if let seekActionID, duration > 0 {
                Slider(
                    value: Binding(
                        get: { min(max(elapsedAtAnchor, 0), duration) },
                        set: { next in onAction(seekActionID, ["seconds": String(next)]) }
                    ),
                    in: 0...duration
                )
                .tint(color.map(resolveColorToken) ?? .accentColor)
            } else {
                ProgressView(value: min(max(elapsedAtAnchor, 0), total), total: total)
                    .tint(color.map(resolveColorToken) ?? .accentColor)
            }

            if let presentation, presentation.compactProgress != true {

                HStack {

                    Text(Self.clockLabel(elapsedAtAnchor))
                    Spacer()
                    Text("-\(Self.clockLabel(max(0, duration - elapsedAtAnchor)))")

                }.font(.caption.monospacedDigit())

            }

        case .contextMenu(let items, let child):
            SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
                .contextMenu {
                    ForEach(items) { item in
                        Button(role: item.role == .destructive ? .destructive : nil) {
                            onAction(item.actionID, item.parameters)
                        } label: {
                            if let symbol = item.symbolName {
                                Label(item.title, systemImage: symbol)
                            } else {
                                Text(item.title)
                            }
                        }
                    }
                }

        case .link(let title, let urlString, let symbolName, let color):
            if let url = URL(string: urlString) {
                Link(destination: url) {
                    HStack(spacing: 4) {
                        if let symbolName { Image(systemName: symbolName) }
                        Text(title)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color.map(resolveColorToken) ?? .accentColor)
                }
            } else {
                Text(title).font(.caption)
            }

        case .colorPicker(let key, let title, let hexValue, let actionID):
            SimulatorColorPickerView(
                key: key,
                title: title,
                hexValue: hexValue,
                actionID: actionID,
                onAction: onAction
            )

        case .datePicker(let key, let title, let epochSeconds, let components, let actionID):
            let displayed: DatePickerComponents = switch components {
            case .date: .date
            case .time: .hourAndMinute
            case .dateAndTime: [.date, .hourAndMinute]
            }
            DatePicker(
                title,
                selection: Binding(
                    get: { Date(timeIntervalSince1970: epochSeconds) },
                    set: { next in
                        onAction(actionID, ["key": key, "epochSeconds": String(next.timeIntervalSince1970)])
                    }
                ),
                displayedComponents: displayed
            )
            .font(.caption)

        }

    }

    // MARK: - Typed Binding Dispatch

    @ViewBuilder
    private func renderBinding(
        spec: MacHooBinding,
        content: MacHooViewNode?,
        alternate: MacHooViewNode?,
        bindings: SimulatorBindingStore
    ) -> some View {

        switch spec {
        case .text(let source, let style, let weight, let color, let lineLimit):
            SimulatorBoundTextLeafView(
                source: source,
                style: style,
                weight: weight,
                color: color,
                lineLimit: lineLimit,
                pluginID: pluginID,
                bindings: bindings
            )

        case .image(let source, let size, let cornerRadius):
            SimulatorBoundImageLeafView(
                source: source,
                size: size,
                cornerRadius: cornerRadius,
                pluginID: pluginID,
                bindings: bindings
            )

        case .symbol(let source, let size, let color):
            SimulatorBoundSymbolLeafView(
                source: source,
                size: size,
                color: color,
                pluginID: pluginID,
                bindings: bindings
            )

        case .progress(let source, let color):
            SimulatorBoundProgressLeafView(
                source: source,
                color: color,
                pluginID: pluginID,
                bindings: bindings
            )

        case .list(let source, let limit):
            SimulatorBoundListLeafView(
                source: source,
                limit: limit,
                pluginID: pluginID,
                bindings: bindings
            )

        case .action(let command, let title):
            SimulatorBoundActionLeafView(
                command: command,
                title: title,
                pluginID: pluginID,
                bindings: bindings
            )

        case .toggle(let control, let title):
            SimulatorBoundToggleLeafView(
                control: control,
                title: title,
                pluginID: pluginID,
                bindings: bindings
            )

        case .when(let condition):
            SimulatorBoundWhenBranchView(
                condition: condition,
                content: content,
                alternate: alternate,
                pluginID: pluginID,
                bindings: bindings,
                onAction: onAction
            )

        case .enabled(let condition):
            if let content {

                SimulatorBoundEnabledModifierView(
                    condition: condition,
                    content: content,
                    pluginID: pluginID,
                    bindings: bindings,
                    onAction: onAction
                )

            }

        case .tint(let condition, let active, let inactive):
            if let content {

                SimulatorBoundTintModifierView(
                    condition: condition,
                    active: active,
                    inactive: inactive,
                    content: content,
                    pluginID: pluginID,
                    bindings: bindings,
                    onAction: onAction
                )

            }
        }

    }

    // MARK: - Token Resolution Helpers

    private func horizontalAlignment(_ alignment: MacHooStackAlignment) -> HorizontalAlignment {

        switch alignment {
        case .leading: .leading
        case .trailing: .trailing
        default: .center
        }

    }

    private func verticalAlignment(_ alignment: MacHooStackAlignment) -> VerticalAlignment {

        switch alignment {
        case .top: .top
        case .bottom: .bottom
        default: .center
        }

    }

    private func zAlignment(_ alignment: MacHooStackAlignment) -> Alignment {

        switch alignment {
        case .leading: .leading
        case .trailing: .trailing
        case .top: .top
        case .bottom: .bottom
        case .center: .center
        }

    }

    private func fontWeight(_ weight: MacHooFontWeight) -> Font.Weight {

        switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        }

    }

    private func fontFor(style: MacHooFontStyle, weight: MacHooFontWeight) -> Font {

        let w = fontWeight(weight)
        switch style {
        case .title: return .system(size: 18, weight: w)
        case .headline: return .system(size: 14, weight: w)
        case .subheadline: return .system(size: 12, weight: w)
        case .body: return .system(size: 13, weight: w)
        case .caption: return .system(size: 11, weight: w)
        case .monospaced: return .system(size: 12, weight: w, design: .monospaced)
        case .monospacedDigit: return .system(size: 13, weight: w).monospacedDigit()
        }

    }

    private func resolveColorToken(_ token: MacHooColorToken) -> Color {

        switch token {
        case .primary: .primary
        case .secondary: .secondary
        case .tertiary: Color.primary.opacity(0.45)
        case .accent: .accentColor
        case .positive: .green
        case .warning: .orange
        case .destructive: .red
        case .info: .blue
        case .custom(let hex): colorFromHex(hex) ?? .primary
        }

    }

    private func colorFromHex(_ hex: String) -> Color? {

        SimulatorColorCodec.color(fromHex: hex)

    }

}

// MARK: - Stateful Disclosure, Slider & Color Controls

internal enum SimulatorColorCodec {

    static func color(fromHex hex: String) -> Color? {

        let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard stripped.count == 6 || stripped.count == 8, let raw = UInt64(stripped, radix: 16) else {

            return nil

        }
        if stripped.count == 6 {

            return Color(
                red: Double((raw >> 16) & 0xFF) / 255.0,
                green: Double((raw >> 8) & 0xFF) / 255.0,
                blue: Double(raw & 0xFF) / 255.0
            )

        }
        return Color(
            red: Double((raw >> 24) & 0xFF) / 255.0,
            green: Double((raw >> 16) & 0xFF) / 255.0,
            blue: Double((raw >> 8) & 0xFF) / 255.0,
            opacity: Double(raw & 0xFF) / 255.0
        )

    }

    static func normalizeHex(_ hex: String) -> String {

        let trimmed  = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        return "#\(stripped.uppercased())"

    }

    static func hexString(from color: Color, includeAlpha: Bool) -> String? {

        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = max(0, min(255, Int((rgb.redComponent * 255).rounded())))
        let g = max(0, min(255, Int((rgb.greenComponent * 255).rounded())))
        let b = max(0, min(255, Int((rgb.blueComponent * 255).rounded())))
        if includeAlpha {

            let a = max(0, min(255, Int((rgb.alphaComponent * 255).rounded())))
            return String(format: "#%02X%02X%02X%02X", r, g, b, a)

        }
        return String(format: "#%02X%02X%02X", r, g, b)

    }

    static func hasAlphaChannel(_ hex: String) -> Bool {

        let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        return stripped.count == 8

    }

}

/// Owns local expansion state for `.disclosure` nodes so collapsible sections with `actionID == nil`
/// toggle smoothly with zero IPC, matching native host disclosure behavior.
@MainActor
internal final class SimulatorDisclosureController: ObservableObject {

    @Published private(set) var isExpanded: Bool

    private var boundDisclosureID: String
    private var lastInitialExpanded: Bool

    init(disclosureID: String, initialExpanded: Bool) {

        self.boundDisclosureID   = disclosureID
        self.lastInitialExpanded = initialExpanded
        self.isExpanded          = initialExpanded

    }

    func setExpanded(
        _ next: Bool,
        disclosureID: String,
        actionID: String?,
        onAction: (String, [String: String]) -> Void
    ) {

        isExpanded = next
        if let actionID {

            onAction(actionID, ["id": disclosureID, "expanded": next ? "true" : "false"])

        }

    }

    func syncExternal(disclosureID: String, initialExpanded: Bool) {

        if disclosureID != boundDisclosureID {

            boundDisclosureID   = disclosureID
            lastInitialExpanded = initialExpanded
            isExpanded          = initialExpanded
            return

        }
        if initialExpanded != lastInitialExpanded {

            lastInitialExpanded = initialExpanded
            isExpanded          = initialExpanded

        }

    }

}

private struct SimulatorDisclosureView<Content: View>: View {

    let disclosureID: String
    let title: String
    let symbolName: String?
    let initialExpanded: Bool
    let actionID: String?
    let onAction: (String, [String: String]) -> Void
    let content: () -> Content

    @StateObject private var controller: SimulatorDisclosureController

    init(
        disclosureID: String,
        title: String,
        symbolName: String?,
        initialExpanded: Bool,
        actionID: String?,
        onAction: @escaping (String, [String: String]) -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {

        self.disclosureID    = disclosureID
        self.title           = title
        self.symbolName      = symbolName
        self.initialExpanded = initialExpanded
        self.actionID        = actionID
        self.onAction        = onAction
        self.content         = content
        self._controller     = StateObject(
            wrappedValue: SimulatorDisclosureController(
                disclosureID: disclosureID,
                initialExpanded: initialExpanded
            )
        )

    }

    var body: some View {

        let activeController = controller
        DisclosureGroup(
            isExpanded: Binding(
                get: { activeController.isExpanded },
                set: { next in
                    activeController.setExpanded(
                        next,
                        disclosureID: disclosureID,
                        actionID: actionID,
                        onAction: onAction
                    )
                }
            )
        ) {
            content()
                .padding(.top, 4)
        } label: {
            HStack(spacing: 5) {
                if let symbolName { Image(systemName: symbolName) }
                Text(title).font(.caption.weight(.medium))
            }
        }
        .onChange(of: disclosureID) { _, nextID in
            activeController.syncExternal(disclosureID: nextID, initialExpanded: initialExpanded)
        }
        .onChange(of: initialExpanded) { _, nextExpanded in
            activeController.syncExternal(disclosureID: disclosureID, initialExpanded: nextExpanded)
        }

    }

}

/// Buffers continuous slider drag ticks locally and emits a single commit action on drag completion
/// (or immediately for discrete non-drag edits), avoiding per-tick writes while preserving final values.
@MainActor
internal final class SimulatorSliderController: ObservableObject {

    @Published private(set) var draftValue: Double
    private(set) var isEditing: Bool = false
    private(set) var committedValue: Double

    private var hasPendingDraft: Bool = false
    private var boundKey: String
    private var boundActionID: String
    private var safeMin: Double
    private var safeMax: Double
    private var validStep: Double?
    private var latestOnAction: ((String, [String: String]) -> Void)?

    init(
        key: String,
        actionID: String,
        value: Double,
        minVal: Double,
        maxVal: Double,
        step: Double?,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        let resolved        = Self.resolveBounds(value: value, minVal: minVal, maxVal: maxVal, step: step)
        self.boundKey       = key
        self.boundActionID  = actionID
        self.safeMin        = resolved.min
        self.safeMax        = resolved.max
        self.validStep      = resolved.step
        self.draftValue     = resolved.value
        self.committedValue = resolved.value
        self.latestOnAction = onAction

    }

    var resolvedRange: ClosedRange<Double> { safeMin...safeMax }
    var resolvedStep: Double? { validStep }

    func updateDraft(_ rawNext: Double, onAction: ((String, [String: String]) -> Void)? = nil) {

        if let onAction { latestOnAction = onAction }
        let snapped = Self.snap(rawNext, min: safeMin, max: safeMax, step: validStep)
        draftValue  = snapped
        if isEditing {

            hasPendingDraft = (snapped != committedValue)
            return

        }
        guard snapped != committedValue else {

            hasPendingDraft = false
            return

        }
        committedValue  = snapped
        hasPendingDraft = false
        latestOnAction?(boundActionID, ["key": boundKey, "value": Self.formatWireValue(snapped)])

    }

    func editingChanged(_ editing: Bool, onAction: ((String, [String: String]) -> Void)? = nil) {

        if let onAction { latestOnAction = onAction }
        if editing {

            isEditing = true
            return

        }
        isEditing = false
        commitPendingDraftIfNeeded()

    }

    func flushOnDisappear() {

        guard isEditing else { return }
        isEditing = false
        commitPendingDraftIfNeeded()

    }

    func syncExternal(
        key: String,
        actionID: String,
        value: Double,
        minVal: Double,
        maxVal: Double,
        step: Double?,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        let resolved   = Self.resolveBounds(value: value, minVal: minVal, maxVal: maxVal, step: step)
        let replaced   = key != boundKey || actionID != boundActionID
            || safeMin != resolved.min || safeMax != resolved.max || validStep != resolved.step
        latestOnAction = onAction
        boundActionID  = actionID
        safeMin        = resolved.min
        safeMax        = resolved.max
        validStep      = resolved.step

        // A reset or visibility change retires the old action. Never retarget a pending drag.
        if replaced {

            boundKey        = key
            isEditing       = false
            hasPendingDraft = false
            committedValue  = resolved.value
            draftValue      = resolved.value
            return

        }

        committedValue = resolved.value
        if !isEditing {

            draftValue      = resolved.value
            hasPendingDraft = false

        }

    }

    private func commitPendingDraftIfNeeded() {

        guard hasPendingDraft, draftValue != committedValue else {

            hasPendingDraft = false
            return

        }
        let finalValue  = draftValue
        committedValue  = finalValue
        hasPendingDraft = false
        latestOnAction?(boundActionID, ["key": boundKey, "value": Self.formatWireValue(finalValue)])

    }

    static func resolveBounds(
        value: Double,
        minVal: Double,
        maxVal: Double,
        step: Double?
    ) -> (min: Double, max: Double, step: Double?, value: Double) {

        let validBounds = minVal.isFinite && maxVal.isFinite && maxVal > minVal
            && (maxVal - minVal).isFinite && (maxVal - minVal) >= MacHooUIValidationLimits.minNumericSpan
        let resolvedMin = validBounds ? minVal : 0.0
        let resolvedMax = validBounds ? maxVal : 1.0
        let span        = resolvedMax - resolvedMin
        let resolvedStep: Double? = {
            guard let step, step.isFinite, step >= MacHooUIValidationLimits.minNumericSpan, step <= span else {

                return nil

            }
            return step
        }()
        let clamped = value.isFinite ? min(max(value, resolvedMin), resolvedMax) : resolvedMin
        let snapped = snap(clamped, min: resolvedMin, max: resolvedMax, step: resolvedStep)
        return (min: resolvedMin, max: resolvedMax, step: resolvedStep, value: snapped)

    }

    static func snap(_ raw: Double, min minVal: Double, max maxVal: Double, step: Double?) -> Double {

        let clamped = raw.isFinite ? min(max(raw, minVal), maxVal) : minVal
        guard let step else {

            return clamped == 0 ? 0.0 : clamped

        }
        let upperTolerance = Swift.min(1e-6, step * 1e-4)
        if abs(clamped - maxVal) <= upperTolerance {

            return maxVal == 0 ? 0.0 : maxVal

        }
        let nearest = ((clamped - minVal) / step).rounded()
        let snapped = min(max(minVal + nearest * step, minVal), maxVal)
        return snapped == 0 ? 0.0 : snapped

    }

    static func formatWireValue(_ value: Double) -> String {

        String(value == 0 ? 0.0 : value)

    }

}

private struct SimulatorSliderView: View {

    let key: String
    let title: String?
    let value: Double
    let minVal: Double
    let maxVal: Double
    let step: Double?
    let actionID: String
    let onAction: (String, [String: String]) -> Void

    @StateObject private var controller: SimulatorSliderController

    init(
        key: String,
        title: String?,
        value: Double,
        minVal: Double,
        maxVal: Double,
        step: Double?,
        actionID: String,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        self.key         = key
        self.title       = title
        self.value       = value
        self.minVal      = minVal
        self.maxVal      = maxVal
        self.step        = step
        self.actionID    = actionID
        self.onAction    = onAction
        self._controller = StateObject(
            wrappedValue: SimulatorSliderController(
                key: key,
                actionID: actionID,
                value: value,
                minVal: minVal,
                maxVal: maxVal,
                step: step,
                onAction: onAction
            )
        )

    }

    var body: some View {

        let activeController = controller
        let binding = Binding<Double>(
            get: { activeController.draftValue },
            set: { next in activeController.updateDraft(next, onAction: onAction) }
        )

        VStack(alignment: .leading, spacing: 2) {
            if let title {
                HStack {
                    Text(title).font(.caption)
                    Spacer()
                    Text(String(format: "%.2f", activeController.draftValue))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let validStep = activeController.resolvedStep {
                Slider(
                    value: binding,
                    in: activeController.resolvedRange,
                    step: validStep,
                    onEditingChanged: { editing in activeController.editingChanged(editing, onAction: onAction) }
                )
            } else {
                Slider(
                    value: binding,
                    in: activeController.resolvedRange,
                    onEditingChanged: { editing in activeController.editingChanged(editing, onAction: onAction) }
                )
            }
        }
        .onChange(of: key) { _, _ in sync() }
        .onChange(of: actionID) { _, _ in sync() }
        .onChange(of: value) { _, _ in sync() }
        .onChange(of: minVal) { _, _ in sync() }
        .onChange(of: maxVal) { _, _ in sync() }
        .onChange(of: step) { _, _ in sync() }
        .onDisappear { activeController.flushOnDisappear() }

    }

    private func sync() {

        controller.syncExternal(
            key: key,
            actionID: actionID,
            value: value,
            minVal: minVal,
            maxVal: maxVal,
            step: step,
            onAction: onAction
        )

    }

}

/// Coalesces rapid continuous `ColorPicker` drag ticks via a cancellable trailing debounce while
/// flushing any pending final selection on view disappear to guarantee lifecycle safety.
@MainActor
internal final class SimulatorColorPickerController: ObservableObject {

    @Published private(set) var draftColor: Color
    private(set) var draftHex: String
    private(set) var committedHex: String
    private(set) var supportsOpacity: Bool

    private var pendingHex: String?
    private var boundKey: String
    private var boundActionID: String
    private var latestOnAction: ((String, [String: String]) -> Void)?
    private let debounceNanoseconds: UInt64
    private(set) var pendingCommit: Task<Void, Never>?

    init(
        key: String,
        actionID: String,
        hexValue: String,
        debounceNanoseconds: UInt64 = 150_000_000,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        let normalized           = SimulatorColorCodec.normalizeHex(hexValue)
        self.boundKey            = key
        self.boundActionID       = actionID
        self.supportsOpacity     = SimulatorColorCodec.hasAlphaChannel(normalized)
        self.draftHex            = normalized
        self.committedHex        = normalized
        self.draftColor          = SimulatorColorCodec.color(fromHex: normalized) ?? .accentColor
        self.debounceNanoseconds = debounceNanoseconds
        self.latestOnAction      = onAction

    }

    deinit {

        pendingCommit?.cancel()

    }

    private func cancelPendingCommit() {

        pendingCommit?.cancel()
        pendingCommit = nil

    }

    func selectColor(_ next: Color, onAction: ((String, [String: String]) -> Void)? = nil) {

        if let onAction { latestOnAction = onAction }
        draftColor = next
        guard let hex = SimulatorColorCodec.hexString(from: next, includeAlpha: supportsOpacity) else { return }
        selectHex(hex)

    }

    func selectHex(_ rawHex: String) {

        let normalized = SimulatorColorCodec.normalizeHex(rawHex)
        draftHex       = normalized
        if let parsed = SimulatorColorCodec.color(fromHex: normalized) {

            draftColor = parsed

        }

        if normalized == committedHex {

            pendingHex = nil
            cancelPendingCommit()
            return

        }
        guard normalized != pendingHex else { return }

        cancelPendingCommit()
        pendingHex    = normalized
        let deadline  = ContinuousClock.now + .nanoseconds(debounceNanoseconds)
        pendingCommit = Task { @MainActor [weak self] in
            do {

                try await Task.sleep(until: deadline, clock: .continuous)

            } catch { return }
            guard !Task.isCancelled, let self else { return }
            // The callback may perform cancellable storage work. Do not cancel its own delivery task.
            pendingCommit = nil
            flushPending()
        }

    }

    func flushPending() {

        cancelPendingCommit()
        guard let hex = pendingHex, hex != committedHex else {

            pendingHex = nil
            return

        }
        pendingHex   = nil
        committedHex = hex
        latestOnAction?(boundActionID, ["key": boundKey, "value": hex])

    }

    func handleDisappear() {

        flushPending()

    }

    func syncExternal(
        key: String,
        actionID: String,
        hexValue: String,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        let normalized = SimulatorColorCodec.normalizeHex(hexValue)
        let replaced   = key != boundKey || actionID != boundActionID
        latestOnAction = onAction
        boundActionID  = actionID

        if replaced {

            cancelPendingCommit()
            boundKey        = key
            pendingHex      = nil
            supportsOpacity = SimulatorColorCodec.hasAlphaChannel(normalized)
            committedHex    = normalized
            draftHex        = normalized
            draftColor      = SimulatorColorCodec.color(fromHex: normalized) ?? .accentColor
            return

        }

        supportsOpacity = SimulatorColorCodec.hasAlphaChannel(normalized)
        if let pending = pendingHex {

            if normalized == pending {

                cancelPendingCommit()
                pendingHex   = nil
                committedHex = normalized

            }
            return

        }

        if normalized != committedHex {

            committedHex = normalized
            draftHex     = normalized
            draftColor   = SimulatorColorCodec.color(fromHex: normalized) ?? .accentColor

        }

    }

}

private struct SimulatorColorPickerView: View {

    let key: String
    let title: String
    let hexValue: String
    let actionID: String
    let onAction: (String, [String: String]) -> Void

    @StateObject private var controller: SimulatorColorPickerController

    init(
        key: String,
        title: String,
        hexValue: String,
        actionID: String,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        self.key         = key
        self.title       = title
        self.hexValue    = hexValue
        self.actionID    = actionID
        self.onAction    = onAction
        self._controller = StateObject(
            wrappedValue: SimulatorColorPickerController(
                key: key,
                actionID: actionID,
                hexValue: hexValue,
                onAction: onAction
            )
        )

    }

    var body: some View {

        let activeController = controller
        ColorPicker(
            title,
            selection: Binding(
                get: { activeController.draftColor },
                set: { next in activeController.selectColor(next, onAction: onAction) }
            ),
            supportsOpacity: activeController.supportsOpacity
        )
        .font(.caption)
        .onChange(of: key) { _, _ in sync() }
        .onChange(of: actionID) { _, _ in sync() }
        .onChange(of: hexValue) { _, _ in sync() }
        .onDisappear { activeController.handleDisappear() }

    }

    private func sync() {

        controller.syncExternal(
            key: key,
            actionID: actionID,
            hexValue: hexValue,
            onAction: onAction
        )

    }

}

// MARK: - Private Interactive Leaf Views

private final class SimulatorStateBox<Value>: ObservableObject {

    @Published var value: Value

    init(_ initialValue: Value) {

        self.value = initialValue

    }

}

// MARK: - Simulator Motion Policy, Animated Container & Hover Overlay

/// Resolves one discrete update without changing the identity of stateful descendants.
struct SimulatorMotionPolicy: Equatable, Sendable {

    enum Curve: Sendable { case none, smooth, crossfade, slide }
    enum ContentBehavior: Sendable { case identity, numericText, opacity }
    enum StructuralTransition: Sendable { case identity, opacity, slideAndOpacity }

    let hint: MacHooTransitionHint
    let curve: Curve
    let contentBehavior: ContentBehavior
    let duration: Double

    var allowsDirectionalTravel: Bool { curve == .slide }

    var structuralTransition: StructuralTransition {

        switch curve {

        case .none:               .identity
        case .slide:              .slideAndOpacity
        case .smooth, .crossfade: .opacity

        }

    }

    static func isReducedMotion(osReduceMotion: Bool, environment: HostEnvironmentInfo) -> Bool {

        osReduceMotion || environment.prefersReducedMotion

    }

    static func resolve(hint: MacHooTransitionHint, reducedMotion: Bool) -> Self {

        // Explicitly disabled motion stays disabled even when the user's preference changes.
        if reducedMotion && hint != .none {

            return Self(hint: hint, curve: .crossfade, contentBehavior: .opacity, duration: 0.14)

        }
        switch hint {

        case .none:        return Self(hint: hint, curve: .none, contentBehavior: .identity, duration: 0)
        case .smooth:      return Self(hint: hint, curve: .smooth, contentBehavior: .identity, duration: 0.24)
        case .crossfade:   return Self(hint: hint, curve: .crossfade, contentBehavior: .opacity, duration: 0.18)
        case .numericText: return Self(hint: hint, curve: .smooth, contentBehavior: .numericText, duration: 0.22)
        case .cardSlide:   return Self(hint: hint, curve: .slide, contentBehavior: .opacity, duration: 0.26)

        }

    }

    /// SwiftUI animation for a single change, or `nil` for an immediate update.
    @MainActor
    var animation: Animation? {

        switch curve {
        case .none:      nil
        case .smooth:    .smooth(duration: duration)
        case .crossfade: .easeInOut(duration: duration)
        case .slide:     .smooth(duration: duration)
        }

    }

    /// Standard SwiftUI `ContentTransition` corresponding to `contentBehavior`.
    @MainActor
    var contentTransition: ContentTransition {

        switch contentBehavior {
        case .identity:    .identity
        case .numericText: .numericText()
        case .opacity:     .opacity
        }

    }

    /// Transition applied to the dark scrim layer inside `.hoverOverlay`.
    @MainActor
    var scrimTransition: AnyTransition {

        curve == .none ? .identity : .opacity

    }

    /// Transition applied to the revealed overlay content inside `.hoverOverlay`.
    @MainActor
    var overlayAnyTransition: AnyTransition {

        switch structuralTransition {
        case .identity:        .identity
        case .opacity:         .opacity
        case .slideAndOpacity: .move(edge: .bottom).combined(with: .opacity)
        }

    }

    /// Transition applied to structural replacements (`.binding(.when)` and `.keyed` ID swaps).
    @MainActor
    var branchTransition: AnyTransition {

        switch structuralTransition {
        case .identity: .identity
        case .opacity:  .opacity
        case .slideAndOpacity:
            .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        }

    }

}

/// Publishes only actual hover changes. Repeated exits during teardown are no-ops.
@MainActor
final class SimulatorHoverController: ObservableObject {

    @Published private(set) var isHovered = false

    func setHovered(_ next: Bool) {

        guard isHovered != next else { return }
        isHovered = next

    }

    func reset() {

        setHovered(false)

    }

}

/// Non-generic container applying `.animated(hint:child:)` in place without altering child identity
/// or introducing recursive generic view nesting.
private struct SimulatorAnimatedView: View {

    @Environment(\.accessibilityReduceMotion) private var osReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    let hint: MacHooTransitionHint
    let child: MacHooViewNode
    let pluginID: String
    let bindings: SimulatorBindingStore?
    let onAction: (String, [String: String]) -> Void

    var body: some View {

        let reducedMotion = SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: osReduceMotion,
            environment: hostEnvironment
        )
        let policy = SimulatorMotionPolicy.resolve(hint: hint, reducedMotion: reducedMotion)

        // Single stable view path across all hints and Reduce Motion states so stateful descendants
        // (disclosures, sliders, color pickers, text inputs) never lose identity or state.
        SimulatorNodeBodyView(
            node: child,
            pluginID: pluginID,
            bindings: bindings,
            onAction: onAction
        )
        .environment(\.simulatorTransitionHint, hint)
        .contentTransition(policy.contentTransition)
        .animation(policy.animation, value: child)
        .transaction { transaction in
            if policy.curve == .none {

                transaction.animation          = nil
                transaction.disablesAnimations = true

            }
        }

    }

}

/// Non-generic hover overlay preview honoring `scrimOpacity`, `transition`, and Reduce Motion
/// while keeping `contentNode` layout bounds and stateful descendant identity invariant.
private struct SimulatorHoverOverlayView: View {

    @Environment(\.accessibilityReduceMotion) private var osReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    @Environment(\.simulatorHoverOverride) private var hoverOverride
    let scrimOpacity: Double
    let transition: MacHooTransitionHint
    let contentNode: MacHooViewNode
    let overlayNode: MacHooViewNode
    let pluginID: String
    let bindings: SimulatorBindingStore?
    let onAction: (String, [String: String]) -> Void
    @StateObject private var controller = SimulatorHoverController()

    var body: some View {

        let clampedScrim  = scrimOpacity.isFinite ? min(max(scrimOpacity, 0), 0.85) : 0
        let reducedMotion = SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: osReduceMotion,
            environment: hostEnvironment
        )
        let policy        = SimulatorMotionPolicy.resolve(hint: transition, reducedMotion: reducedMotion)
        let isPresented   = hoverOverride ?? controller.isHovered

        // Anchor the scrim and overlay via `.overlay` rather than a peer `Color.black` inside a
        // `ZStack`, so hovering never expands `contentNode`'s measured footprint or resets its state.
        SimulatorNodeBodyView(
            node: contentNode,
            pluginID: pluginID,
            bindings: bindings,
            onAction: onAction
        )
        .overlay {

            ZStack {

                if isPresented {

                    if clampedScrim > 0 {

                        Color.black.opacity(clampedScrim)
                            .allowsHitTesting(false)
                            .transition(policy.scrimTransition)

                    }
                    SimulatorNodeBodyView(
                        node: overlayNode,
                        pluginID: pluginID,
                        bindings: bindings,
                        onAction: onAction
                    )
                    .environment(\.simulatorTransitionHint, transition)
                    .transition(policy.overlayAnyTransition)

                }

            }
            .clipped()
            .animation(policy.animation, value: isPresented)
            .transaction { transaction in
                if policy.curve == .none {

                    transaction.animation          = nil
                    transaction.disablesAnimations = true

                }
            }

        }
        .onHover { hovering in
            controller.setHovered(hovering)
        }
        .onChange(of: pluginID) { _, _ in
            controller.reset()
        }
        .onDisappear {
            controller.reset()
        }

    }

}

private struct SimulatorSparklineView: View {

    let samples: [Double]
    let color: Color

    var body: some View {

        GeometryReader { geo in
            if samples.count >= 2 {
                let minV = samples.min() ?? 0
                let maxV = samples.max() ?? 1
                let span = max(1e-6, maxV - minV)
                Path { path in
                    for (idx, sample) in samples.enumerated() {
                        let x = geo.size.width * CGFloat(idx) / CGFloat(samples.count - 1)
                        let y = geo.size.height * (1 - CGFloat((sample - minV) / span))
                        if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }

    }

}

private struct SimulatorTextInputRow: View {

    let placeholder: String
    let isSecure: Bool
    let onSubmit: (String) -> Void
    @StateObject private var draftBox: SimulatorStateBox<String>

    init(placeholder: String, initialValue: String, isSecure: Bool, onSubmit: @escaping (String) -> Void) {

        self.placeholder = placeholder
        self.isSecure    = isSecure
        self.onSubmit    = onSubmit
        self._draftBox   = StateObject(wrappedValue: SimulatorStateBox(initialValue))

    }

    var body: some View {

        Group {
            if isSecure {
                SecureField(placeholder, text: $draftBox.value)
            } else {
                TextField(placeholder, text: $draftBox.value)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit { onSubmit(draftBox.value) }

    }

}

private struct SimulatorTextAreaRow: View {

    let placeholder: String
    let maxHeight: CGFloat
    let onSubmit: (String) -> Void
    @StateObject private var draftBox: SimulatorStateBox<String>

    init(placeholder: String, initialValue: String, maxHeight: CGFloat, onSubmit: @escaping (String) -> Void) {

        self.placeholder = placeholder
        self.maxHeight   = maxHeight
        self.onSubmit    = onSubmit
        self._draftBox   = StateObject(wrappedValue: SimulatorStateBox(initialValue))

    }

    var body: some View {

        VStack(alignment: .trailing, spacing: 4) {
            TextEditor(text: $draftBox.value)
                .font(.caption)
                .frame(minHeight: 44, maxHeight: maxHeight)
            Button("Submit") { onSubmit(draftBox.value) }
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }

    }

}

private extension EnvironmentValues {

    @Entry var simulatorPresentation: MacHooPresentation?
    @Entry var simulatorBindingTint: Color?

}

internal extension EnvironmentValues {

    @Entry var simulatorTransitionHint: MacHooTransitionHint?
    @Entry var simulatorHoverOverride: Bool?

}

// MARK: - Shared Token Helpers for Bound Leaves

private func simulatorFontWeight(_ weight: MacHooFontWeight) -> Font.Weight {

    switch weight {
    case .regular:  .regular
    case .medium:   .medium
    case .semibold: .semibold
    }

}

private func simulatorFont(style: MacHooFontStyle, weight: MacHooFontWeight) -> Font {

    let w = simulatorFontWeight(weight)
    switch style {
    case .title:           return .system(size: 18, weight: w)
    case .headline:        return .system(size: 14, weight: w)
    case .subheadline:     return .system(size: 12, weight: w)
    case .body:            return .system(size: 13, weight: w)
    case .caption:         return .system(size: 11, weight: w)
    case .monospaced:      return .system(size: 12, weight: w, design: .monospaced)
    case .monospacedDigit: return .system(size: 13, weight: w).monospacedDigit()
    }

}

private func simulatorColorFromHex(_ hex: String) -> Color? {

    let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    guard stripped.count == 6 || stripped.count == 8, let raw = UInt64(stripped, radix: 16) else {

        return nil

    }
    if stripped.count == 6 {

        return Color(
            red: Double((raw >> 16) & 0xFF) / 255.0,
            green: Double((raw >> 8) & 0xFF) / 255.0,
            blue: Double(raw & 0xFF) / 255.0
        )

    }
    return Color(
        red: Double((raw >> 24) & 0xFF) / 255.0,
        green: Double((raw >> 16) & 0xFF) / 255.0,
        blue: Double((raw >> 8) & 0xFF) / 255.0,
        opacity: Double(raw & 0xFF) / 255.0
    )

}

private func simulatorResolveColorToken(_ token: MacHooColorToken) -> Color {

    switch token {
    case .primary:           .primary
    case .secondary:         .secondary
    case .tertiary:          Color.primary.opacity(0.45)
    case .accent:            .accentColor
    case .positive:          .green
    case .warning:           .orange
    case .destructive:       .red
    case .info:              .blue
    case .custom(let hex):   simulatorColorFromHex(hex) ?? .primary
    }

}

// MARK: - Bound Surface Authorization Gate & Dedicated Leaf Views

private struct SimulatorBoundUnavailableView: View {

    @Environment(\.macHooEnvironment) private var environment
    let reserves_camera: Bool
    let symbolName: String
    let title: String
    let subtitle: String

    var body: some View {

        if reserves_camera {

            // Replacing a denied camera row also removes its gap. Allow for previews with their own top inset.
            VStack(spacing: 0) {

                Spacer(minLength: 0)
                    .frame(maxHeight: environment.preview_cutout.minimumBelowCameraOffset)
                notice

            }

        } else {

            notice

        }

    }

    private var notice: some View {

        HStack(spacing: 8) {

            Image(systemName: symbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .symbolRenderingMode(.hierarchical)

            VStack(alignment: .leading, spacing: 2) {

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

            }

            Spacer(minLength: 0)

        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)

    }

}

private struct SimulatorBoundSurfaceGateView<Content: View>: View {

    let pluginID: String
    let reserves_camera: Bool
    let requirements: MacHooBindingRequirements
    let bindings: SimulatorBindingStore
    @ViewBuilder let content: () -> Content

    var body: some View {

        // Reads ONLY `auth.effectiveGrants` so live domain updates never re-evaluate this gate.
        switch bindings.authorization(for: requirements, pluginID: pluginID) {
        case .notBound, .authorized:
            content()

        case .missingGrants(_, let granted):
            SimulatorBoundUnavailableView(
                reserves_camera: reserves_camera,
                symbolName: "lock.shield",
                title: "Bound Surface Locked",
                subtitle: granted == nil
                    ? "No local permission provider is configured."
                    : "Effective permission grants are required."
            )

        case .invalidTree:
            SimulatorBoundUnavailableView(
                reserves_camera: reserves_camera,
                symbolName: "exclamationmark.triangle",
                title: "Bound Surface Invalid",
                subtitle: "Binding layout validation failed."
            )
        }

    }

}

private struct SimulatorBoundTextLeafView: View {

    @Environment(\.locale) private var locale
    @Environment(\.simulatorBindingTint) private var bindingTint
    @Environment(\.simulatorTransitionHint) private var transitionHint
    @Environment(\.accessibilityReduceMotion) private var osReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    let source: MacHooTextSource
    let style: MacHooFontStyle
    let weight: MacHooFontWeight
    let color: MacHooColorToken
    let lineLimit: Int
    let pluginID: String
    let bindings: SimulatorBindingStore

    private var usesMonospacedDigits: Bool {

        switch source {
        case .batteryPercentage, .temperatureCelsius, .temperatureFahrenheit, .cpuPercentage, .memoryPercentage:
            true
        case .musicTitle, .musicArtist, .musicAlbum, .activeAppName, .weatherLocation, .weatherCondition:
            false
        }

    }

    var body: some View {

        let value         = bindings.text(source, for: pluginID, locale: locale)
        let baseFont      = simulatorFont(style: style, weight: weight)
        let reducedMotion = SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: osReduceMotion,
            environment: hostEnvironment
        )
        let policy        = transitionHint.map {
            SimulatorMotionPolicy.resolve(hint: $0, reducedMotion: reducedMotion)
        }
        let useTabular    = usesMonospacedDigits || policy?.contentBehavior == .numericText
        Text(value ?? "—")
            .font(useTabular ? baseFont.monospacedDigit() : baseFont)
            .foregroundStyle(value == nil ? .secondary : (bindingTint ?? simulatorResolveColorToken(color)))
            .lineLimit(lineLimit)
            .contentTransition(policy?.contentTransition ?? .identity)
            .animation(policy?.animation, value: value)

    }

}

private struct SimulatorBoundImageLeafView: View {

    let source: MacHooImageSource
    let size: Double
    let cornerRadius: Double
    let pluginID: String
    let bindings: SimulatorBindingStore

    var body: some View {

        let dim    = CGFloat(size)
        let radius = CGFloat(cornerRadius)
        let shape  = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Group {
            switch source {
            case .musicArtwork:
                if let data = bindings.artworkData(for: pluginID),
                   let image = bindings.imageCache.artworkImage(from: data, pointSize: size)
                {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholderTile(symbolName: "music.note", shape: shape)
                }

            case .activeAppIcon:
                if let bundleID = bindings.activeAppBundleID(for: pluginID),
                   let image = bindings.imageCache.appIcon(forBundleID: bundleID, pointSize: size)
                {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    placeholderTile(symbolName: "macwindow", shape: shape)
                }
            }
        }
        .frame(width: dim, height: dim)
        .clipShape(shape)

    }

    private func placeholderTile(symbolName: String, shape: RoundedRectangle) -> some View {

        ZStack {
            shape.fill(Color.white.opacity(0.10))
            Image(systemName: symbolName)
                .font(.system(size: max(10, CGFloat(size) * 0.36), weight: .medium))
                .foregroundStyle(.secondary)
                .symbolRenderingMode(.hierarchical)
        }

    }

}

private struct SimulatorBoundSymbolLeafView: View {

    @Environment(\.accessibilityReduceMotion) private var osReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    @Environment(\.simulatorTransitionHint) private var transitionHint
    @Environment(\.simulatorBindingTint) private var bindingTint
    let source: MacHooSymbolSource
    let size: Double
    let color: MacHooColorToken
    let pluginID: String
    let bindings: SimulatorBindingStore

    var body: some View {

        let name          = bindings.symbolName(source, for: pluginID)
        let reducedMotion = SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: osReduceMotion,
            environment: hostEnvironment
        )
        let policy        = transitionHint.map {
            SimulatorMotionPolicy.resolve(hint: $0, reducedMotion: reducedMotion)
        }
        let symbolTransition: ContentTransition = {
            if let policy {

                if policy.curve == .none { return .identity }
                if reducedMotion || policy.hint == .crossfade { return policy.contentTransition }
                return .symbolEffect(.replace)

            }
            return reducedMotion ? .identity : .symbolEffect(.replace)
        }()
        let symbolAnimation: Animation? = {
            if let policy { return policy.animation }
            return reducedMotion ? nil : .default
        }()
        Image(systemName: name)
            .font(.system(size: CGFloat(size), weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(bindingTint ?? simulatorResolveColorToken(color))
            .contentTransition(symbolTransition)
            .animation(symbolAnimation, value: name)

    }

}

private struct SimulatorBoundProgressLeafView: View {

    @Environment(\.simulatorBindingTint) private var bindingTint
    @Environment(\.simulatorTransitionHint) private var transitionHint
    @Environment(\.accessibilityReduceMotion) private var osReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    let source: MacHooProgressSource
    let color: MacHooColorToken
    let pluginID: String
    let bindings: SimulatorBindingStore

    var body: some View {

        let tintColor     = bindingTint ?? simulatorResolveColorToken(color)
        let reducedMotion = SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: osReduceMotion,
            environment: hostEnvironment
        )
        let policy        = transitionHint.map {
            SimulatorMotionPolicy.resolve(hint: $0, reducedMotion: reducedMotion)
        }
        switch source {
        case .playback:
            let timeline = bindings.playbackTimeline(for: pluginID)
            if let timeline, timeline.shouldAdvanceLiveClock {

                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    let fraction = timeline.fraction(at: nil, now: context.date) ?? 0
                    ProgressView(value: fraction, total: 1.0)
                        .tint(tintColor)
                        .animation(policy?.animation, value: fraction)
                }

            } else {

                let fraction = timeline?.fraction(at: nil)
                ProgressView(value: fraction ?? 0, total: 1.0)
                    .tint(tintColor)
                    .opacity(fraction == nil ? 0.45 : 1.0)
                    .animation(policy?.animation, value: fraction)

            }

        case .battery, .cpu, .memory:
            let fraction = bindings.progress(source, for: pluginID)
            ProgressView(value: fraction ?? 0, total: 1.0)
                .tint(tintColor)
                .opacity(fraction == nil ? 0.45 : 1.0)
                .animation(policy?.animation, value: fraction)
        }

    }

}

private struct SimulatorBoundListLeafView: View {

    @Environment(\.locale) private var locale
    let source: MacHooListSource
    let limit: Int
    let pluginID: String
    let bindings: SimulatorBindingStore

    private var emptyLabel: String {

        switch source {
        case .queue:    "No upcoming tracks"
        case .devices:  "No connected devices"
        case .calendar: "No upcoming events"
        }

    }

    var body: some View {

        let rows = bindings.listRows(source, limit: limit, for: pluginID, locale: locale)
        VStack(alignment: .leading, spacing: 4) {

            if rows.isEmpty {

                Text(emptyLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)

            } else {

                ForEach(rows) { row in

                    HStack(spacing: 6) {

                        if let symbolName = row.symbolName {

                            Image(systemName: symbolName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .symbolRenderingMode(.hierarchical)
                                .frame(width: 14)

                        }

                        VStack(alignment: .leading, spacing: 1) {

                            Text(row.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let subtitle = row.subtitle, !subtitle.isEmpty {

                                Text(subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)

                            }

                        }

                        Spacer(minLength: 4)

                        if row.detail != nil || row.detailSymbolName != nil {

                            HStack(spacing: 3) {

                                if let detail = row.detail, !detail.isEmpty {

                                    Text(detail)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)

                                }
                                if let detailSymbol = row.detailSymbolName {

                                    Image(systemName: detailSymbol)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.green)
                                        .symbolRenderingMode(.hierarchical)

                                }

                            }

                        }

                    }

                }

            }

        }

    }

}

private struct SimulatorBoundActionLeafView: View {

    let command: MacHooNativeAction
    let title: String
    let pluginID: String
    let bindings: SimulatorBindingStore

    private var symbolName: String {

        switch command {
        case .playPause:     bindings.symbolName(.playPause, for: pluginID)
        case .nextTrack:     "forward.fill"
        case .previousTrack: "backward.fill"
        }

    }

    var body: some View {

        let canControl = bindings.canPerformNativeMediaControl(for: pluginID)
        Button {
            _ = bindings.performNativeAction(command, for: pluginID)
        } label: {
            Group {
                if #available(macOS 26, *) {
                    Label(title, systemImage: symbolName)
                } else {
                    // Earlier small bordered buttons compress the symbol into the caption.
                    HStack(spacing: 6) {
                        Image(systemName: symbolName)
                        Text(title)
                    }
                }
            }
            .font(.caption.weight(.medium))
            .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!canControl)
        .accessibilityLabel(title)

    }

}

private struct SimulatorBoundToggleLeafView: View {

    @Environment(\.simulatorBindingTint) private var bindingTint
    let control: MacHooNativeToggle
    let title: String
    let pluginID: String
    let bindings: SimulatorBindingStore

    var body: some View {

        let canControl = bindings.canPerformNativeMediaControl(for: pluginID)
        let isOn       = bindings.toggleValue(control, for: pluginID)
        let toggle = Toggle(title, isOn: Binding(
            get: { isOn },
            set: { desired in
                _ = bindings.performNativeToggle(control, desiredValue: desired, for: pluginID)
            }
        ))
        .font(.caption)
        .disabled(!canControl)
        .accessibilityLabel(title)
        if #available(macOS 26, *) {
            toggle
        } else if let bindingTint {
            // Older AppKit checkboxes ignore per-control tint, including the binding's active state.
            toggle.toggleStyle(SimulatorTintedCheckbox(tint: bindingTint))
        } else {
            toggle
        }

    }

}

private struct SimulatorTintedCheckbox: ToggleStyle {

    let tint: Color

    func makeBody(configuration: Configuration) -> some View {

        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(configuration.isOn ? Color.white : tint, tint)
                    .font(.system(size: 16))
                    .accessibilityHidden(true)
                configuration.label
            }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
        }

    }

}

private struct SimulatorBoundWhenBranchView: View {

    @Environment(\.simulatorTransitionHint) private var transitionHint
    @Environment(\.accessibilityReduceMotion) private var osReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    let condition: MacHooCondition
    let content: MacHooViewNode?
    let alternate: MacHooViewNode?
    let pluginID: String
    let bindings: SimulatorBindingStore
    let onAction: (String, [String: String]) -> Void

    var body: some View {

        let holds         = bindings.evaluate(condition, for: pluginID)
        let reducedMotion = SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: osReduceMotion,
            environment: hostEnvironment
        )
        let policy        = transitionHint.map {
            SimulatorMotionPolicy.resolve(hint: $0, reducedMotion: reducedMotion)
        }
        let branchTransition = policy?.branchTransition ?? .identity

        Group {

            if holds {

                if let content {

                    SimulatorNodeBodyView(node: content, pluginID: pluginID, bindings: bindings, onAction: onAction)
                        .transition(branchTransition)

                }

            } else if let alternate {

                SimulatorNodeBodyView(node: alternate, pluginID: pluginID, bindings: bindings, onAction: onAction)
                    .transition(branchTransition)

            }

        }
        .animation(policy?.animation, value: holds)

    }

}

private struct SimulatorBoundEnabledModifierView: View {

    let condition: MacHooCondition
    let content: MacHooViewNode
    let pluginID: String
    let bindings: SimulatorBindingStore
    let onAction: (String, [String: String]) -> Void

    var body: some View {

        let holds = bindings.evaluate(condition, for: pluginID)
        SimulatorNodeBodyView(node: content, pluginID: pluginID, bindings: bindings, onAction: onAction)
            .disabled(!holds)

    }

}

private struct SimulatorBoundTintModifierView: View {

    @Environment(\.simulatorTransitionHint) private var transitionHint
    @Environment(\.accessibilityReduceMotion) private var osReduceMotion
    @Environment(\.macHooEnvironment) private var hostEnvironment
    let condition: MacHooCondition
    let active: MacHooColorToken
    let inactive: MacHooColorToken
    let content: MacHooViewNode
    let pluginID: String
    let bindings: SimulatorBindingStore
    let onAction: (String, [String: String]) -> Void

    var body: some View {

        let holds         = bindings.evaluate(condition, for: pluginID)
        let color         = simulatorResolveColorToken(holds ? active : inactive)
        let reducedMotion = SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: osReduceMotion,
            environment: hostEnvironment
        )
        let policy        = transitionHint.map {
            SimulatorMotionPolicy.resolve(hint: $0, reducedMotion: reducedMotion)
        }
        // Ternary tint keeps child view identity, focus, and scroll position stable across state flips.
        SimulatorNodeBodyView(node: content, pluginID: pluginID, bindings: bindings, onAction: onAction)
            .tint(color)
            .environment(\.simulatorBindingTint, color)
            .animation(policy?.animation, value: holds)

    }

}

private struct SimulatorPresentation: View {

    let style: MacHooPresentation
    let child: MacHooViewNode
    let detail: MacHooViewNode?
    let pluginID: String
    let bindings: SimulatorBindingStore?
    let onAction: (String, [String: String]) -> Void
    @State private var showing = false

    var body: some View {

        let content = SimulatorNodeBodyView(node: child, pluginID: pluginID, bindings: bindings, onAction: onAction)
            .environment(\.simulatorPresentation, style)
            .frame(
                maxWidth: style.fillWidth == true ? .infinity : nil,
                maxHeight: style.fillHeight == true ? .infinity : nil
            )
            .background {

                if let raw = style.backdropData, let bytes = Data(base64Encoded: raw), let image = NSImage(data: bytes) {

                    Image(nsImage: image).resizable().scaledToFill().blur(radius: 20).clipped()

                }
                if style.liquidGlass == true {

                    RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial)

                }

            }

        Group {

            if let detail {

                Button { showing.toggle() } label: { content }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showing) {

                        VStack {

                            SimulatorNodeBodyView(node: detail, pluginID: pluginID, bindings: bindings, onAction: onAction)
                            if style.dialog == .alert {

                                Button("OK") { showing = false }.keyboardShortcut(.defaultAction)

                            }

                        }
                        .padding()

                    }

            } else {

                content

            }

        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12).onEnded { drag in

                let delta = drag.translation
                guard abs(delta.width) >= 36, abs(delta.width) > abs(delta.height) * 1.5 else { return }
                if let id = delta.width < 0 ? style.swipeLeftActionID : style.swipeRightActionID {

                    onAction(id, [:])

                }

            },
            including: style.swipeLeftActionID != nil || style.swipeRightActionID != nil ? .all : .subviews
        )

    }

}
