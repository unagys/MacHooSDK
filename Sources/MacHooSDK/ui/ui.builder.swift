import Foundation

/// SwiftUI-style result builder for composing declarative `MacHooViewNode` trees
/// that hot-reload live into the host without restarting it.
@resultBuilder
public struct MacHooUIBuilder {

    public static func buildBlock(_ components: [MacHooViewNode]...) -> [MacHooViewNode] {

        components.flatMap { $0 }

    }

    public static func buildExpression(_ expression: MacHooViewNode) -> [MacHooViewNode] {

        [expression]

    }

    public static func buildExpression(_ expression: [MacHooViewNode]) -> [MacHooViewNode] {

        expression

    }

    public static func buildOptional(_ component: [MacHooViewNode]?) -> [MacHooViewNode] {

        component ?? []

    }

    public static func buildEither(first component: [MacHooViewNode]) -> [MacHooViewNode] {

        component

    }

    public static func buildEither(second component: [MacHooViewNode]) -> [MacHooViewNode] {

        component

    }

    public static func buildArray(_ components: [[MacHooViewNode]]) -> [MacHooViewNode] {

        components.flatMap { $0 }

    }

}

public func MacHooVStack(
    spacing: Double = 8,
    alignment: MacHooStackAlignment = .leading,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    .vstack(spacing: spacing, alignment: alignment, children: content())

}

public func MacHooHStack(
    spacing: Double = 8,
    alignment: MacHooStackAlignment = .center,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    .hstack(spacing: spacing, alignment: alignment, children: content())

}

public func MacHooZStack(
    alignment: MacHooStackAlignment = .center,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    .zstack(alignment: alignment, children: content())

}

public func MacHooGlassCard(
    cornerRadius: Double = 16,
    padding: Double = 12,
    accentHex: String? = nil,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    let children = content()
    let body: MacHooViewNode = children.count == 1 ? children[0] : .vstack(spacing: 8, alignment: .leading, children: children)
    return .glassCard(cornerRadius: cornerRadius, padding: padding, accentHex: accentHex, child: body)

}

public func MacHooCameraRow(
    leading: (() -> MacHooViewNode)? = nil,
    centerBelowCamera: (() -> MacHooViewNode)? = nil,
    trailing: (() -> MacHooViewNode)? = nil
) -> MacHooViewNode {

    .cameraKeepoutRow(
        leading: leading?(),
        centerBelowCamera: centerBelowCamera?(),
        trailing: trailing?()
    )

}

public func MacHooText(
    _ value: String,
    style: MacHooFontStyle = .body,
    weight: MacHooFontWeight = .regular,
    colorHex: String? = nil,
    lineLimit: Int? = nil
) -> MacHooViewNode {

    .text(value: value, style: style, weight: weight, colorHex: colorHex, lineLimit: lineLimit)

}

public func MacHooSymbol(
    _ name: String,
    size: Double = 16,
    weight: MacHooFontWeight = .medium,
    colorHex: String? = nil
) -> MacHooViewNode {

    .symbol(name: name, size: size, weight: weight, colorHex: colorHex)

}

public func MacHooBadge(
    _ text: String,
    colorHex: String? = nil,
    symbolName: String? = nil
) -> MacHooViewNode {

    .badge(text: text, colorHex: colorHex, symbolName: symbolName)

}

public func MacHooProgress(
    _ value: Double? = nil,
    label: String? = nil,
    colorHex: String? = nil,
    circular: Bool = false
) -> MacHooViewNode {

    .progress(value: value, label: label, colorHex: colorHex, circular: circular)

}

public func MacHooGauge(
    value: Double,
    min: Double = 0,
    max: Double = 1,
    label: String,
    unit: String? = nil,
    colorHex: String? = nil
) -> MacHooViewNode {

    .gauge(value: value, min: min, max: max, label: label, unit: unit, colorHex: colorHex)

}

public func MacHooSparkline(
    _ samples: [Double],
    colorHex: String? = nil,
    height: Double = 28
) -> MacHooViewNode {

    .sparkline(samples: samples, colorHex: colorHex, height: height)

}

public func MacHooButton(
    id: String,
    title: String,
    symbolName: String? = nil,
    role: MacHooActionRole = .standard,
    parameters: [String: String] = [:]
) -> MacHooViewNode {

    .button(id: id, title: title, symbolName: symbolName, role: role, parameters: parameters)

}

public func MacHooToggle(
    key: String,
    title: String,
    isOn: Bool,
    actionID: String = "settings.toggle"
) -> MacHooViewNode {

    .toggle(key: key, title: title, isOn: isOn, actionID: actionID)

}

public func MacHooSlider(
    key: String,
    title: String? = nil,
    value: Double,
    in range: ClosedRange<Double>,
    step: Double? = nil,
    actionID: String = "settings.slider"
) -> MacHooViewNode {

    .slider(
        key: key,
        title: title,
        value: value,
        min: range.lowerBound,
        max: range.upperBound,
        step: step,
        actionID: actionID
    )

}

public func MacHooPicker(
    key: String,
    title: String,
    options: [MacHooPickerOption],
    selectedID: String,
    actionID: String = "settings.picker"
) -> MacHooViewNode {

    .picker(key: key, title: title, options: options, selectedID: selectedID, actionID: actionID)

}

public func MacHooTextField(
    key: String,
    placeholder: String,
    value: String,
    submitActionID: String = "settings.text"
) -> MacHooViewNode {

    .textField(key: key, placeholder: placeholder, value: value, submitActionID: submitActionID)

}

public func MacHooDropZone(
    id: String,
    title: String,
    subtitle: String? = nil,
    acceptedTypes: [String] = [],
    actionID: String = "shelf.drop"
) -> MacHooViewNode {

    .dropZone(id: id, title: title, subtitle: subtitle, acceptedTypes: acceptedTypes, actionID: actionID)

}

public func MacHooDivider() -> MacHooViewNode { .divider }

public func MacHooSpacer(minLength: Double? = nil) -> MacHooViewNode { .spacer(minLength: minLength) }
