import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Visual tokens mirroring MacNook's iPadOS 26/27 Settings system (`__IPadTheme` & `__SettingsLayout`)
/// so every `MacHoo-Features` Settings surface blends seamlessly with MacNook's native Preferences window.
public enum MacHooSettingsTheme {

    private static func rgb(_ hex: Int) -> NSColor {

        NSColor(
            srgbRed: CGFloat(hex >> 16) / 255.0,
            green: CGFloat((hex >> 8) & 255) / 255.0,
            blue: CGFloat(hex & 255) / 255.0,
            alpha: 1.0
        )

    }

    private static func pair(
        _ light: Int,
        _ dark: Int,
        lightAlpha: CGFloat = 1.0,
        darkAlpha: CGFloat = 1.0
    ) -> Color {

        let day   = rgb(light).withAlphaComponent(lightAlpha)
        let night = rgb(dark).withAlphaComponent(darkAlpha)
        return Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            }
        )

    }

    public static let canvasNSColor: NSColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(0x1C1C1E) : rgb(0xF2F2F7)
    }

    public static let canvas      = pair(0xF2F2F7, 0x1C1C1E)
    public static let card        = pair(0xFFFFFF, 0x2C2C2E)
    public static let tertiary    = pair(0xE5E5EA, 0x3A3A3C)
    public static let separator   = pair(0x3C3C43, 0xFFFFFF, lightAlpha: 0.18, darkAlpha: 0.12)
    public static let selection   = pair(0x000000, 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.14)
    public static let hover       = pair(0x000000, 0xFFFFFF, lightAlpha: 0.04, darkAlpha: 0.06)
    public static let fieldFill   = pair(0x000000, 0xFFFFFF, lightAlpha: 0.055, darkAlpha: 0.09)
    public static let pillFill    = pair(0x000000, 0xFFFFFF, lightAlpha: 0.065, darkAlpha: 0.11)
    public static let rim         = pair(0x000000, 0xFFFFFF).opacity(0.10)
    public static let glass       = pair(0xFFFFFF, 0x2C2C30, lightAlpha: 0.85, darkAlpha: 0.85)
    public static let sliderTrack = pair(0xE5E5EA, 0x444446)
    public static let label       = pair(0x000000, 0xFFFFFF)
    public static let secondary   = pair(0x3C3C43, 0xEBEBF5).opacity(0.60)
    public static let chevron     = pair(0x3C3C43, 0xEBEBF5).opacity(0.30)
    public static let blue        = pair(0x0088FF, 0x0091FF)
    public static let actionLabel = pair(0x0064CC, 0x6BB5FF)
    public static let actionFill  = Color(nsColor: rgb(0x006BD6))
    public static let removeLabel = pair(0xBC1C22, 0xFFACAE)
    public static let green       = pair(0x34C759, 0x30D158)
    public static let red         = pair(0xFF383C, 0xFF4245)
    public static let orange      = pair(0xFF8D28, 0xFF9230)

    public static let cardRadius: CGFloat        = 14
    public static let cardMargin: CGFloat        = 16
    public static let rowMinHeight: CGFloat      = 38
    public static let iconSize: CGFloat          = 22
    public static let toolbarHeight: CGFloat     = 48
    public static let toolbarButtonSize: CGFloat = 32
    public static let cardShape                  = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)

    public static let titleFont    = Font.system(size: 15, weight: .semibold)
    public static let rowFont      = Font.system(size: 13)
    public static let headerFont   = Font.system(size: 13, weight: .semibold)
    public static let subtitleFont = Font.system(size: 11.5)
    public static let footerFont   = Font.system(size: 11)

}

// MARK: - Native Liquid Glass Surface Modifier (macOS 26+ with Reduce Transparency & macOS 14-15 Fallbacks)

private struct MacHooLiquidGlassSurface<GlassShape: InsettableShape>: ViewModifier {

    let shape: GlassShape
    var tint: Color?
    var fallbackFill: Color?
    var interactive = true

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {

        if reduceTransparency {

            content
                .background(fallbackFill ?? MacHooSettingsTheme.tertiary, in: shape)
                .overlay {
                    if fallbackFill == nil {

                        shape.strokeBorder(MacHooSettingsTheme.separator, lineWidth: 0.75)

                    }
                }

        } else if #available(macOS 26.0, *) {

            // Always keep .glassEffect untinted and paint any active fill inside via .background:
            // macOS 27.x tinted glassEffect wipes enclosing CGDrawingView layers to transparent in cacheDisplay.
            content.glassEffect(.regular.interactive(interactive), in: shape)

        } else {

            content
                .background(fallbackFill ?? MacHooSettingsTheme.glass, in: shape)
                .overlay {
                    if fallbackFill == nil {

                        shape.strokeBorder(MacHooSettingsTheme.rim, lineWidth: 0.5)

                    }
                }
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)

        }

    }

}

private extension View {

    func macHooLiquidGlass<GlassShape: InsettableShape>(
        in shape: GlassShape,
        tint: Color? = nil,
        fallbackFill: Color? = nil,
        interactive: Bool = true
    ) -> some View {

        modifier(
            MacHooLiquidGlassSurface(
                shape: shape,
                tint: tint,
                fallbackFill: fallbackFill,
                interactive: interactive
            )
        )

    }

}

// MARK: - Container Value for Icon-Aligned Hairline Separators (Matches MacNook `__IPadSettingsFormStyle`)

@available(macOS 15.0, *)
private struct MacHooSettingsIconContainerKey: ContainerValueKey {

    static let defaultValue = false

}

@available(macOS 15.0, *)
private extension ContainerValues {

    var macHooSettingsIcon: Bool {
        get { self[MacHooSettingsIconContainerKey.self] }
        set { self[MacHooSettingsIconContainerKey.self] = newValue }
    }

}

public extension View {

    /// Marks a row as having a `22×22 pt` leading icon so adjacent icon rows indent their hairline divider to `48 pt`.
    @ViewBuilder
    func macHooSettingsIcon(_ visible: Bool = true) -> some View {

        if #available(macOS 15.0, *) {

            containerValue(\.macHooSettingsIcon, visible)

        } else {

            self

        }

    }

}

// MARK: - Bounded Real App Icon Cache (`NSWorkspace`, Pre-Rendered at `32×32 @2x`)

@MainActor
public enum MacHooAppIconCache {

    private static var cache: [String: NSImage] = [:]

    /// Returns the real macOS app icon for `bundleIdentifier` pre-rendered at `side × side` points (`2×` backing),
    /// falling back to the genuine macOS system application bundle icon when the app is not installed on this disk.
    public static func icon(forBundleIdentifier bundleIdentifier: String, side: CGFloat = 32) -> NSImage {

        let key = "\(bundleIdentifier)@\(Int(side))"
        if let hit = cache[key] { return hit }

        let source: NSImage
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {

            source = NSWorkspace.shared.icon(forFile: appURL.path)

        } else {

            source = NSWorkspace.shared.icon(for: .applicationBundle)

        }

        let rendered = renderIcon(source, side: side)
        if cache.count >= 24 { cache.removeAll(keepingCapacity: true) }
        cache[key] = rendered
        return rendered

    }

    public static func purge() {

        cache.removeAll(keepingCapacity: false)

    }

    private static func renderIcon(_ source: NSImage, side: CGFloat) -> NSImage {

        let pixels = max(Int((side * 2).rounded()), 16)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {

            return source

        }

        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {

            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            source.draw(
                in: NSRect(x: 0, y: 0, width: side, height: side),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )

        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: side, height: side))
        image.addRepresentation(rep)
        return image

    }

}

// MARK: - Scroll-Position-Aware Transparent Edge Fade (Matches MacNook `__ScrollEdgeFade`)

public struct MacHooScrollEdges: Equatable, Sendable {

    public var top: CGFloat    = 0
    public var bottom: CGFloat = 0

    public init(top: CGFloat = 0, bottom: CGFloat = 0) {

        self.top    = top
        self.bottom = bottom

    }

    public static func compute(
        containerHeight: CGFloat,
        contentHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat,
        offsetY: CGFloat,
        fadeHeight: CGFloat = 14
    ) -> MacHooScrollEdges {

        let overflow = max(contentHeight + topInset + bottomInset - containerHeight, 0)
        let offset   = min(max(offsetY + topInset, 0), overflow)
        let fade     = min(max(fadeHeight, 0), max(containerHeight / 4, 0))
        // Quantize to 0.5 pt (1 px on 2× Retina) to avoid subpixel scroll churn.
        let top    = (min(offset, fade) * 2).rounded() / 2
        let bottom = (min(overflow - offset, fade) * 2).rounded() / 2
        return MacHooScrollEdges(top: top, bottom: bottom)

    }

}

@MainActor
private final class MacHooScrollEdgeModel: ObservableObject {

    @Published var edges = MacHooScrollEdges()

}

private struct MacHooScrollEdgeFadeModifier: ViewModifier {

    let fadeHeight: CGFloat
    let overlayColor: Color
    @StateObject private var model = MacHooScrollEdgeModel()

    @ViewBuilder
    func body(content: Content) -> some View {

        if #available(macOS 15.0, *) {

            content
                .onScrollGeometryChange(for: MacHooScrollEdges.self) { geometry in
                    MacHooScrollEdges.compute(
                        containerHeight: geometry.containerSize.height,
                        contentHeight: geometry.contentSize.height,
                        topInset: geometry.contentInsets.top,
                        bottomInset: geometry.contentInsets.bottom,
                        offsetY: geometry.contentOffset.y,
                        fadeHeight: fadeHeight
                    )
                } action: { _, next in
                    if model.edges != next {

                        model.edges = next

                    }
                }
                .overlay(alignment: .top) {
                    if model.edges.top > 0 {

                        LinearGradient(
                            colors: [overlayColor, overlayColor.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: model.edges.top)
                        .allowsHitTesting(false)

                    }
                }
                .overlay(alignment: .bottom) {
                    if model.edges.bottom > 0 {

                        LinearGradient(
                            colors: [overlayColor.opacity(0), overlayColor],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: model.edges.bottom)
                        .allowsHitTesting(false)

                    }
                }

        } else {

            content

        }

    }

}

// MARK: - Inline Info Popover (`MacHooInfoTip`, Matches MacNook `__InfoTip`)

@MainActor
private final class MacHooInfoTipModel: ObservableObject {

    @Published var shown   = false
    @Published var hovered = false
    var pinned = false
    var dwellTask: Task<Void, Never>?

    func cancel() {

        dwellTask?.cancel()
        dwellTask = nil
        shown     = false
        pinned    = false
        hovered   = false

    }

}

/// Subtle `12 pt` `info.circle` tooltip beside a row or section header (click or 450 ms hover dwell),
/// keeping Settings rows clean and single-line like MacNook's `__InfoTip`.
public struct MacHooInfoTip: View {

    private let text: String
    @StateObject private var model = MacHooInfoTipModel()

    public init(_ text: String) {

        self.text = text

    }

    public var body: some View {

        Image(systemName: model.shown ? "info.circle.fill" : "info.circle")
            .contentTransition(.opacity)
            .font(.system(size: 12))
            .foregroundStyle(model.hovered || model.shown ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.tertiary)
            .contentShape(Rectangle())
            .onTapGesture {
                model.dwellTask?.cancel()
                model.pinned.toggle()
                model.shown = model.pinned
            }
            .onHover { inside in
                model.hovered = inside
                model.dwellTask?.cancel()
                guard inside else {

                    if !model.pinned { model.shown = false }
                    return

                }
                model.dwellTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    if !Task.isCancelled, model.hovered {

                        model.shown = true

                    }
                }
            }
            .onDisappear { model.cancel() }
            .popover(isPresented: $model.shown, arrowEdge: .bottom) {
                Text(text)
                    .font(.callout)
                    .frame(width: 260, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
            }
            .onChange(of: model.shown) { _, isShown in
                if !isShown { model.pinned = false }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("More Info")
            .accessibilityHint(text)
            .accessibilityAction {
                model.dwellTask?.cancel()
                model.pinned.toggle()
                model.shown = model.pinned
            }

    }

}

// MARK: - Page Container, Grouped Cards & Liquid Tab Bar

/// Root container matching MacNook's `__IPadSettingsFormStyle`: `#1C1C1E` / `#F2F2F7` canvas,
/// `680 pt` max column, `16 pt` section rhythm, and mandatory scroll-position-aware edge fades.
public struct MacHooSettingsPageContainer<Content: View>: View {

    private let topInset: CGFloat
    @ViewBuilder private var content: Content

    public init(topInset: CGFloat = 0, @ViewBuilder content: () -> Content) {

        self.topInset = topInset
        self.content  = content()

    }

    public var body: some View {

        ScrollView {

            VStack(alignment: .leading, spacing: 16) {

                content

            }
            .font(MacHooSettingsTheme.rowFont)
            .foregroundStyle(MacHooSettingsTheme.label)
            .frame(minWidth: 0, maxWidth: 680, alignment: .leading)
            .padding(.horizontal, MacHooSettingsTheme.cardMargin)
            .padding(.top, 10)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)

        }
        .modifier(MacHooScrollEdgeFadeModifier(fadeHeight: 14, overlayColor: MacHooSettingsTheme.canvas))
        .padding(.top, topInset)
        .background(MacHooSettingsTheme.canvas)

    }

}

/// Inset-grouped iPadOS Settings card matching `__IPadSettingsFormStyle.section_card` & `__SettingHeader`.
public struct MacHooSettingsCard<Content: View>: View {

    private let title: String?
    private let info: String?
    private let footer: String?
    private let fullWidth: Bool
    @ViewBuilder private var content: Content

    public init(
        _ title: String? = nil,
        info: String? = nil,
        footer: String? = nil,
        fullWidth: Bool = false,
        @ViewBuilder content: () -> Content
    ) {

        self.title     = title
        self.info      = info
        self.footer    = footer
        self.fullWidth = fullWidth
        self.content   = content()

    }

    public var body: some View {

        VStack(alignment: .leading, spacing: 0) {

            if let title {

                HStack(spacing: 6) {

                    Text(title)
                        .font(MacHooSettingsTheme.headerFont)
                        .foregroundStyle(MacHooSettingsTheme.secondary)
                    if let info {

                        MacHooInfoTip(info)

                    }

                }
                .padding(.bottom, 6)
                .padding(.horizontal, MacHooSettingsTheme.cardMargin)
                .accessibilityElement(children: .contain)

            }

            Group {

                if fullWidth {

                    content
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                } else {

                    MacHooSeparatedCardRows { content }

                }

            }
            .background(MacHooSettingsTheme.card, in: MacHooSettingsTheme.cardShape)
            .clipShape(MacHooSettingsTheme.cardShape)
            .overlay {
                MacHooSettingsTheme.cardShape
                    .strokeBorder(MacHooSettingsTheme.rim.opacity(0.6), lineWidth: 0.5)
            }

            if let footer {

                Text(footer)
                    .font(MacHooSettingsTheme.footerFont)
                    .foregroundStyle(MacHooSettingsTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.horizontal, MacHooSettingsTheme.cardMargin)

            }

        }

    }

}

private struct MacHooSeparatedCardRows<Content: View>: View {

    @ViewBuilder var content: Content

    var body: some View {

        if #available(macOS 15.0, *) {

            VStack(spacing: 0) {

                Group(subviews: content) { subviews in

                    let rows = Array(subviews)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in

                        let first     = index == 0
                        let bothIcons = !first
                            && rows[index - 1].containerValues.macHooSettingsIcon
                            && row.containerValues.macHooSettingsIcon

                        row
                            .padding(.horizontal, MacHooSettingsTheme.cardMargin)
                            .padding(.vertical, 8)
                            .frame(
                                minWidth: 0,
                                maxWidth: .infinity,
                                minHeight: MacHooSettingsTheme.rowMinHeight,
                                alignment: .leading
                            )
                            .overlay(alignment: .top) {
                                if !first {

                                    MacHooSettingsTheme.separator
                                        .frame(height: 0.5)
                                        .padding(.leading, bothIcons ? 48 : MacHooSettingsTheme.cardMargin)
                                        .padding(.trailing, MacHooSettingsTheme.cardMargin)
                                        .allowsHitTesting(false)

                                }
                            }

                    }

                }

            }

        } else {

            VStack(spacing: 0) {

                content
                    .padding(.horizontal, MacHooSettingsTheme.cardMargin)
                    .padding(.vertical, 8)

            }

        }

    }

}

/// Segmented capsule navigation bar matching MacNook's `__SettingsTabSection` / `__LiquidTabBar`.
/// Uses native macOS 26+ Liquid Glass when Reduce Transparency is off, with crisp solid fallback.
public struct MacHooSettingsTabBar<Tab: Hashable & CaseIterable & RawRepresentable>: View where Tab.RawValue == String {

    @Binding private var selection: Tab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(selection: Binding<Tab>) {

        self._selection = selection

    }

    public var body: some View {

        let capsule = Capsule(style: .continuous)

        HStack(spacing: 2) {

            ForEach(Array(Tab.allCases), id: \.self) { tab in

                let active = selection == tab
                Button {
                    if reduceMotion {

                        selection = tab

                    } else {

                        withAnimation(.snappy(duration: 0.22)) { selection = tab }

                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? MacHooSettingsTheme.label : MacHooSettingsTheme.secondary)
                        .padding(.horizontal, 16)
                        .frame(height: 28)
                        .background(
                            active ? MacHooSettingsTheme.tertiary : Color.clear,
                            in: capsule
                        )
                        .overlay {
                            if active {

                                capsule.strokeBorder(MacHooSettingsTheme.rim.opacity(0.8), lineWidth: 0.5)

                            }
                        }
                        .contentShape(capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])

            }

        }
        .padding(3)
        .background(MacHooSettingsTheme.pillFill, in: capsule)
        .overlay { capsule.strokeBorder(MacHooSettingsTheme.rim.opacity(0.6), lineWidth: 0.5) }
        .macHooLiquidGlass(in: capsule, fallbackFill: MacHooSettingsTheme.pillFill, interactive: true)
        .frame(maxWidth: .infinity)

    }

}

// MARK: - Rows, App Rows, Switches, Pickers, Actions & Pills

/// Settings row matching MacNook's `__SettingRow` (leading optional `22×22 pt` icon, optional `MacHooInfoTip`,
/// optional concise visible `detail`, and trailing control).
public struct MacHooSettingsRow<Accessory: View>: View {

    private let title: String
    private let info: String?
    private let detail: String?
    private let iconImage: NSImage?
    @ViewBuilder private var accessory: Accessory

    public init(
        _ title: String,
        info: String? = nil,
        note: String? = nil,
        iconImage: NSImage? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {

        self.title     = title
        self.info      = info
        self.detail    = note
        self.iconImage = iconImage
        self.accessory = accessory()

    }

    public var body: some View {

        HStack(alignment: .center, spacing: 12) {

            HStack(alignment: .center, spacing: 10) {

                if let iconImage {

                    Image(nsImage: iconImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: MacHooSettingsTheme.iconSize, height: MacHooSettingsTheme.iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                        .accessibilityHidden(true)

                }

                VStack(alignment: .leading, spacing: 2) {

                    HStack(spacing: 6) {

                        Text(title)
                            .font(MacHooSettingsTheme.rowFont)
                            .foregroundStyle(MacHooSettingsTheme.label)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        if let info {

                            MacHooInfoTip(info)

                        }

                    }

                    if let detail {

                        Text(detail)
                            .font(MacHooSettingsTheme.subtitleFont)
                            .foregroundStyle(MacHooSettingsTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                    }

                }

            }

            Spacer(minLength: 8)
            accessory

        }
        .macHooSettingsIcon(iconImage != nil)
        .accessibilityElement(children: .contain)

    }

}

/// App row matching MacNook's `__SettingsAppRow`: renders the real macOS app icon (`22×22 pt`, `5.5 pt` continuous clip,
/// pre-rendered at `32×32 @2x` from `NSWorkspace`) and clean human app name without raw bundle IDs.
public struct MacHooSettingsAppRow<Accessory: View>: View {

    private let bundleIdentifier: String
    private let name: String
    private let detail: String?
    @ViewBuilder private var accessory: Accessory

    public init(
        bundleIdentifier: String,
        name: String,
        detail: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {

        self.bundleIdentifier = bundleIdentifier
        self.name             = name
        self.detail           = detail
        self.accessory        = accessory()

    }

    public var body: some View {

        MacHooSettingsRow(
            name,
            note: detail,
            iconImage: MacHooAppIconCache.icon(forBundleIdentifier: bundleIdentifier, side: 32)
        ) {

            accessory

        }

    }

}

/// Switch row matching MacNook's `__SettingToggle` / `__IPadSettingsToggleStyle` (green `#30D158` / `#34C759` switch).
public struct MacHooSettingsToggleRow: View {

    private let title: String
    private let info: String?
    private let note: String?
    @Binding private var isOn: Bool

    public init(_ title: String, info: String? = nil, note: String? = nil, isOn: Binding<Bool>) {

        self.title = title
        self.info  = info
        self.note  = note
        self._isOn = isOn

    }

    public var body: some View {

        MacHooSettingsRow(title, info: info, note: note) {

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .tint(MacHooSettingsTheme.green)
                .accessibilityLabel(title)

        }

    }

}

/// Borderless menu picker matching MacNook's `__SettingPicker` / `__GlassPicker` trigger typography.
public struct MacHooSettingsPickerRow<Value: Hashable>: View {

    private let title: String
    private let info: String?
    private let note: String?
    @Binding private var selection: Value
    private let choices: [Value]
    private let label: (Value) -> String

    public init(
        _ title: String,
        info: String? = nil,
        note: String? = nil,
        selection: Binding<Value>,
        choices: [Value],
        label: @escaping (Value) -> String
    ) {

        self.title      = title
        self.info       = info
        self.note       = note
        self._selection = selection
        self.choices    = choices
        self.label      = label

    }

    public var body: some View {

        MacHooSettingsRow(title, info: info, note: note) {

            Menu {

                ForEach(choices, id: \.self) { choice in

                    Button {
                        selection = choice
                    } label: {
                        if choice == selection {

                            Label(label(choice), systemImage: "checkmark")

                        } else {

                            Text(label(choice))

                        }
                    }

                }

            } label: {

                // Concatenate into one attributed Text so macOS NSPopUpButton keeps the chevron trailing
                // instead of moving an HStack Image to the leading edge.
                (
                    Text(label(selection))
                        .font(MacHooSettingsTheme.rowFont)
                        .foregroundStyle(MacHooSettingsTheme.secondary)
                    + Text(" ")
                    + Text(Image(systemName: "chevron.up.chevron.down"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(MacHooSettingsTheme.chevron)
                )
                .lineLimit(1)
                .frame(minHeight: 26)
                .contentShape(Rectangle())

            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(title), \(label(selection))")

        }

    }

}

@MainActor
private final class MacHooHoverModel: ObservableObject {

    @Published var hovered = false

}

/// Full-width action row matching MacNook's `__SettingsActionRow` with full-bleed hover highlight,
/// readable `removeLabel` destructive color, and optional disclosure chevron.
public struct MacHooSettingsActionRow: View {

    private let title: String
    private let detail: String?
    private let role: ButtonRole?
    private let disclosure: Bool
    private let action: () -> Void

    @Environment(\.isEnabled) private var enabled
    @StateObject private var hoverModel = MacHooHoverModel()

    public init(
        _ title: String,
        detail: String? = nil,
        role: ButtonRole? = nil,
        disclosure: Bool = false,
        action: @escaping () -> Void
    ) {

        self.title      = title
        self.detail     = detail
        self.role       = role
        self.disclosure = disclosure
        self.action     = action

    }

    public var body: some View {

        let ink: Color =
            role == .destructive
            ? MacHooSettingsTheme.removeLabel
            : (disclosure ? MacHooSettingsTheme.label : MacHooSettingsTheme.actionLabel)

        Button(role: role, action: action) {

            HStack(spacing: 8) {

                Text(title)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(ink)
                Spacer(minLength: 8)
                if let detail {

                    Text(detail)
                        .font(MacHooSettingsTheme.subtitleFont)
                        .foregroundStyle(MacHooSettingsTheme.secondary)

                }
                if disclosure {

                    Image(systemName: "chevron.right")
                        .resizable()
                        .fontWeight(.semibold)
                        .frame(width: 6, height: 10)
                        .foregroundStyle(MacHooSettingsTheme.chevron)
                        .accessibilityHidden(true)

                }

            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                if hoverModel.hovered && enabled {

                    Rectangle()
                        .fill(MacHooSettingsTheme.hover)
                        .padding(.horizontal, -MacHooSettingsTheme.cardMargin)
                        .padding(.vertical, -11)
                        .allowsHitTesting(false)

                }
            }

        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hoverModel.hovered = $0 }

    }

}

/// Restrained `28×28 pt` destructive icon button matching MacNook's `__SettingsRemoveIconButton`.
public struct MacHooSettingsRemoveButton: View {

    private let label: String
    private let symbol: String
    private let action: () -> Void

    @StateObject private var hoverModel = MacHooHoverModel()

    public init(_ label: String, symbol: String = "minus.circle", action: @escaping () -> Void) {

        self.label  = label
        self.symbol = symbol
        self.action = action

    }

    public var body: some View {

        Button(role: .destructive, action: action) {

            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(hoverModel.hovered ? MacHooSettingsTheme.removeLabel : MacHooSettingsTheme.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())

        }
        .buttonStyle(.plain)
        .onHover { hoverModel.hovered = $0 }
        .accessibilityLabel(label)
        .help(label)

    }

}

/// Full-capsule Liquid Glass pill button matching MacNook's `__SettingsPillButton`.
public struct MacHooSettingsPillButton: View {

    private let title: String
    private let prominent: Bool
    private let role: ButtonRole?
    private let compact: Bool
    private let action: () -> Void

    @Environment(\.isEnabled) private var enabled

    public init(
        _ title: String,
        prominent: Bool = false,
        role: ButtonRole? = nil,
        compact: Bool = false,
        action: @escaping () -> Void
    ) {

        self.title     = title
        self.prominent = prominent
        self.role      = role
        self.compact   = compact
        self.action    = action

    }

    public var body: some View {

        let shape = Capsule(style: .continuous)
        let tint: Color? =
            enabled && prominent
            ? (role == .destructive ? MacHooSettingsTheme.red : MacHooSettingsTheme.actionFill)
            : nil
        let ink: Color =
            if !enabled {

                MacHooSettingsTheme.secondary

            } else if prominent {

                .white

            } else if role == .destructive {

                MacHooSettingsTheme.removeLabel

            } else {

                MacHooSettingsTheme.actionLabel

            }

        Button(role: role, action: action) {

            let baseFill: Color =
                if !enabled {

                    MacHooSettingsTheme.pillFill

                } else if let tint {

                    tint

                } else {

                    MacHooSettingsTheme.pillFill

                }

            Text(title)
                .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, compact ? 10 : 12)
                .frame(minHeight: compact ? 24 : 28)
                .background(baseFill, in: shape)
                .overlay {
                    if !prominent {

                        shape.strokeBorder(MacHooSettingsTheme.rim.opacity(0.6), lineWidth: 0.5)

                    }
                }
                .macHooLiquidGlass(
                    in: shape,
                    tint: tint,
                    fallbackFill: baseFill,
                    interactive: enabled
                )
                .contentShape(shape)

        }
        .buttonStyle(.plain)
        .fixedSize()

    }

}

// MARK: - Inline Keyboard Shortcut Recorder Row (Matches MacNook `__ShortcutRecorder`)

@MainActor
private final class MacHooShortcutRecorderModel: ObservableObject {

    @Published var recording = false
    private var monitor: Any?

    func start(onCapture: @escaping @MainActor (UInt16, KeyModifiers, String) -> Void, onCancel: @escaping @MainActor () -> Void) {

        stop()
        recording = true
        monitor   = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            let type  = event.type
            let code  = event.keyCode
            let flags = event.modifierFlags
            let chars = event.charactersIgnoringModifiers
            let consume = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.recording else { return false }
                if type != .keyDown {

                    self.stop()
                    onCancel()
                    return false

                }
                if code == 53 {

                    self.stop()
                    onCancel()
                    return true

                }
                var mods: KeyModifiers = []
                if flags.contains(.control) { mods.insert(.control) }
                if flags.contains(.option) { mods.insert(.option) }
                if flags.contains(.shift) { mods.insert(.shift) }
                if flags.contains(.command) { mods.insert(.command) }
                guard !mods.isEmpty else { return true }
                let key = (chars ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !key.isEmpty else { return true }
                self.stop()
                onCapture(code, mods, key)
                return true
            }
            return consume ? nil : event
        }

    }

    func stop() {

        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor   = nil
        recording = false

    }

}

/// Inline shortcut recorder row matching MacNook's `__ShortcutRecorder`: click to record directly in place,
/// Escape cancels, and `xmark.circle.fill` clears.
public struct MacHooSettingsShortcutRow: View {

    private let title: String
    private let info: String?
    private let displayValue: String?
    private let onRecord: @MainActor (UInt16, KeyModifiers, String) -> Void
    private let onClear: @MainActor () -> Void

    @StateObject private var model = MacHooShortcutRecorderModel()

    public init(
        _ title: String,
        info: String? = nil,
        displayValue: String?,
        onRecord: @escaping @MainActor (UInt16, KeyModifiers, String) -> Void,
        onClear: @escaping @MainActor () -> Void
    ) {

        self.title        = title
        self.info         = info
        self.displayValue = displayValue
        self.onRecord     = onRecord
        self.onClear      = onClear

    }

    public var body: some View {

        MacHooSettingsRow(title, info: info) {

            HStack(spacing: 6) {

                MacHooSettingsPillButton(
                    model.recording ? "Type a shortcut…" : (displayValue ?? "Record Shortcut"),
                    prominent: model.recording,
                    compact: true
                ) {
                    if model.recording {

                        model.stop()

                    } else {

                        model.start(onCapture: onRecord, onCancel: {})

                    }
                }
                .monospacedDigit()

                if displayValue != nil && !model.recording {

                    Button {
                        onClear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(MacHooSettingsTheme.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Shortcut")
                    .help("Clear Shortcut")

                }

            }

        }
        .onDisappear { model.stop() }

    }

}

// MARK: - Visual Option Picker & iPadOS Slider

/// Visual option picker grid matching MacNook's `__SettingsVisualPicker` & `__VisualOptionCard`.
public struct MacHooSettingsVisualPicker<Value: Hashable, Preview: View>: View {

    private let title: String
    private let footer: String?
    @Binding private var selection: Value
    private let choices: [Value]
    private let label: (Value) -> String
    private let canvas: CGSize
    @ViewBuilder private var preview: (Value, CGSize) -> Preview

    public init(
        _ title: String,
        footer: String? = nil,
        selection: Binding<Value>,
        choices: [Value],
        label: @escaping (Value) -> String,
        canvas: CGSize,
        @ViewBuilder preview: @escaping (Value, CGSize) -> Preview
    ) {

        self.title      = title
        self.footer     = footer
        self._selection = selection
        self.choices    = choices
        self.label      = label
        self.canvas     = canvas
        self.preview    = preview

    }

    public var body: some View {

        MacHooSettingsCard(title, footer: footer, fullWidth: true) {

            HStack(alignment: .top, spacing: 0) {

                ForEach(choices, id: \.self) { choice in

                    let selected = selection == choice
                    Button {
                        selection = choice
                    } label: {
                        VStack(spacing: 8) {

                            GeometryReader { proxy in

                                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                                preview(choice, canvas)
                                    .frame(width: canvas.width, height: canvas.height)
                                    .scaleEffect(proxy.size.width / canvas.width, anchor: .topLeading)
                                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                                    .clipShape(shape)
                                    .overlay {
                                        shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.75)
                                        shape.inset(by: -3)
                                            .strokeBorder(
                                                selected ? MacHooSettingsTheme.blue : .clear,
                                                lineWidth: 2.5
                                            )
                                    }

                            }
                            .aspectRatio(canvas, contentMode: .fit)
                            .padding(.horizontal, 10)

                            ZStack {

                                Text(label(choice))
                                    .font(MacHooSettingsTheme.footerFont)
                                    .foregroundStyle(MacHooSettingsTheme.label)
                                    .opacity(selected ? 0 : 1)
                                Text(label(choice))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 2.5)
                                    .background(MacHooSettingsTheme.blue, in: Capsule())
                                    .opacity(selected ? 1 : 0)

                            }
                            .frame(minHeight: 26)

                        }
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .padding(.top, 16)
                        .padding(.bottom, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                }

            }
            .padding(.horizontal, 6)

        }

    }

}

@MainActor
private final class MacHooSliderDragModel: ObservableObject {

    @Published var active = false

}

/// Slider row matching MacNook's `__SettingsSliderItem` & `__IPadSlider`
/// (`4 pt` capsule track, `#0091FF` fill, white `24 × 15 pt` capsule thumb, endpoint dots, keyboard & VoiceOver support).
public struct MacHooSettingsSliderRow: View {

    private let title: String
    private let info: String?
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let lowSymbol: String
    private let highSymbol: String
    private let resetValue: Double?
    private let format: (Double) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @StateObject private var dragModel = MacHooSliderDragModel()

    public init(
        _ title: String,
        info: String? = nil,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        lowSymbol: String = "minus",
        highSymbol: String = "plus",
        reset: Double? = nil,
        format: @escaping (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
    ) {

        self.title      = title
        self.info       = info
        self._value     = value
        self.range      = range
        self.lowSymbol  = lowSymbol
        self.highSymbol = highSymbol
        self.resetValue = reset
        self.format     = format

    }

    public var body: some View {

        let span     = max(range.upperBound - range.lowerBound, .ulpOfOne)
        let fraction = min(max((value - range.lowerBound) / span, 0.0), 1.0)
        let detail   = format(value)

        VStack(alignment: .leading, spacing: 4) {

            HStack(spacing: 6) {

                Text(title)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(MacHooSettingsTheme.label)
                if let info {

                    MacHooInfoTip(info)

                }
                Spacer(minLength: 0)
                Text(detail)
                    .font(MacHooSettingsTheme.subtitleFont.monospacedDigit())
                    .foregroundStyle(MacHooSettingsTheme.secondary)
                if let resetValue, abs(value - resetValue) >= span * 0.01 {

                    Button("Reset") {
                        value = resetValue
                    }
                    .buttonStyle(.plain)
                    .font(MacHooSettingsTheme.subtitleFont)
                    .foregroundStyle(MacHooSettingsTheme.actionLabel)

                }

            }

            HStack(spacing: 10) {

                Image(systemName: lowSymbol)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(MacHooSettingsTheme.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)

                GeometryReader { proxy in

                    let width  = proxy.size.width
                    let travel = max(width - 24, 0)
                    let x      = travel * fraction + 12

                    ZStack(alignment: .leading) {

                        Capsule()
                            .fill(MacHooSettingsTheme.sliderTrack)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(MacHooSettingsTheme.blue).frame(width: x)
                            }
                            .frame(height: 4)
                            .clipShape(Capsule())

                        ForEach([0.0, 1.0], id: \.self) { stop in

                            Circle()
                                .fill(MacHooSettingsTheme.secondary.opacity(0.32))
                                .frame(width: 2.5, height: 2.5)
                                .offset(x: 10.75 + travel * stop, y: 6.5)

                        }

                        Capsule()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                            .frame(width: 24, height: 15)
                            .scaleEffect(dragModel.active && !reduceMotion ? 1.12 : 1.0)
                            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: dragModel.active)
                            .offset(x: x - 12)

                    }
                    .frame(width: width, height: proxy.size.height, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                guard enabled, travel > 0 else { return }
                                if !dragModel.active { dragModel.active = true }
                                let nextFraction = min(max((drag.location.x - 12) / travel, 0.0), 1.0)
                                value = range.lowerBound + span * nextFraction
                            }
                            .onEnded { _ in
                                dragModel.active = false
                            }
                    )

                }
                .frame(height: 26)
                .accessibilityRepresentation {
                    Slider(value: $value, in: range) {
                        Text(title)
                    }
                    .accessibilityValue(Text(detail))
                }

                Image(systemName: highSymbol)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(MacHooSettingsTheme.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)

            }

        }
        .opacity(enabled ? 1 : 0.45)

    }

}

// MARK: - iPadOS 27.2 Modal Form Sheet & Borderless Sheet Text Field (Matches `__SettingsGlassSheet`)

/// Modal form sheet matching MacNook's `__SettingsGlassSheet` (circular glass Cancel top-left, centered `15 pt` title,
/// prominent Liquid Glass Save pill top-right, `#1C1C1E`/`#F2F2F7` canvas, inset grouped card content).
public struct MacHooSettingsGlassSheet<Content: View>: View {

    private let title: String
    private let confirmTitle: String
    private let confirmEnabled: Bool
    private let width: CGFloat
    private let onCancel: () -> Void
    private let onConfirm: () -> Void
    @ViewBuilder private var content: Content

    public init(
        _ title: String,
        confirmTitle: String = "Save",
        confirmEnabled: Bool = true,
        width: CGFloat = 420,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {

        self.title          = title
        self.confirmTitle   = confirmTitle
        self.confirmEnabled = confirmEnabled
        self.width          = width
        self.onCancel       = onCancel
        self.onConfirm      = onConfirm
        self.content        = content()

    }

    public var body: some View {

        let buttonSize = MacHooSettingsTheme.toolbarButtonSize

        VStack(spacing: 0) {

            ZStack {

                Text(title)
                    .font(MacHooSettingsTheme.titleFont)
                    .foregroundStyle(MacHooSettingsTheme.label)
                    .lineLimit(1)
                    .padding(.horizontal, 112)
                    .accessibilityAddTraits(.isHeader)

                HStack {

                    Button(action: onCancel) {

                        Image(systemName: "xmark")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(MacHooSettingsTheme.label)
                            .frame(width: buttonSize, height: buttonSize)
                            .background(MacHooSettingsTheme.pillFill, in: Circle())
                            .overlay { Circle().strokeBorder(MacHooSettingsTheme.rim.opacity(0.6), lineWidth: 0.5) }
                            .macHooLiquidGlass(
                                in: Circle(),
                                fallbackFill: MacHooSettingsTheme.pillFill,
                                interactive: true
                            )
                            .contentShape(Circle())

                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel")
                    .help("Cancel")

                    Spacer(minLength: 8)

                    MacHooSettingsPillButton(confirmTitle, prominent: true) {
                        if confirmEnabled { onConfirm() }
                    }
                    .disabled(!confirmEnabled)
                    .keyboardShortcut(.defaultAction)

                }

            }
            .padding(.horizontal, MacHooSettingsTheme.cardMargin)
            .padding(.vertical, 12)

            VStack(alignment: .leading, spacing: 14) {

                content

            }
            .font(MacHooSettingsTheme.rowFont)
            .foregroundStyle(MacHooSettingsTheme.label)
            .padding(.horizontal, MacHooSettingsTheme.cardMargin)
            .padding(.bottom, 18)

        }
        .frame(width: width)
        .background(MacHooSettingsTheme.canvas)

    }

}

/// Borderless iPadOS `PSEditableTableCell` row matching MacNook's `__SettingsTextField(style: .row)`:
/// `88 pt` label column + `8 pt` gap + plain input with verbatim placeholder that never turns URLs blue.
public struct MacHooSettingsSheetTextField: View {

    private let title: String
    private let prompt: String
    @Binding private var text: String
    private let monospaced: Bool

    public init(
        _ title: String,
        prompt: String,
        text: Binding<String>,
        monospaced: Bool = false
    ) {

        self.title      = title
        self.prompt     = prompt
        self._text      = text
        self.monospaced = monospaced

    }

    public var body: some View {

        let fieldFont = monospaced ? Font.system(size: 13, design: .monospaced) : MacHooSettingsTheme.rowFont

        HStack(alignment: .center, spacing: 8) {

            Text(title)
                .font(MacHooSettingsTheme.rowFont)
                .foregroundStyle(MacHooSettingsTheme.label)
                .frame(minWidth: 88, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)

            ZStack(alignment: .leading) {

                if text.isEmpty {

                    Text(verbatim: prompt)
                        .font(fieldFont)
                        .foregroundStyle(MacHooSettingsTheme.secondary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                }

                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(fieldFont)
                    .foregroundStyle(MacHooSettingsTheme.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(title)

            }

        }

    }

}
