import AppKit
import SwiftUI

/// Exact visual tokens mirroring MacNook's real iPadOS 26/27 Settings system (`__IPadTheme` & `__SettingsLayout`)
/// so every `MacHoo-Features` Settings page blends seamlessly with MacNook's built-in Preferences window.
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

    public static let canvas      = pair(0xF2F2F7, 0x1C1C1E)
    public static let card        = pair(0xFFFFFF, 0x2C2C2E)
    public static let tertiary    = pair(0xE5E5EA, 0x3A3A3C)
    public static let separator   = pair(0x3C3C43, 0xFFFFFF, lightAlpha: 0.18, darkAlpha: 0.12)
    public static let rim         = pair(0x000000, 0xFFFFFF).opacity(0.10)
    public static let pillFill    = pair(0x000000, 0xFFFFFF, lightAlpha: 0.065, darkAlpha: 0.11)
    public static let sliderTrack = pair(0xE5E5EA, 0x444446)
    public static let label       = pair(0x000000, 0xFFFFFF)
    public static let secondary   = pair(0x3C3C43, 0xEBEBF5).opacity(0.60)
    public static let chevron     = pair(0x3C3C43, 0xEBEBF5).opacity(0.35)
    public static let blue        = pair(0x0088FF, 0x0091FF)
    public static let actionLabel = pair(0x0064CC, 0x6BB5FF)
    public static let green       = pair(0x34C759, 0x30D158)
    public static let red         = pair(0xFF383C, 0xFF4245)

    public static let cardRadius: CGFloat   = 14
    public static let cardMargin: CGFloat   = 16
    public static let rowMinHeight: CGFloat = 38
    public static let cardShape             = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)

    public static let titleFont    = Font.system(size: 15, weight: .semibold)
    public static let rowFont      = Font.system(size: 13)
    public static let headerFont   = Font.system(size: 13, weight: .semibold)
    public static let subtitleFont = Font.system(size: 11.5)
    public static let footerFont   = Font.system(size: 11)

}

/// Root container matching `__IPadSettingsFormStyle` (`#1C1C1E` / `#F2F2F7` canvas, `680 pt` max column, `16 pt` section spacing).
public struct MacHooSettingsPageContainer<Content: View>: View {

    @ViewBuilder private var content: Content

    public init(@ViewBuilder content: () -> Content) {

        self.content = content()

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
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)

        }
        .background(MacHooSettingsTheme.canvas)

    }

}

/// Grouped iPadOS-style card matching `__IPadSettingsFormStyle.section_card`.
public struct MacHooSettingsCard<Content: View>: View {

    private let title: String?
    private let footer: String?
    private let fullWidth: Bool
    @ViewBuilder private var content: Content

    public init(
        _ title: String? = nil,
        footer: String? = nil,
        fullWidth: Bool = false,
        @ViewBuilder content: () -> Content
    ) {

        self.title     = title
        self.footer    = footer
        self.fullWidth = fullWidth
        self.content   = content()

    }

    public var body: some View {

        VStack(alignment: .leading, spacing: 0) {

            if let title {

                Text(title)
                    .font(MacHooSettingsTheme.headerFont)
                    .foregroundStyle(MacHooSettingsTheme.secondary)
                    .padding(.bottom, 6)
                    .padding(.horizontal, MacHooSettingsTheme.cardMargin)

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
                    .padding(.top, 6)
                    .padding(.horizontal, MacHooSettingsTheme.cardMargin)

            }

        }

    }

}

private struct MacHooSeparatedCardRows<Content: View>: View {

    @ViewBuilder var content: Content

    var body: some View {

        if #available(macOS 15, *) {

            VStack(spacing: 0) {

                Group(subviews: content) { subviews in

                    ForEach(Array(subviews.enumerated()), id: \.element.id) { index, row in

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
                                if index > 0 {

                                    MacHooSettingsTheme.separator
                                        .frame(height: 0.5)
                                        .padding(.horizontal, MacHooSettingsTheme.cardMargin)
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

/// Pill navigation tab bar matching MacNook's `__SettingsTabSection` / `__LiquidTabBar` (no bright blue rectangles).
public struct MacHooSettingsTabBar<Tab: Hashable & CaseIterable & RawRepresentable>: View where Tab.RawValue == String {

    @Binding private var selection: Tab

    public init(selection: Binding<Tab>) {

        self._selection = selection

    }

    public var body: some View {

        HStack(spacing: 3) {

            ForEach(Array(Tab.allCases), id: \.self) { tab in

                let active = selection == tab
                Button {
                    selection = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? MacHooSettingsTheme.label : MacHooSettingsTheme.secondary)
                        .padding(.horizontal, 16)
                        .frame(height: 28)
                        .background(
                            active ? MacHooSettingsTheme.tertiary : Color.clear,
                            in: Capsule(style: .continuous)
                        )
                        .overlay {
                            if active {

                                Capsule(style: .continuous)
                                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)

                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)

            }

        }
        .padding(3)
        .background(MacHooSettingsTheme.pillFill, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(MacHooSettingsTheme.rim.opacity(0.6), lineWidth: 0.5)
        }
        .frame(maxWidth: .infinity)

    }

}

/// Row with optional secondary caption and trailing control.
public struct MacHooSettingsRow<Accessory: View>: View {

    private let title: String
    private let note: String?
    @ViewBuilder private var accessory: Accessory

    public init(_ title: String, note: String? = nil, @ViewBuilder accessory: () -> Accessory) {

        self.title     = title
        self.note      = note
        self.accessory = accessory()

    }

    public var body: some View {

        HStack(spacing: 12) {

            VStack(alignment: .leading, spacing: 2) {

                Text(title)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(MacHooSettingsTheme.label)
                if let note {

                    Text(note)
                        .font(MacHooSettingsTheme.subtitleFont)
                        .foregroundStyle(MacHooSettingsTheme.secondary)

                }

            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            accessory

        }

    }

}

/// Switch row matching MacNook's `__IPadSettingsToggleStyle` (green `#30D158` / `#34C759` switch).
public struct MacHooSettingsToggleRow: View {

    private let title: String
    private let note: String?
    @Binding private var isOn: Bool

    public init(_ title: String, note: String? = nil, isOn: Binding<Bool>) {

        self.title = title
        self.note  = note
        self._isOn = isOn

    }

    public var body: some View {

        MacHooSettingsRow(title, note: note) {

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .tint(MacHooSettingsTheme.green)

        }

    }

}

/// Clean plain-label menu picker matching MacNook's `__SettingPicker` / `__GlassPicker` (no heavy AppKit popup box).
public struct MacHooSettingsPickerRow<Value: Hashable>: View {

    private let title: String
    private let note: String?
    @Binding private var selection: Value
    private let choices: [Value]
    private let label: (Value) -> String

    public init(
        _ title: String,
        note: String? = nil,
        selection: Binding<Value>,
        choices: [Value],
        label: @escaping (Value) -> String
    ) {

        self.title      = title
        self.note       = note
        self._selection = selection
        self.choices    = choices
        self.label      = label

    }

    public var body: some View {

        MacHooSettingsRow(title, note: note) {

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

                (
                    Text(label(selection))
                        .font(MacHooSettingsTheme.rowFont)
                        .foregroundStyle(MacHooSettingsTheme.secondary)
                    + Text(" ")
                    + Text(Image(systemName: "chevron.up.chevron.down"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MacHooSettingsTheme.chevron)
                )
                .contentShape(Rectangle())

            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

        }

    }

}

/// Action row matching MacNook's `__SettingsActionRow` (`actionLabel` blue text or `red` destructive text).
public struct MacHooSettingsActionRow: View {

    private let title: String
    private let detail: String?
    private let role: ButtonRole?
    private let action: () -> Void

    public init(_ title: String, detail: String? = nil, role: ButtonRole? = nil, action: @escaping () -> Void) {

        self.title  = title
        self.detail = detail
        self.role   = role
        self.action = action

    }

    public var body: some View {

        Button(role: role, action: action) {

            HStack(spacing: 8) {

                Text(title)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(role == .destructive ? MacHooSettingsTheme.red : MacHooSettingsTheme.actionLabel)
                Spacer(minLength: 8)
                if let detail {

                    Text(detail)
                        .font(MacHooSettingsTheme.subtitleFont)
                        .foregroundStyle(MacHooSettingsTheme.secondary)

                }

            }
            .contentShape(Rectangle())

        }
        .buttonStyle(.plain)

    }

}

/// Visual option picker grid matching MacNook's `__SettingsVisualPicker` & `__VisualOptionCard`
/// (`14 pt` continuous rounded real preview tiles + `2.5 pt` `#0091FF` selection ring + blue capsule caption).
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

/// Slider row matching MacNook's `__SettingsSliderItem` & `__IPadSlider`
/// (`4 pt` capsule track, `#0091FF` fill, white `24 × 15 pt` capsule thumb, dot endpoints, low/high SF Symbols).
public struct MacHooSettingsSliderRow: View {

    private let title: String
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let lowSymbol: String
    private let highSymbol: String
    private let format: (Double) -> String

    public init(
        _ title: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        lowSymbol: String = "minus",
        highSymbol: String = "plus",
        format: @escaping (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
    ) {

        self.title      = title
        self._value     = value
        self.range      = range
        self.lowSymbol  = lowSymbol
        self.highSymbol = highSymbol
        self.format     = format

    }

    public var body: some View {

        let span     = max(range.upperBound - range.lowerBound, .ulpOfOne)
        let fraction = min(max((value - range.lowerBound) / span, 0.0), 1.0)

        VStack(alignment: .leading, spacing: 4) {

            HStack(spacing: 6) {

                Text(title)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(MacHooSettingsTheme.label)
                Spacer(minLength: 0)
                Text(format(value))
                    .font(MacHooSettingsTheme.subtitleFont.monospacedDigit())
                    .foregroundStyle(MacHooSettingsTheme.secondary)

            }

            HStack(spacing: 10) {

                Image(systemName: lowSymbol)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(MacHooSettingsTheme.secondary)
                    .frame(width: 18)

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
                            .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                            .frame(width: 24, height: 15)
                            .offset(x: x - 12)

                    }
                    .frame(width: width, height: proxy.size.height, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                guard travel > 0 else { return }
                                let nextFraction = min(max((drag.location.x - 12) / travel, 0.0), 1.0)
                                value = range.lowerBound + span * nextFraction
                            }
                    )

                }
                .frame(height: 24)

                Image(systemName: highSymbol)
                    .font(MacHooSettingsTheme.rowFont)
                    .foregroundStyle(MacHooSettingsTheme.secondary)
                    .frame(width: 18)

            }

        }

    }

}
