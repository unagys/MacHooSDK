import Foundation

// MARK: - Result Builder

/// Composes declarative `MacHooViewNode` arrays using Swift result-builder syntax.
///
/// The builder eagerly flattens every control-flow branch into a contiguous array so the resulting
/// AST serializes directly across IPC without nested wrapper types.
@resultBuilder
public struct MacHooUIBuilder {

    // MARK: - Result Builder Operations

    /// Flattens variadic component arrays into a single ordered sibling list.
    ///
    /// - Parameter components: Child node slices produced by statements in the builder block.
    ///
    /// - Returns: A flat array containing every child node in declaration order.
    public static func buildBlock(_ components: [MacHooViewNode]...) -> [MacHooViewNode] {

        // Eagerly flattening into [MacHooViewNode] avoids SwiftUI's nested TupleView generic soup,
        // which would do nothing here except torture the Swift type checker before JSON encoding.
        components.flatMap { $0 }

    }

    /// Lifts a single `MacHooViewNode` expression into a one-element array.
    ///
    /// - Parameter expression: A single declarative node.
    ///
    /// - Returns: A single-element array wrapping `expression`.
    public static func buildExpression(_ expression: MacHooViewNode) -> [MacHooViewNode] {

        [expression]

    }

    /// Passes an existing array of `MacHooViewNode` values straight through the builder.
    ///
    /// - Parameter expression: Pre-assembled child nodes to splice into the parent container.
    ///
    /// - Returns: The provided node array unchanged.
    public static func buildExpression(_ expression: [MacHooViewNode]) -> [MacHooViewNode] {

        expression

    }

    /// Resolves an optional `if` branch to its nodes or an empty list when absent.
    ///
    /// - Parameter component: Nodes emitted when the condition succeeds, or `nil` otherwise.
    ///
    /// - Returns: The unwrapped node array, or an empty array when `component` is `nil`.
    public static func buildOptional(_ component: [MacHooViewNode]?) -> [MacHooViewNode] {

        component ?? []

    }

    /// Selects the primary branch of an `if`/`else` or `switch` statement.
    ///
    /// - Parameter component: Nodes produced by the chosen branch.
    ///
    /// - Returns: The provided node array unchanged.
    public static func buildEither(first component: [MacHooViewNode]) -> [MacHooViewNode] {

        component

    }

    /// Selects the alternate branch of an `if`/`else` or `switch` statement.
    ///
    /// - Parameter component: Nodes produced by the alternate branch.
    ///
    /// - Returns: The provided node array unchanged.
    public static func buildEither(second component: [MacHooViewNode]) -> [MacHooViewNode] {

        component

    }

    /// Flattens nodes generated across iterations of a `for` loop inside the builder.
    ///
    /// - Parameter components: Per-iteration node arrays in loop order.
    ///
    /// - Returns: A single flat array containing all loop-emitted nodes.
    public static func buildArray(_ components: [[MacHooViewNode]]) -> [MacHooViewNode] {

        components.flatMap { $0 }

    }

}

// MARK: - Layout Constructors

/// Creates a vertical stack node arranging its children top to bottom.
///
/// - Parameters:
///   - spacing: Vertical distance in points between adjacent children. Defaults to `8`.
///   - alignment: Horizontal alignment applied to children. Defaults to `.leading`.
///   - content: Builder closure producing the stack's child nodes.
///
/// - Returns: A `.vstack(spacing:alignment:children:)` node.
public func MacHooVStack(
    spacing: Double = 8,
    alignment: MacHooStackAlignment = .leading,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    .vstack(spacing: spacing, alignment: alignment, children: content())

}

/// Creates a horizontal stack node arranging its children leading to trailing.
///
/// - Parameters:
///   - spacing: Horizontal distance in points between adjacent children. Defaults to `8`.
///   - alignment: Vertical alignment applied to children. Defaults to `.center`.
///   - content: Builder closure producing the stack's child nodes.
///
/// - Returns: An `.hstack(spacing:alignment:children:)` node.
public func MacHooHStack(
    spacing: Double = 8,
    alignment: MacHooStackAlignment = .center,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    .hstack(spacing: spacing, alignment: alignment, children: content())

}

/// Creates a depth stack node overlaying its children along the z-axis.
///
/// - Parameters:
///   - alignment: Alignment used to position overlapping children. Defaults to `.center`.
///   - content: Builder closure producing the overlaid child nodes from back to front.
///
/// - Returns: A `.zstack(alignment:children:)` node.
public func MacHooZStack(
    alignment: MacHooStackAlignment = .center,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    .zstack(alignment: alignment, children: content())

}

/// Creates a fixed-column grid node distributing children left to right across rows.
///
/// - Parameters:
///   - columns: Number of grid columns within `1...MacHooUIValidationLimits.maxGridColumns`. Defaults to `2`.
///   - spacing: Uniform row and column gap in points. Defaults to `8`.
///   - content: Builder closure producing the grid's cell nodes.
///
/// - Returns: A `.grid(columns:spacing:children:)` node.
public func MacHooGrid(
    columns: Int = 2,
    spacing: Double = 8,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    .grid(columns: columns, spacing: spacing, children: content())

}

/// Creates a translucent native glass container wrapping one or more child nodes.
///
/// Multiple children are automatically grouped inside a leading-aligned vertical stack with `8`-point
/// spacing, while a single child is embedded directly to minimize AST nesting depth.
///
/// - Parameters:
///   - cornerRadius: Corner radius in points. Defaults to `16`.
///   - padding: Uniform interior inset in points. Defaults to `12`.
///   - accentHex: Optional 6- or 8-digit hex tint applied to the card border or highlight. Defaults to `nil`.
///   - content: Builder closure producing the card's body nodes.
///
/// - Returns: A `.glassCard(cornerRadius:padding:accentHex:child:)` node.
public func MacHooGlassCard(
    cornerRadius: Double = 16,
    padding: Double = 12,
    accentHex: String? = nil,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    let children = content()
    // Unwrap single-child cards directly instead of burning a redundant .vstack level against
    // maxDepth (12). Empty builders still fall through to an empty vstack rather than trapping on [0].
    let body: MacHooViewNode = children.count == 1
        ? children[0]
        : .vstack(spacing: 8, alignment: .leading, children: children)
    return .glassCard(cornerRadius: cornerRadius, padding: padding, accentHex: accentHex, child: body)

}

/// Creates a camera-cutout-safe row flanking the hardware cutout on the sides and placing center content below it.
///
/// - Parameters:
///   - leading: Optional closure returning the node placed to the left of the camera cutout. Defaults to `nil`.
///   - centerBelowCamera: Optional closure returning the node positioned cleanly below the camera cutout. Defaults to `nil`.
///   - trailing: Optional closure returning the node placed to the right of the camera cutout. Defaults to `nil`.
///
/// - Returns: A `.cameraKeepoutRow(leading:centerBelowCamera:trailing:)` node.
public func MacHooCameraRow(
    leading: (() -> MacHooViewNode)? = nil,
    centerBelowCamera: (() -> MacHooViewNode)? = nil,
    trailing: (() -> MacHooViewNode)? = nil
) -> MacHooViewNode {

    // Plain optional closures instead of @MacHooUIBuilder: a nil flank must stay genuinely absent
    // rather than materializing an empty vstack that wastes node budget and skews cutout alignment.
    .cameraKeepoutRow(
        leading: leading?(),
        centerBelowCamera: centerBelowCamera?(),
        trailing: trailing?()
    )

}

/// Creates a collapsible disclosure container with an optional host-to-plugin expansion callback.
///
/// Multiple children are automatically grouped inside a leading-aligned vertical stack with `6`-point
/// spacing, while a single child is embedded directly.
///
/// - Parameters:
///   - id: Stable identifier for the disclosure control.
///   - title: Header label displayed next to the disclosure chevron.
///   - symbolName: Optional SF Symbol name displayed beside the title. Defaults to `nil`.
///   - isExpanded: Initial disclosure state (`true` for expanded, `false` for collapsed). Defaults to `false`.
///   - actionID: Optional action identifier emitted when the user toggles expansion. Defaults to `nil`.
///   - content: Builder closure producing the disclosed body nodes.
///
/// - Returns: A `.disclosure(id:title:symbolName:isExpanded:actionID:child:)` node.
public func MacHooDisclosure(
    id: String,
    title: String,
    symbolName: String? = nil,
    isExpanded: Bool = false,
    actionID: String? = nil,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    let children = content()
    // Same single-child unwrap as MacHooGlassCard so nesting disclosures doesn't eat the depth cap.
    let body: MacHooViewNode = children.count == 1
        ? children[0]
        : .vstack(spacing: 6, alignment: .leading, children: children)
    return .disclosure(
        id: id,
        title: title,
        symbolName: symbolName,
        isExpanded: isExpanded,
        actionID: actionID,
        child: body
    )

}

/// Creates an identity-tagged container that can be targeted by partial `MacHooNodePatch` updates.
///
/// Multiple children are automatically grouped inside a leading-aligned vertical stack with `8`-point
/// spacing, while a single child is wrapped directly.
///
/// - Parameters:
///   - id: Tree-wide unique identifier used to match incoming patches and preserve host view identity.
///   - content: Builder closure producing the keyed subtree.
///
/// - Returns: A `.keyed(id:child:)` node.
public func MacHooKeyed(
    _ id: String,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    let children = content()
    // Avoid double-nesting a synthetic vstack around one child so keyed patching stays O(1) in depth overhead.
    let body: MacHooViewNode = children.count == 1
        ? children[0]
        : .vstack(spacing: 8, alignment: .leading, children: children)
    return .keyed(id: id, child: body)

}

// MARK: - Display & Live Constructors

/// Creates a styled text node rendered with native macOS typography.
///
/// - Parameters:
///   - value: Plain text string to display.
///   - style: Semantic font style resolved by the host. Defaults to `.body`.
///   - weight: Font weight capped to the host hierarchy. Defaults to `.regular`.
///   - colorHex: Optional 6- or 8-digit hex foreground override. Defaults to `nil`.
///   - lineLimit: Optional maximum line count within `1...50`, or `nil` for unconstrained wrapping. Defaults to `nil`.
///
/// - Returns: A `.text(value:style:weight:colorHex:lineLimit:)` node.
public func MacHooText(
    _ value: String,
    style: MacHooFontStyle = .body,
    weight: MacHooFontWeight = .regular,
    colorHex: String? = nil,
    lineLimit: Int? = nil
) -> MacHooViewNode {

    .text(value: value, style: style, weight: weight, colorHex: colorHex, lineLimit: lineLimit)

}

/// Creates a rich inline Markdown node supporting emphasis, inline code, and links without raw HTML.
///
/// - Parameters:
///   - text: Markdown source string bounded by `MacHooUIValidationLimits.maxMarkdownLength`.
///   - maxLines: Optional maximum rendered line count within `1...100`. Defaults to `nil`.
///   - color: Optional semantic color token for foreground text. Defaults to `nil`.
///
/// - Returns: A `.markdown(text:maxLines:color:)` node.
public func MacHooMarkdown(
    _ text: String,
    maxLines: Int? = nil,
    color: MacHooColorToken? = nil
) -> MacHooViewNode {

    .markdown(text: text, maxLines: maxLines, color: color)

}

/// Creates an SF Symbol glyph node resolved natively by the host.
///
/// - Parameters:
///   - name: System SF Symbol identifier.
///   - size: Point size within `6...128`. Defaults to `16`.
///   - weight: Symbol stroke weight. Defaults to `.medium`.
///   - colorHex: Optional 6- or 8-digit hex tint override. Defaults to `nil`.
///
/// - Returns: A `.symbol(name:size:weight:colorHex:)` node.
public func MacHooSymbol(
    _ name: String,
    size: Double = 16,
    weight: MacHooFontWeight = .medium,
    colorHex: String? = nil
) -> MacHooViewNode {

    .symbol(name: name, size: size, weight: weight, colorHex: colorHex)

}

/// Creates a compact pill badge with optional leading SF Symbol and accent color.
///
/// - Parameters:
///   - text: Short badge caption between `1` and `64` characters.
///   - colorHex: Optional 6- or 8-digit hex tint override. Defaults to `nil`.
///   - symbolName: Optional SF Symbol name displayed before `text`. Defaults to `nil`.
///
/// - Returns: A `.badge(text:colorHex:symbolName:)` node.
public func MacHooBadge(
    _ text: String,
    colorHex: String? = nil,
    symbolName: String? = nil
) -> MacHooViewNode {

    .badge(text: text, colorHex: colorHex, symbolName: symbolName)

}

/// Creates a determinate or indeterminate progress indicator node.
///
/// - Parameters:
///   - value: Normalized completion fraction within `0...1`, or `nil` for an indeterminate spinner/bar. Defaults to `nil`.
///   - label: Optional descriptive caption up to `128` characters. Defaults to `nil`.
///   - colorHex: Optional 6- or 8-digit hex tint override. Defaults to `nil`.
///   - circular: Pass `true` for a circular ring indicator or `false` for a linear bar. Defaults to `false`.
///
/// - Returns: A `.progress(value:label:colorHex:circular:)` node.
public func MacHooProgress(
    _ value: Double? = nil,
    label: String? = nil,
    colorHex: String? = nil,
    circular: Bool = false
) -> MacHooViewNode {

    .progress(value: value, label: label, colorHex: colorHex, circular: circular)

}

/// Creates a bounded numeric gauge displaying a value within a configured range.
///
/// - Parameters:
///   - value: Current finite reading.
///   - min: Lower bound of the gauge scale. Defaults to `0`.
///   - max: Upper bound of the gauge scale, strictly greater than `min`. Defaults to `1`.
///   - label: Descriptive caption between `1` and `128` characters.
///   - unit: Optional short unit suffix up to `32` characters. Defaults to `nil`.
///   - colorHex: Optional 6- or 8-digit hex tint override. Defaults to `nil`.
///
/// - Returns: A `.gauge(value:min:max:label:unit:colorHex:)` node.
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

/// Creates a compact sparkline graph plotting an ordered sequence of numeric samples.
///
/// - Parameters:
///   - samples: Finite sample values capped at `MacHooUIValidationLimits.maxSparklineSamples`.
///   - colorHex: Optional 6- or 8-digit hex stroke override. Defaults to `nil`.
///   - height: Rendered height in points within `8...200`. Defaults to `28`.
///
/// - Returns: A `.sparkline(samples:colorHex:height:)` node.
public func MacHooSparkline(
    _ samples: [Double],
    colorHex: String? = nil,
    height: Double = 28
) -> MacHooViewNode {

    .sparkline(samples: samples, colorHex: colorHex, height: height)

}

/// Creates a host-driven live timer node that ticks natively without per-second IPC updates.
///
/// - Parameters:
///   - referenceDate: Anchor timestamp from which elapsed or remaining duration is computed.
///   - style: Formatting style for the rendered clock text. Defaults to `.timer`.
///   - countingDown: Pass `true` to count down toward `referenceDate` or `false` to count up. Defaults to `false`.
///   - fontStyle: Semantic font style applied to the readout. Defaults to `.monospacedDigit`.
///   - color: Optional semantic color token for the readout. Defaults to `nil`.
///
/// - Returns: A `.liveTimer(referenceEpochSeconds:style:countingDown:fontStyle:color:)` node.
public func MacHooLiveTimer(
    referenceDate: Date,
    style: MacHooTimerStyle = .timer,
    countingDown: Bool = false,
    fontStyle: MacHooFontStyle = .monospacedDigit,
    color: MacHooColorToken? = nil
) -> MacHooViewNode {

    // Flatten Date to Unix epoch seconds on the wire so plugin and host encoders can't silently
    // disagree between Foundation's 2001 reference date, ISO-8601 strings, and Unix seconds.
    .liveTimer(
        referenceEpochSeconds: referenceDate.timeIntervalSince1970,
        style: style,
        countingDown: countingDown,
        fontStyle: fontStyle,
        color: color
    )

}

/// Creates an animated bar waveform driven on the host render server.
///
/// - Parameters:
///   - levels: Normalized bar amplitudes within `0...1`, containing `1...MacHooUIValidationLimits.maxWaveformBars` entries.
///   - color: Optional semantic color token applied to the bars. Defaults to `nil`.
///   - height: Rendered height in points within `8...120`. Defaults to `24`.
///
/// - Returns: A `.waveform(levels:color:height:)` node.
public func MacHooWaveform(
    _ levels: [Double],
    color: MacHooColorToken? = nil,
    height: Double = 24
) -> MacHooViewNode {

    .waveform(levels: levels, color: color, height: height)

}

/// Creates concentric progress rings rendered and animated by the host.
///
/// - Parameters:
///   - rings: Ring descriptors containing `1...MacHooUIValidationLimits.maxActivityRings` items ordered outer to inner.
///   - size: Outer diameter in points within `16...160`. Defaults to `44`.
///   - lineWidth: Stroke thickness in points within `2...16`. Defaults to `5`.
///
/// - Returns: An `.activityRings(rings:size:lineWidth:)` node.
public func MacHooActivityRings(
    _ rings: [MacHooRingItem],
    size: Double = 44,
    lineWidth: Double = 5
) -> MacHooViewNode {

    .activityRings(rings: rings, size: size, lineWidth: lineWidth)

}

/// Creates an application icon node resolved natively by the host from a bundle identifier.
///
/// - Parameters:
///   - bundleID: Reverse-DNS macOS application bundle identifier.
///   - size: Square icon edge length in points within `12...96`. Defaults to `24`.
///   - cornerRadius: Corner clipping radius in points within `0...48`. Defaults to `6`.
///
/// - Returns: An `.appIcon(bundleID:size:cornerRadius:)` node.
public func MacHooAppIcon(
    bundleID: String,
    size: Double = 24,
    cornerRadius: Double = 6
) -> MacHooViewNode {

    .appIcon(bundleID: bundleID, size: size, cornerRadius: cornerRadius)

}

/// Creates a file thumbnail preview node resolved by the host for a plugin-leased path.
///
/// - Parameters:
///   - path: Absolute filesystem path leased to the owning plugin without traversal segments.
///   - size: Square preview edge length in points within `16...128`. Defaults to `40`.
///   - cornerRadius: Corner clipping radius in points within `0...48`. Defaults to `8`.
///
/// - Returns: A `.filePreview(path:size:cornerRadius:)` node.
public func MacHooFilePreview(
    path: String,
    size: Double = 40,
    cornerRadius: Double = 8
) -> MacHooViewNode {

    .filePreview(path: path, size: size, cornerRadius: cornerRadius)

}

/// Creates a monospaced code or token pill with built-in one-click clipboard copy in the host.
///
/// - Parameters:
///   - text: Copyable code or token string between `1` and `512` characters.
///   - label: Optional caption up to `64` characters displayed beside the code. Defaults to `nil`.
///   - masked: Pass `true` to obscure the displayed value while preserving copy support. Defaults to `false`.
///
/// - Returns: A `.copyableCode(text:label:masked:)` node.
public func MacHooCopyableCode(
    _ text: String,
    label: String? = nil,
    masked: Bool = false
) -> MacHooViewNode {

    .copyableCode(text: text, label: label, masked: masked)

}

// MARK: - Interactive Controls

/// Creates an interactive button node that triggers an action callback on click.
///
/// - Parameters:
///   - id: Stable action identifier routed back to the plugin when clicked.
///   - title: Button label between `1` and `128` characters.
///   - symbolName: Optional SF Symbol name displayed alongside `title`. Defaults to `nil`.
///   - role: Visual prominence and semantic intent of the button. Defaults to `.standard`.
///   - parameters: Optional string key-value payload forwarded with the action event. Defaults to `[:]`.
///
/// - Returns: A `.button(id:title:symbolName:role:parameters:)` node.
public func MacHooButton(
    id: String,
    title: String,
    symbolName: String? = nil,
    role: MacHooActionRole = .standard,
    parameters: [String: String] = [:]
) -> MacHooViewNode {

    .button(id: id, title: title, symbolName: symbolName, role: role, parameters: parameters)

}

/// Creates a boolean switch control node bound to a preference key.
///
/// - Parameters:
///   - key: Preference or form field key included in the action callback.
///   - title: Control label between `1` and `128` characters.
///   - isOn: Current switch state (`true` for enabled, `false` for disabled).
///   - actionID: Action identifier emitted when toggled. Defaults to `"settings.toggle"`.
///
/// - Returns: A `.toggle(key:title:isOn:actionID:)` node.
public func MacHooToggle(
    key: String,
    title: String,
    isOn: Bool,
    actionID: String = "settings.toggle"
) -> MacHooViewNode {

    .toggle(key: key, title: title, isOn: isOn, actionID: actionID)

}

/// Creates a continuous or stepped slider control over a closed numeric range.
///
/// - Parameters:
///   - key: Preference or form field key included in the action callback.
///   - title: Optional label up to `128` characters displayed above or beside the slider. Defaults to `nil`.
///   - value: Current finite slider position.
///   - range: Closed lower-to-upper bounds for the slider track (`upperBound` must exceed `lowerBound` during validation).
///   - step: Optional positive discrete step increment, or `nil` for continuous movement. Defaults to `nil`.
///   - actionID: Action identifier emitted when the user adjusts the slider. Defaults to `"settings.slider"`.
///
/// - Returns: A `.slider(key:title:value:min:max:step:actionID:)` node.
public func MacHooSlider(
    key: String,
    title: String? = nil,
    value: Double,
    in range: ClosedRange<Double>,
    step: Double? = nil,
    actionID: String = "settings.slider"
) -> MacHooViewNode {

    // ClosedRange guarantees lowerBound <= upperBound at the call site, though a degenerate
    // zero-width range (x...x) still gets bounced later by validateNumericBounds.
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

/// Creates a menu-style selection picker control.
///
/// - Parameters:
///   - key: Preference or form field key included in the action callback.
///   - title: Picker label between `1` and `128` characters.
///   - options: Non-empty option list capped at `MacHooUIValidationLimits.maxPickerOptions`.
///   - selectedID: Identifier matching one entry in `options`.
///   - actionID: Action identifier emitted when the selection changes. Defaults to `"settings.picker"`.
///
/// - Returns: A `.picker(key:title:options:selectedID:actionID:)` node.
public func MacHooPicker(
    key: String,
    title: String,
    options: [MacHooPickerOption],
    selectedID: String,
    actionID: String = "settings.picker"
) -> MacHooViewNode {

    .picker(key: key, title: title, options: options, selectedID: selectedID, actionID: actionID)

}

/// Creates an inline segmented control for switching between discrete modes or tabs.
///
/// - Parameters:
///   - key: Preference or form field key included in the action callback.
///   - options: Non-empty segment list capped at `MacHooUIValidationLimits.maxPickerOptions`.
///   - selectedID: Identifier matching one entry in `options`.
///   - actionID: Action identifier emitted when the active segment changes. Defaults to `"ui.segment"`.
///
/// - Returns: A `.segmented(key:options:selectedID:actionID:)` node.
public func MacHooSegmented(
    key: String,
    options: [MacHooPickerOption],
    selectedID: String,
    actionID: String = "ui.segment"
) -> MacHooViewNode {

    .segmented(key: key, options: options, selectedID: selectedID, actionID: actionID)

}

/// Creates a single-line text input field.
///
/// - Parameters:
///   - key: Form field key included in the submit callback.
///   - placeholder: Hint string up to `128` characters shown when the field is empty.
///   - value: Initial text value populated in the field. Defaults to `""`.
///   - submitActionID: Action identifier emitted when the user commits input. Defaults to `"settings.text"`.
///
/// - Returns: A `.textField(key:placeholder:value:submitActionID:)` node.
public func MacHooTextField(
    key: String,
    placeholder: String,
    value: String = "",
    submitActionID: String = "settings.text"
) -> MacHooViewNode {

    .textField(key: key, placeholder: placeholder, value: value, submitActionID: submitActionID)

}

/// Creates a masked credential input field whose value is never echoed back onto the AST.
///
/// - Parameters:
///   - key: Form field key included in the submit callback.
///   - placeholder: Hint string up to `128` characters shown when the field is empty.
///   - submitActionID: Action identifier emitted when the user submits the secret. Defaults to `"settings.secret"`.
///
/// - Returns: A `.secureField(key:placeholder:submitActionID:)` node.
public func MacHooSecureField(
    key: String,
    placeholder: String,
    submitActionID: String = "settings.secret"
) -> MacHooViewNode {

    // SAFETY: Deliberately no initial `value` parameter—credentials must never ride outbound in
    // serialized view trees where IPC traces or inspector snapshots can scoop them up.
    .secureField(key: key, placeholder: placeholder, submitActionID: submitActionID)

}

/// Creates a scrollable multi-line text input field bounded to a maximum height.
///
/// - Parameters:
///   - key: Form field key included in the submit callback.
///   - placeholder: Hint string up to `128` characters shown when the field is empty.
///   - value: Initial multi-line text content capped at `MacHooUIValidationLimits.maxMarkdownLength`. Defaults to `""`.
///   - maxHeight: Maximum editor height in points within `40...360`. Defaults to `96`.
///   - submitActionID: Action identifier emitted when the user commits edits. Defaults to `"ui.textarea"`.
///
/// - Returns: A `.textArea(key:placeholder:value:maxHeight:submitActionID:)` node.
public func MacHooTextArea(
    key: String,
    placeholder: String,
    value: String = "",
    maxHeight: Double = 96,
    submitActionID: String = "ui.textarea"
) -> MacHooViewNode {

    .textArea(key: key, placeholder: placeholder, value: value, maxHeight: maxHeight, submitActionID: submitActionID)

}

/// Creates a discrete numeric stepper control with optional unit display.
///
/// - Parameters:
///   - key: Preference or form field key included in the action callback.
///   - title: Control label between `1` and `128` characters.
///   - value: Current finite numeric value.
///   - min: Lower bound of the stepper range.
///   - max: Upper bound of the stepper range, strictly greater than `min`.
///   - step: Positive increment applied per click. Defaults to `1`.
///   - unit: Optional short unit suffix up to `24` characters. Defaults to `nil`.
///   - actionID: Action identifier emitted when the value changes. Defaults to `"settings.stepper"`.
///
/// - Returns: A `.stepper(key:title:value:min:max:step:unit:actionID:)` node.
public func MacHooStepper(
    key: String,
    title: String,
    value: Double,
    min: Double,
    max: Double,
    step: Double = 1,
    unit: String? = nil,
    actionID: String = "settings.stepper"
) -> MacHooViewNode {

    .stepper(
        key: key,
        title: title,
        value: value,
        min: min,
        max: max,
        step: step,
        unit: unit,
        actionID: actionID
    )

}

/// Creates a drag-and-drop target node accepting files dragged by the user.
///
/// - Parameters:
///   - id: Stable drop-zone identifier echoed in file-drop events.
///   - title: Primary prompt between `1` and `128` characters.
///   - subtitle: Optional secondary guidance up to `256` characters. Defaults to `nil`.
///   - acceptedTypes: Uniform Type Identifiers accepted by the drop target, up to `32` entries. Defaults to `[]`.
///   - actionID: Action identifier routed alongside the drop event. Defaults to `"shelf.drop"`.
///
/// - Returns: A `.dropZone(id:title:subtitle:acceptedTypes:actionID:)` node.
public func MacHooDropZone(
    id: String,
    title: String,
    subtitle: String? = nil,
    acceptedTypes: [String] = [],
    actionID: String = "shelf.drop"
) -> MacHooViewNode {

    .dropZone(id: id, title: title, subtitle: subtitle, acceptedTypes: acceptedTypes, actionID: actionID)

}

// MARK: - Structural Primitives

/// Creates a hairline visual separator node.
///
/// - Returns: A `.divider` node.
public func MacHooDivider() -> MacHooViewNode { .divider }

/// Creates a flexible spacing node that expands along its parent stack's axis.
///
/// - Parameter minLength: Optional minimum length in points within `0...400`. Defaults to `nil`.
///
/// - Returns: A `.spacer(minLength:)` node.
public func MacHooSpacer(minLength: Double? = nil) -> MacHooViewNode { .spacer(minLength: minLength) }

/// Creates a zero-IPC word-timed lyrics node rendered natively on the host's timeline render server.
///
/// - Parameters:
///   - lines: Ordered word-timed lyric lines (up to `MacHooUIValidationLimits.maxLyricLines`).
///   - clockAnchor: Wall-clock anchor matching `elapsedAtAnchor`.
///   - elapsedAtAnchor: Track playback position in seconds at `clockAnchor`.
///   - playbackRate: Playback speed multiplier (`0...4`, defaults to `1.0`).
///   - isPlaying: Pass `true` when playback is actively advancing.
///   - showRomanization: Pass `true` to render romanized/phonetic sublines when available.
///   - accent: Optional semantic accent color token for active word highlights.
///
/// - Returns: A `.timedLyrics(...)` node.
public func MacHooTimedLyrics(
    lines: [MacHooTimedLyricLine],
    clockAnchor: Date = Date(),
    elapsedAtAnchor: Double = 0,
    playbackRate: Double = 1.0,
    isPlaying: Bool = true,
    showRomanization: Bool = true,
    accent: MacHooColorToken? = nil
) -> MacHooViewNode {

    .timedLyrics(
        lines: lines,
        clockAnchorEpoch: clockAnchor.timeIntervalSince1970,
        elapsedAtAnchor: elapsedAtAnchor,
        playbackRate: playbackRate,
        isPlaying: isPlaying,
        showRomanization: showRomanization,
        accent: accent
    )

}

/// Creates a locale-aware text node resolved natively against the host's active BCP-47 locale.
///
/// - Parameters:
///   - defaultValue: Fallback text used when no translation matches the host locale.
///   - translations: Map of BCP-47 locale tags (e.g. `"id"`, `"ko"`, `"ja"`) to translated text.
///   - style: Semantic font style; defaults to `.body`.
///   - weight: Semantic font weight; defaults to `.regular`.
///   - color: Optional semantic color token; defaults to `nil`.
///   - lineLimit: Optional line cap (`1...20`); defaults to `nil`.
///
/// - Returns: A `.localizedText(...)` node.
public func MacHooLocalizedTextNode(
    _ defaultValue: String,
    translations: [String: String] = [:],
    style: MacHooFontStyle = .body,
    weight: MacHooFontWeight = .regular,
    color: MacHooColorToken? = nil,
    lineLimit: Int? = nil
) -> MacHooViewNode {

    .localizedText(
        content: MacHooLocalizedText(defaultValue, translations: translations),
        style: style,
        weight: weight,
        color: color,
        lineLimit: lineLimit
    )

}

// MARK: - Universal Styling, Hover, Media & Rich Form Constructors (v2.1)

/// Creates a styled container applying bounded sizing, opacity, continuous corners, tint, border, and clipping.
public func MacHooStyled(
    minWidth: Double? = nil,
    maxWidth: Double? = nil,
    minHeight: Double? = nil,
    maxHeight: Double? = nil,
    opacity: Double = 1.0,
    cornerRadius: Double? = nil,
    background: MacHooColorToken? = nil,
    border: MacHooColorToken? = nil,
    borderWidth: Double = 0,
    clipped: Bool = false,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    let children = content()
    let body: MacHooViewNode = children.count == 1
        ? children[0]
        : .vstack(spacing: 8, alignment: .leading, children: children)
    return .styled(
        minWidth: minWidth,
        maxWidth: maxWidth,
        minHeight: minHeight,
        maxHeight: maxHeight,
        opacity: opacity,
        cornerRadius: cornerRadius,
        background: background,
        border: border,
        borderWidth: borderWidth,
        clipped: clipped,
        child: body
    )

}

/// Creates a native hover-revealed overlay container rendered on the host with zero IPC on pointer hover.
public func MacHooHoverOverlay(
    scrimOpacity: Double = 0.4,
    transition: MacHooTransitionHint = .smooth,
    content: () -> MacHooViewNode,
    overlay: () -> MacHooViewNode
) -> MacHooViewNode {

    .hoverOverlay(scrimOpacity: scrimOpacity, transition: transition, content: content(), overlay: overlay())

}

/// Creates a native square media artwork node supporting both static cover data and opaque host motion references.
public func MacHooMediaArtwork(
    imageData: Data? = nil,
    motionReference: String? = nil,
    size: Double = 216,
    cornerRadius: Double = 12
) -> MacHooViewNode {

    .mediaArtwork(
        base64Data: imageData?.base64EncodedString(),
        motionReference: motionReference,
        size: size,
        cornerRadius: cornerRadius
    )

}

/// Creates a zero-IPC host-driven media progress timeline with optional scrub-to-seek action routing.
public func MacHooMediaProgress(
    clockAnchor: Date = Date(),
    elapsedAtAnchor: Double,
    duration: Double,
    playbackRate: Double = 1.0,
    isPlaying: Bool = true,
    seekActionID: String? = nil,
    color: MacHooColorToken? = nil
) -> MacHooViewNode {

    .mediaProgress(
        clockAnchorEpoch: clockAnchor.timeIntervalSince1970,
        elapsedAtAnchor: elapsedAtAnchor,
        duration: duration,
        playbackRate: playbackRate,
        isPlaying: isPlaying,
        seekActionID: seekActionID,
        color: color
    )

}

/// Creates a safe clickable link node restricted to `https`, `http`, `mailto`, and `machoo` URLs.
public func MacHooLink(
    _ title: String,
    url: String,
    symbolName: String? = "arrow.up.right.square",
    color: MacHooColorToken? = .accent
) -> MacHooViewNode {

    .link(title: title, url: url, symbolName: symbolName, color: color)

}

/// Creates a native color picker control bound to `key` and `actionID`.
public func MacHooColorPicker(
    key: String,
    title: String,
    hexValue: String,
    actionID: String
) -> MacHooViewNode {

    .colorPicker(key: key, title: title, hexValue: hexValue, actionID: actionID)

}

/// Creates a native date or time picker control bound to `key` and `actionID`.
public func MacHooDatePicker(
    key: String,
    title: String,
    date: Date,
    components: MacHooDatePickerComponents = .dateAndTime,
    actionID: String
) -> MacHooViewNode {

    .datePicker(
        key: key,
        title: title,
        epochSeconds: date.timeIntervalSince1970,
        components: components,
        actionID: actionID
    )

}
