import AppKit
import SwiftUI
import MacHooSDK

// MARK: - Native MacHooUI AST Renderer for Simulator

/// Renders any declarative `MacHooViewNode` tree natively in SwiftUI inside `MacHooSimulator`,
/// forwarding interactive control callbacks back to the owning plugin over `MacHooIPCServer`.
public struct MacHooNodeRendererView: View {

    // MARK: - Properties

    @Environment(\.simulatorPresentation) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let node: MacHooViewNode
    private let pluginID: String
    private let onAction: (String, [String: String]) -> Void

    // MARK: - Lifecycle

    /// Creates a native SwiftUI renderer for a declarative `MacHooViewNode`.
    ///
    /// - Parameters:
    ///   - node: Declarative AST subtree to render.
    ///   - pluginID: Owning plugin reverse-DNS identifier for action callbacks.
    ///   - onAction: Callback receiving `(actionID, parameters)` when the user interacts with a control.
    public init(
        node: MacHooViewNode,
        pluginID: String,
        onAction: @escaping (String, [String: String]) -> Void
    ) {

        self.node     = node
        self.pluginID = pluginID
        self.onAction = onAction

    }

    private static func clockLabel(_ position: Double) -> String {

        let seconds = position.isFinite ? Int(min(max(0, position), 86_400)) : 0
        return String(format: "%d:%02d", seconds / 60, seconds % 60)

    }

    // MARK: - View Body

    /// Renders `node` recursively using native macOS SwiftUI views.
    public var body: some View {

        render(node)

    }

    // MARK: - Recursive Dispatch

    @ViewBuilder
    private func render(_ current: MacHooViewNode) -> some View {

        switch current {

        case .vstack(let spacing, let alignment, let children):
            VStack(alignment: horizontalAlignment(alignment), spacing: CGFloat(spacing)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
                }
            }

        case .hstack(let spacing, let alignment, let children):
            HStack(alignment: verticalAlignment(alignment), spacing: CGFloat(spacing)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
                }
            }

        case .zstack(let alignment, let children):
            ZStack(alignment: zAlignment(alignment)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
                }
            }

        case .glassCard(let cornerRadius, let padding, let accentHex, let child):
            MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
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
                HStack(alignment: .center, spacing: 8) {
                    if let leading {
                        MacHooNodeRendererView(node: leading, pluginID: pluginID, onAction: onAction)
                    }
                    Spacer(minLength: CGFloat(CameraCutoutMetrics.standardPill.keepoutWidth))
                    if let trailing {
                        MacHooNodeRendererView(node: trailing, pluginID: pluginID, onAction: onAction)
                    }
                }
                if let centerBelowCamera {
                    MacHooNodeRendererView(node: centerBelowCamera, pluginID: pluginID, onAction: onAction)
                }
            }

        case .scroll(let axis, let maxHeight, let child):
            ScrollView(axis == .horizontal ? .horizontal : .vertical) {
                MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
            }
            .frame(maxHeight: maxHeight.map { CGFloat($0) })

        case .text(let value, let style, let weight, let colorHex, let lineLimit):
            Text(value)
                .font(fontFor(style: style, weight: weight))
                .foregroundStyle(colorHex.flatMap(colorFromHex) ?? .primary)
                .lineLimit(lineLimit)

        case .symbol(let name, let size, let weight, let colorHex):
            Image(systemName: name)
                .contentTransition(presentation?.replaceSymbols == true && !reduceMotion ? .symbolEffect(.replace) : .identity)
                .animation(presentation?.replaceSymbols == true && !reduceMotion ? .default : nil, value: name)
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

        case .slider(let key, let title, let value, let minVal, let maxVal, _, let actionID):
            VStack(alignment: .leading, spacing: 2) {
                if let title { Text(title).font(.caption) }
                Slider(
                    value: Binding(
                        get: { min(max(value, minVal), maxVal) },
                        set: { next in onAction(actionID, ["key": key, "value": String(next)]) }
                    ),
                    in: minVal...maxVal
                )
            }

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
            MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
                .padding(
                    EdgeInsets(
                        top: CGFloat(top),
                        leading: CGFloat(leading),
                        bottom: CGFloat(bottom),
                        trailing: CGFloat(trailing)
                    )
                )

        case .keyed(let id, let child):
            MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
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
                    MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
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

        case .disclosure(_, let title, let symbolName, let isExpanded, let actionID, let child):
            DisclosureGroup(
                isExpanded: Binding(
                    get: { isExpanded },
                    set: { next in
                        if let actionID { onAction(actionID, ["expanded": next ? "true" : "false"]) }
                    }
                )
            ) {
                MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
            } label: {
                HStack(spacing: 5) {
                    if let symbolName { Image(systemName: symbolName) }
                    Text(title).font(.caption.weight(.medium))
                }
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

        case .animated(_, let child):
            MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)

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
            MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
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
            SimulatorPresentation(style: style, child: child, detail: detail, pluginID: pluginID, onAction: onAction)

        case .hoverOverlay(let scrimOpacity, _, let content, let overlay):
            SimulatorHoverOverlayView(
                scrimOpacity: scrimOpacity,
                content: MacHooNodeRendererView(node: content, pluginID: pluginID, onAction: onAction),
                overlay: MacHooNodeRendererView(node: overlay, pluginID: pluginID, onAction: onAction)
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
            MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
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
            ColorPicker(title, selection: Binding(
                get: { colorFromHex(hexValue) ?? .accentColor },
                set: { next in
                    let ns = NSColor(next).usingColorSpace(.sRGB)
                    let hex = ns.map {
                        String(
                            format: "#%02X%02X%02X",
                            Int(($0.redComponent * 255).rounded()),
                            Int(($0.greenComponent * 255).rounded()),
                            Int(($0.blueComponent * 255).rounded())
                        )
                    } ?? hexValue
                    onAction(actionID, ["key": key, "value": hex])
                }
            ))
            .font(.caption)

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

}

// MARK: - Private Interactive Leaf Views

private final class SimulatorStateBox<Value>: ObservableObject {

    @Published var value: Value

    init(_ initialValue: Value) {

        self.value = initialValue

    }

}

private struct SimulatorHoverOverlayView<Content: View, Overlay: View>: View {

    let scrimOpacity: Double
    let content: Content
    let overlay: Overlay
    @StateObject private var hoverState = SimulatorStateBox(false)

    var body: some View {

        ZStack {
            content
            if hoverState.value {
                Color.black.opacity(scrimOpacity)
                overlay
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: hoverState.value)
        .onHover { hovering in
            hoverState.value = hovering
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

}

private struct SimulatorPresentation: View {

    let style: MacHooPresentation
    let child: MacHooViewNode
    let detail: MacHooViewNode?
    let pluginID: String
    let onAction: (String, [String: String]) -> Void
    @State private var showing = false

    var body: some View {

        let content = MacHooNodeRendererView(node: child, pluginID: pluginID, onAction: onAction)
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

                            MacHooNodeRendererView(node: detail, pluginID: pluginID, onAction: onAction)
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
