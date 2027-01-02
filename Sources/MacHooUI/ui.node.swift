import Foundation

// MARK: - Declarative UI AST

/// Represents a serializable native UI abstract syntax tree rendered out of process by the host.
///
/// Extensions construct and transmit `MacHooViewNode` values over IPC so the host renders native
/// glass materials, system typography, hardware-accelerated animations, and camera-cutout geometry
/// without loading untrusted plugin binaries into the host process.
public indirect enum MacHooViewNode: Sendable, Hashable, Codable {

    // MARK: - Core Layout & Display Nodes (v1.0 Wire-Compatible)

    // WARNING: Synthesized Codable keys every enum case and associated label directly onto the wire.
    // Renaming a case or parameter label here silently breaks older out-of-process extensions in the wild.

    /// Arranges child nodes vertically with configurable spacing and horizontal alignment.
    case vstack(spacing: Double = 8, alignment: MacHooStackAlignment = .leading, children: [MacHooViewNode])

    /// Arranges child nodes horizontally with configurable spacing and vertical alignment.
    case hstack(spacing: Double = 8, alignment: MacHooStackAlignment = .center, children: [MacHooViewNode])

    /// Overlays child nodes along the z-axis using the specified alignment.
    case zstack(alignment: MacHooStackAlignment = .center, children: [MacHooViewNode])

    /// Wraps a single child node inside a translucent native glass surface.
    case glassCard(cornerRadius: Double = 16, padding: Double = 12, accentHex: String? = nil, child: MacHooViewNode)

    /// Positions optional leading and trailing nodes around the camera cutout with center content below it.
    case cameraKeepoutRow(
        leading: MacHooViewNode? = nil,
        centerBelowCamera: MacHooViewNode? = nil,
        trailing: MacHooViewNode? = nil
    )

    /// Wraps a child node in a scrollable container along the specified axis.
    case scroll(axis: MacHooAxis = .vertical, maxHeight: Double? = nil, child: MacHooViewNode)

    /// Renders plain text using host-resolved macOS typography.
    case text(
        value: String,
        style: MacHooFontStyle = .body,
        weight: MacHooFontWeight = .regular,
        colorHex: String? = nil,
        lineLimit: Int? = nil
    )

    /// Renders an SF Symbol glyph resolved natively by the host.
    case symbol(name: String, size: Double = 16, weight: MacHooFontWeight = .medium, colorHex: String? = nil)

    /// Renders a compact tinted status pill with optional SF Symbol.
    case badge(text: String, colorHex: String? = nil, symbolName: String? = nil)

    /// Renders a linear or circular determinate/indeterminate progress indicator.
    case progress(value: Double? = nil, label: String? = nil, colorHex: String? = nil, circular: Bool = false)

    /// Renders a labeled numeric gauge across a bounded `[min, max]` scale.
    case gauge(value: Double, min: Double = 0, max: Double = 1, label: String, unit: String? = nil, colorHex: String? = nil)

    /// Plots an ordered series of finite samples as a compact sparkline.
    case sparkline(samples: [Double], colorHex: String? = nil, height: Double = 28)

    /// Renders an inline base64-encoded raster image capped at `MacHooUIValidationLimits.maxImageBytes`.
    case image(base64Data: String, width: Double, height: Double, cornerRadius: Double = 8)

    /// Renders a clickable button that dispatches an action callback with optional parameters.
    case button(
        id: String,
        title: String,
        symbolName: String? = nil,
        role: MacHooActionRole = .standard,
        parameters: [String: String] = [:]
    )

    /// Renders a boolean switch control bound to `key` and `actionID`.
    case toggle(key: String, title: String, isOn: Bool, actionID: String)

    /// Renders a continuous or stepped numeric slider bound to `key` and `actionID`.
    case slider(key: String, title: String? = nil, value: Double, min: Double, max: Double, step: Double? = nil, actionID: String)

    /// Renders a menu selection picker bound to `key` and `actionID`.
    case picker(key: String, title: String, options: [MacHooPickerOption], selectedID: String, actionID: String)

    /// Renders a single-line text input field that dispatches `submitActionID` on commit.
    case textField(key: String, placeholder: String, value: String, submitActionID: String)

    /// Renders a file drag-and-drop target filtering by Uniform Type Identifiers.
    case dropZone(id: String, title: String, subtitle: String? = nil, acceptedTypes: [String] = [], actionID: String)

    /// Renders a hairline visual separator.
    case divider

    /// Inserts flexible layout space with an optional minimum length in points.
    case spacer(minLength: Double? = nil)

    /// Applies explicit edge insets around a single child node.
    case padded(top: Double, leading: Double, bottom: Double, trailing: Double, child: MacHooViewNode)

    // MARK: - Identity, Zero-IPC Live, Host Assets & Rich Form Nodes (v1.1)

    /// Wraps a subtree with a tree-wide unique `id` for partial `MacHooNodePatch` updates and preserved view identity.
    case keyed(id: String, child: MacHooViewNode)

    /// Renders a live counting timer natively in the host with zero per-second IPC traffic.
    case liveTimer(
        referenceEpochSeconds: Double,
        style: MacHooTimerStyle = .timer,
        countingDown: Bool = false,
        fontStyle: MacHooFontStyle = .monospacedDigit,
        color: MacHooColorToken? = nil
    )

    /// Renders normalized signal levels (`0...1`) as animated vertical bars driven on the host render server.
    case waveform(levels: [Double], color: MacHooColorToken? = nil, height: Double = 24)

    /// Renders `1...4` concentric activity rings animated smoothly on the host render server.
    case activityRings(rings: [MacHooRingItem], size: Double = 44, lineWidth: Double = 5)

    /// Renders a macOS application icon resolved natively by the host at exact drawn size.
    case appIcon(bundleID: String, size: Double = 24, cornerRadius: Double = 6)

    /// Renders a host-resolved file preview strictly scoped to paths leased to the owning plugin.
    case filePreview(path: String, size: Double = 40, cornerRadius: Double = 8)

    /// Arranges child nodes in a fixed-column responsive grid (`1...6` columns).
    case grid(columns: Int = 2, spacing: Double = 8, children: [MacHooViewNode])

    /// Renders a segmented picker control for switching modes or tabs inline.
    case segmented(key: String, options: [MacHooPickerOption], selectedID: String, actionID: String)

    /// Renders a collapsible disclosure container with an optional expansion-change callback.
    case disclosure(
        id: String,
        title: String,
        symbolName: String? = nil,
        isExpanded: Bool = false,
        actionID: String? = nil,
        child: MacHooViewNode
    )

    /// Renders a masked secret input field whose value is never echoed on the AST or logged by host inspectors.
    case secureField(key: String, placeholder: String, submitActionID: String)

    /// Renders a multi-line text input field bounded to `maxHeight`.
    case textArea(key: String, placeholder: String, value: String, maxHeight: Double = 96, submitActionID: String)

    /// Renders a discrete numeric stepper control with an optional display unit.
    case stepper(
        key: String,
        title: String,
        value: Double,
        min: Double,
        max: Double,
        step: Double = 1,
        unit: String? = nil,
        actionID: String
    )

    /// Renders a safe inline Markdown subset (emphasis, inline code, links) without raw HTML execution.
    case markdown(text: String, maxLines: Int? = nil, color: MacHooColorToken? = nil)

    /// Renders a monospaced code or token pill with built-in one-click copy handled natively by the host.
    case copyableCode(text: String, label: String? = nil, masked: Bool = false)

    // MARK: - Zero-IPC Lyrics, Localized Text & Motion Hints (v2.0)

    /// Renders word- or line-timed lyrics natively on the host render server using a clock anchor (zero per-frame IPC).
    case timedLyrics(
        lines: [MacHooTimedLyricLine],
        clockAnchorEpoch: Double,
        elapsedAtAnchor: Double,
        playbackRate: Double = 1.0,
        isPlaying: Bool = true,
        showRomanization: Bool = true,
        accent: MacHooColorToken? = nil
    )

    /// Wraps a subtree with a host-interpreted transition hint honored natively with Reduced Motion safety.
    case animated(hint: MacHooTransitionHint, child: MacHooViewNode)

    /// Renders locale-aware text resolved natively against the host's active BCP-47 locale.
    case localizedText(
        content: MacHooLocalizedText,
        style: MacHooFontStyle = .body,
        weight: MacHooFontWeight = .regular,
        color: MacHooColorToken? = nil,
        lineLimit: Int? = nil
    )

    // MARK: - Universal Styling, Hover Reveal, Media Surfaces & Rich Controls (v2.1)

    /// Wraps a child node with bounded sizing, opacity, continuous corners, background tint, border, and clipping.
    case styled(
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
        child: MacHooViewNode
    )

    /// Reveals `overlay` above `content` with an optional dark scrim on pointer hover using native render-server motion (zero IPC on hover).
    case hoverOverlay(
        scrimOpacity: Double = 0.4,
        transition: MacHooTransitionHint = .smooth,
        content: MacHooViewNode,
        overlay: MacHooViewNode
    )

    /// Renders square cover art with an optional opaque host `motionReference` for live animated artwork inside a clipped mask.
    case mediaArtwork(
        base64Data: String? = nil,
        motionReference: String? = nil,
        size: Double = 216,
        cornerRadius: Double = 12
    )

    /// Renders a host-driven scrubbable media timeline advancing on the host clock without per-second IPC frames.
    case mediaProgress(
        clockAnchorEpoch: Double,
        elapsedAtAnchor: Double,
        duration: Double,
        playbackRate: Double = 1.0,
        isPlaying: Bool = true,
        seekActionID: String? = nil,
        color: MacHooColorToken? = nil
    )

    /// Attaches a native macOS right-click context menu (`1...16` items) to a child subtree.
    case contextMenu(items: [MacHooMenuItem], child: MacHooViewNode)

    /// Presents an optional anchored detail when the user activates the child.
    case presentation(style: MacHooPresentation, child: MacHooViewNode, detail: MacHooViewNode? = nil)

    /// Renders a clickable native link restricted to safe URL schemes (`https`, `http`, `mailto`, `machoo`).
    case link(
        title: String,
        url: String,
        symbolName: String? = nil,
        color: MacHooColorToken? = nil
    )

    /// Renders a native color picker control bound to `key` and `actionID` returning `#RRGGBB` or `#RRGGBBAA`.
    case colorPicker(key: String, title: String, hexValue: String, actionID: String)

    /// Renders a native date or time picker control bound to `key` and `actionID` returning Unix epoch seconds.
    case datePicker(
        key: String,
        title: String,
        epochSeconds: Double,
        components: MacHooDatePickerComponents = .dateAndTime,
        actionID: String
    )

    /// Resolves a closed selector against a currently authorized host provider.
    case binding(spec: MacHooBinding, content: MacHooViewNode? = nil, alternate: MacHooViewNode? = nil)

    // MARK: - Fluent Modifiers

    /// Returns a copy wrapped with uniform padding on all four edges.
    ///
    /// - Parameter all: Inset in points applied to top, leading, bottom, and trailing edges.
    ///
    /// - Returns: A `.padded(top:leading:bottom:trailing:child:)` node wrapping `self`.
    public func padded(_ all: Double) -> MacHooViewNode {

        .padded(top: all, leading: all, bottom: all, trailing: all, child: self)

    }

    /// Returns a copy wrapped with explicit horizontal and vertical padding.
    ///
    /// - Parameters:
    ///   - horizontal: Inset in points applied to leading and trailing edges. Defaults to `0`.
    ///   - vertical: Inset in points applied to top and bottom edges. Defaults to `0`.
    ///
    /// - Returns: A `.padded(top:leading:bottom:trailing:child:)` node wrapping `self`.
    public func padded(horizontal: Double = 0, vertical: Double = 0) -> MacHooViewNode {

        .padded(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal, child: self)

    }

    /// Returns a copy assigned a stable `id` for partial patching and identity preservation.
    ///
    /// - Parameter id: Tree-wide unique identifier targeting this subtree in future patches.
    ///
    /// - Returns: A `.keyed(id:child:)` node wrapping `self`.
    public func keyed(_ id: String) -> MacHooViewNode {

        .keyed(id: id, child: self)

    }

    /// Returns a copy wrapped with a Reduced-Motion-safe native transition hint.
    ///
    /// - Parameter hint: Transition preset suggested to the host render server.
    ///
    /// - Returns: An `.animated(hint:child:)` node wrapping `self`.
    public func transition(_ hint: MacHooTransitionHint) -> MacHooViewNode {

        .animated(hint: hint, child: self)

    }

    /// Returns a copy wrapped with bounded frame constraints.
    ///
    /// - Parameters:
    ///   - minWidth: Optional minimum width in points (`0...1_200`).
    ///   - maxWidth: Optional maximum width in points (`0...1_200`).
    ///   - minHeight: Optional minimum height in points (`0...1_200`).
    ///   - maxHeight: Optional maximum height in points (`0...1_200`).
    ///
    /// - Returns: A `.styled(...)` node wrapping `self`.
    public func frame(
        minWidth: Double? = nil,
        maxWidth: Double? = nil,
        minHeight: Double? = nil,
        maxHeight: Double? = nil
    ) -> MacHooViewNode {

        .styled(
            minWidth: minWidth,
            maxWidth: maxWidth,
            minHeight: minHeight,
            maxHeight: maxHeight,
            child: self
        )

    }

    /// Returns a copy with opacity applied within `0...1`.
    ///
    /// - Parameter value: Opacity factor within `0...1`.
    ///
    /// - Returns: A `.styled(opacity:child:)` node wrapping `self`.
    public func opacity(_ value: Double) -> MacHooViewNode {

        .styled(opacity: value, child: self)

    }

    /// Returns a copy backed by a semantic color token and optional continuous corner radius.
    ///
    /// - Parameters:
    ///   - color: Background semantic color token.
    ///   - cornerRadius: Optional continuous corner radius in points (`0...256`).
    ///
    /// - Returns: A `.styled(cornerRadius:background:clipped:child:)` node wrapping `self`.
    public func background(_ color: MacHooColorToken, cornerRadius: Double? = nil) -> MacHooViewNode {

        .styled(cornerRadius: cornerRadius, background: color, clipped: cornerRadius != nil, child: self)

    }

    /// Returns a copy clipped to a continuous rounded rectangle.
    ///
    /// - Parameter cornerRadius: Continuous corner radius in points (`0...256`).
    ///
    /// - Returns: A `.styled(cornerRadius:clipped:child:)` node wrapping `self`.
    public func clipped(cornerRadius: Double = 12) -> MacHooViewNode {

        .styled(cornerRadius: cornerRadius, clipped: true, child: self)

    }

    /// Returns a copy that reveals `overlay` on pointer hover using native render-server motion.
    ///
    /// - Parameters:
    ///   - scrimOpacity: Dark scrim opacity within `0...0.85`; defaults to `0.4`.
    ///   - transition: Native transition hint; defaults to `.smooth`.
    ///   - overlay: Subtree revealed on hover.
    ///
    /// - Returns: A `.hoverOverlay(...)` node wrapping `self`.
    public func hoverOverlay(
        scrimOpacity: Double = 0.4,
        transition: MacHooTransitionHint = .smooth,
        overlay: MacHooViewNode
    ) -> MacHooViewNode {

        .hoverOverlay(scrimOpacity: scrimOpacity, transition: transition, content: self, overlay: overlay)

    }

    /// Returns a copy with a native macOS right-click context menu attached.
    ///
    /// - Parameter items: Ordered menu items (`1...16`).
    ///
    /// - Returns: A `.contextMenu(items:child:)` node wrapping `self`.
    public func contextMenu(_ items: [MacHooMenuItem]) -> MacHooViewNode {

        .contextMenu(items: items, child: self)

    }

    // MARK: - Validation

    /// Validates depth, total node count, numeric finiteness, semantic tokens, unique keyed IDs,
    /// and payload size bounds across the entire subtree.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` when any structural, numeric,
    ///   identifier, or size invariant is violated.
    public func validateTree() throws(MacHooUIValidationError) {

        _ = try validatedBindingRequirements()

    }

    /// Validates all branches in one pass and derives the union of required service grants.
    public func validatedBindingRequirements() throws(MacHooUIValidationError) -> MacHooBindingRequirements {

        var validation = Validation()
        try validateRecursive(depth: 1, validation: &validation)
        return validation.requirements

    }

    private struct Validation {

        var totalNodes = 0
        var keyedIDs = Set<String>()
        var requirements = MacHooBindingRequirements()

    }

    // MARK: - Private Helpers

    private func validateRecursive(
        depth: Int,
        validation: inout Validation
    ) throws(MacHooUIValidationError) {

        // Indirect enums heap-box every recursive node; capping depth and total count together stops
        // both skinny stack-overflow chains and wide allocation-bomb trees before SwiftUI touches them.
        guard depth <= MacHooUIValidationLimits.maxDepth else {

            throw .invalidPayload(
                reason: "MacHooViewNode depth exceeded maximum of \(MacHooUIValidationLimits.maxDepth)."
            )

        }

        validation.totalNodes += 1
        guard validation.totalNodes <= MacHooUIValidationLimits.maxNodes else {

            throw .invalidPayload(
                reason: "MacHooViewNode count exceeded maximum of \(MacHooUIValidationLimits.maxNodes)."
            )

        }

        switch self {

        case .binding(let spec, let content, let alternate):
            validation.totalNodes += try spec.validate(content: content, alternate: alternate)
            guard validation.totalNodes <= MacHooUIValidationLimits.maxNodes else {

                throw .invalidPayload(reason: "Bound rows exceed the shared node limit.")

            }
            validation.requirements.domains.insert(spec.domain)
            if spec.requiresMediaControl { validation.requirements.requiresMediaControl = true }
            try content?.validateRecursive(depth: depth + 1, validation: &validation)
            try alternate?.validateRecursive(depth: depth + 1, validation: &validation)

        case .vstack(let spacing, _, let children), .hstack(let spacing, _, let children):
            try Self.validateFinite(spacing, name: "spacing", range: 0...120)
            for child in children {

                try child.validateRecursive(depth: depth + 1, validation: &validation)

            }

        case .zstack(_, let children):
            for child in children {

                try child.validateRecursive(depth: depth + 1, validation: &validation)

            }

        case .glassCard(let cornerRadius, let padding, let accentHex, let child):
            try Self.validateFinite(cornerRadius, name: "cornerRadius", range: 0...64)
            try Self.validateFinite(padding, name: "padding", range: 0...64)
            try Self.validateOptionalHex(accentHex)
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .cameraKeepoutRow(let leading, let centerBelowCamera, let trailing):
            if let leading {

                try leading.validateRecursive(depth: depth + 1, validation: &validation)

            }
            if let centerBelowCamera {

                try centerBelowCamera.validateRecursive(depth: depth + 1, validation: &validation)

            }
            if let trailing {

                try trailing.validateRecursive(depth: depth + 1, validation: &validation)

            }

        case .scroll(_, let maxHeight, let child):
            if let maxHeight {

                try Self.validateFinite(maxHeight, name: "maxHeight", range: 24...1_200)

            }
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .text(let value, _, _, let colorHex, let lineLimit):
            guard value.count <= MacHooUIValidationLimits.maxTextLength else {

                throw .invalidPayload(reason: "Text node exceeded \(MacHooUIValidationLimits.maxTextLength) characters.")

            }
            try Self.validateOptionalHex(colorHex)
            if let lineLimit, lineLimit < 1 || lineLimit > 50 {

                throw .invalidPayload(reason: "Text lineLimit must be within 1...50.")

            }

        case .symbol(let name, let size, _, let colorHex):
            try Self.validateIdentifier(name, field: "symbol name")
            try Self.validateFinite(size, name: "symbol size", range: 6...128)
            try Self.validateOptionalHex(colorHex)

        case .badge(let text, let colorHex, let symbolName):
            guard !text.isEmpty, text.count <= 64 else {

                throw .invalidPayload(reason: "Badge text must be 1...64 characters.")

            }
            try Self.validateOptionalHex(colorHex)
            if let symbolName { try Self.validateIdentifier(symbolName, field: "badge symbolName") }

        case .progress(let value, let label, let colorHex, _):
            if let value { try Self.validateFinite(value, name: "progress", range: 0...1) }
            if let label, label.count > 128 {

                throw .invalidPayload(reason: "Progress label exceeded 128 characters.")

            }
            try Self.validateOptionalHex(colorHex)

        case .gauge(let value, let minVal, let maxVal, let label, let unit, let colorHex):
            try Self.validateNumericBounds(value: value, minVal: minVal, maxVal: maxVal, label: "Gauge")
            guard !label.isEmpty, label.count <= 128 else {

                throw .invalidPayload(reason: "Gauge label must be 1...128 characters.")

            }
            if let unit, unit.count > 32 {

                throw .invalidPayload(reason: "Gauge unit exceeded 32 characters.")

            }
            try Self.validateOptionalHex(colorHex)

        case .sparkline(let samples, let colorHex, let height):
            guard samples.count <= MacHooUIValidationLimits.maxSparklineSamples else {

                throw .invalidPayload(
                    reason: "Sparkline exceeded \(MacHooUIValidationLimits.maxSparklineSamples) samples."
                )

            }
            for sample in samples {

                guard sample.isFinite else {

                    throw .invalidPayload(reason: "Sparkline sample must be finite.")

                }

            }
            try Self.validateFinite(height, name: "sparkline height", range: 8...200)
            try Self.validateOptionalHex(colorHex)

        case .image(let base64Data, let width, let height, let cornerRadius):
            try Self.validateFinite(width, name: "image width", range: 8...512)
            try Self.validateFinite(height, name: "image height", range: 8...512)
            try Self.validateFinite(cornerRadius, name: "image cornerRadius", range: 0...256)
            // WARNING: Data(base64Encoded:) allocates the decoded buffer before we check maxImageBytes.
            // Upstream IPC framing must already enforce a hard message-size ceiling before decoding runs.
            guard let decoded = Data(base64Encoded: base64Data),
                  !decoded.isEmpty,
                  decoded.count <= MacHooUIValidationLimits.maxImageBytes
            else {

                throw .invalidPayload(
                    reason: "Image base64Data must decode to 1...\(MacHooUIValidationLimits.maxImageBytes) bytes."
                )

            }

        case .button(let id, let title, let symbolName, _, _):
            try Self.validateIdentifier(id, field: "button id")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "Button title must be 1...128 characters.")

            }
            if let symbolName { try Self.validateIdentifier(symbolName, field: "button symbolName") }

        case .toggle(let key, let title, _, let actionID):
            try Self.validateIdentifier(key, field: "toggle key")
            try Self.validateIdentifier(actionID, field: "toggle actionID")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "Toggle title must be 1...128 characters.")

            }

        case .slider(let key, let title, let value, let minVal, let maxVal, let step, let actionID):
            try Self.validateIdentifier(key, field: "slider key")
            try Self.validateIdentifier(actionID, field: "slider actionID")
            try Self.validateNumericBounds(value: value, minVal: minVal, maxVal: maxVal, label: "Slider")
            if let step {

                let span = maxVal - minVal
                // Reject subnormal/zero steps so SwiftUI's stepped slider never spins on 0-width increments.
                guard step.isFinite, step >= MacHooUIValidationLimits.minNumericSpan, step <= span else {

                    throw .invalidPayload(reason: "Slider step must be finite, positive, and <= range span.")

                }

            }
            if let title, title.count > 128 {

                throw .invalidPayload(reason: "Slider title exceeded 128 characters.")

            }

        case .picker(let key, let title, let options, let selectedID, let actionID):
            try Self.validateIdentifier(key, field: "picker key")
            try Self.validateIdentifier(actionID, field: "picker actionID")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "Picker title must be 1...128 characters.")

            }
            try Self.validatePickerOptions(options, selectedID: selectedID, controlName: "Picker")

        case .textField(let key, let placeholder, let value, let submitActionID):
            try Self.validateIdentifier(key, field: "textField key")
            try Self.validateIdentifier(submitActionID, field: "textField submitActionID")
            guard placeholder.count <= 128, value.count <= MacHooUIValidationLimits.maxTextLength else {

                throw .invalidPayload(reason: "TextField placeholder or value exceeded limits.")

            }

        case .dropZone(let id, let title, let subtitle, let acceptedTypes, let actionID):
            try Self.validateIdentifier(id, field: "dropZone id")
            try Self.validateIdentifier(actionID, field: "dropZone actionID")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "DropZone title must be 1...128 characters.")

            }
            if let subtitle, subtitle.count > 256 {

                throw .invalidPayload(reason: "DropZone subtitle exceeded 256 characters.")

            }
            guard acceptedTypes.count <= 32 else {

                throw .invalidPayload(reason: "DropZone acceptedTypes exceeded 32 entries.")

            }

        case .divider:
            break

        case .spacer(let minLength):
            if let minLength { try Self.validateFinite(minLength, name: "spacer minLength", range: 0...400) }

        case .padded(let top, let leading, let bottom, let trailing, let child):
            try Self.validateFinite(top, name: "padding top", range: 0...128)
            try Self.validateFinite(leading, name: "padding leading", range: 0...128)
            try Self.validateFinite(bottom, name: "padding bottom", range: 0...128)
            try Self.validateFinite(trailing, name: "padding trailing", range: 0...128)
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .keyed(let id, let child):
            try Self.validateIdentifier(id, field: "keyed node id")
            guard validation.keyedIDs.insert(id).inserted else {

                throw .invalidPayload(reason: "Duplicate keyed node id '\(id)' in tree.")

            }
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .liveTimer(let referenceEpochSeconds, _, _, _, let color):
            // Bound to 2000-01-01...2200-01-01 UTC: prevents Date formatter overflow and catches the
            // inevitable plugin passing JS milliseconds (1.7e12) instead of Unix seconds.
            try Self.validateFinite(
                referenceEpochSeconds,
                name: "liveTimer referenceEpochSeconds",
                range: 946_684_800...7_258_118_400
            )
            try color?.validate()

        case .waveform(let levels, let color, let height):
            guard !levels.isEmpty, levels.count <= MacHooUIValidationLimits.maxWaveformBars else {

                throw .invalidPayload(
                    reason: "Waveform levels must contain 1...\(MacHooUIValidationLimits.maxWaveformBars) bars."
                )

            }
            for level in levels {

                try Self.validateFinite(level, name: "waveform level", range: 0...1)

            }
            try Self.validateFinite(height, name: "waveform height", range: 8...120)
            try color?.validate()

        case .activityRings(let rings, let size, let lineWidth):
            guard !rings.isEmpty, rings.count <= MacHooUIValidationLimits.maxActivityRings else {

                throw .invalidPayload(
                    reason: "ActivityRings must contain 1...\(MacHooUIValidationLimits.maxActivityRings) rings."
                )

            }
            try Self.validateFinite(size, name: "activityRings size", range: 16...160)
            try Self.validateFinite(lineWidth, name: "activityRings lineWidth", range: 2...16)
            for ring in rings {

                try Self.validateFinite(ring.value, name: "ring value", range: 0...1)
                try ring.color.validate()
                if let label = ring.label, label.count > 64 {

                    throw .invalidPayload(reason: "Ring label exceeded 64 characters.")

                }

            }

        case .appIcon(let bundleID, let size, let cornerRadius):
            try Self.validateBundleIdentifier(bundleID)
            try Self.validateFinite(size, name: "appIcon size", range: 12...96)
            try Self.validateFinite(cornerRadius, name: "appIcon cornerRadius", range: 0...48)

        case .filePreview(let path, let size, let cornerRadius):
            // SAFETY: Lexical traversal checks only block cheap path-injection bugs (NUL bytes, "..").
            // Symlinks still bypass lexical checks, so the host enforces leased-path scoping on open.
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed.hasPrefix("/"),
                  trimmed.count <= 1_024,
                  !trimmed.contains("\0"),
                  !trimmed.split(separator: "/").contains("..")
            else {

                throw .invalidPayload(reason: "filePreview path must be an absolute path without traversal segments.")

            }
            try Self.validateFinite(size, name: "filePreview size", range: 16...128)
            try Self.validateFinite(cornerRadius, name: "filePreview cornerRadius", range: 0...48)

        case .grid(let columns, let spacing, let children):
            guard columns >= 1, columns <= MacHooUIValidationLimits.maxGridColumns else {

                throw .invalidPayload(
                    reason: "Grid columns must be within 1...\(MacHooUIValidationLimits.maxGridColumns)."
                )

            }
            try Self.validateFinite(spacing, name: "grid spacing", range: 0...64)
            for child in children {

                try child.validateRecursive(depth: depth + 1, validation: &validation)

            }

        case .segmented(let key, let options, let selectedID, let actionID):
            try Self.validateIdentifier(key, field: "segmented key")
            try Self.validateIdentifier(actionID, field: "segmented actionID")
            try Self.validatePickerOptions(options, selectedID: selectedID, controlName: "Segmented")

        case .disclosure(let id, let title, let symbolName, _, let actionID, let child):
            try Self.validateIdentifier(id, field: "disclosure id")
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "Disclosure title must be 1...128 characters.")

            }
            if let symbolName { try Self.validateIdentifier(symbolName, field: "disclosure symbolName") }
            if let actionID { try Self.validateIdentifier(actionID, field: "disclosure actionID") }
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .secureField(let key, let placeholder, let submitActionID):
            try Self.validateIdentifier(key, field: "secureField key")
            try Self.validateIdentifier(submitActionID, field: "secureField submitActionID")
            guard placeholder.count <= 128 else {

                throw .invalidPayload(reason: "SecureField placeholder exceeded 128 characters.")

            }

        case .textArea(let key, let placeholder, let value, let maxHeight, let submitActionID):
            try Self.validateIdentifier(key, field: "textArea key")
            try Self.validateIdentifier(submitActionID, field: "textArea submitActionID")
            // Multi-line inputs borrow the Markdown ceiling (2 KiB) rather than single-line maxTextLength.
            guard placeholder.count <= 128, value.count <= MacHooUIValidationLimits.maxMarkdownLength else {

                throw .invalidPayload(reason: "TextArea placeholder or value exceeded limits.")

            }
            try Self.validateFinite(maxHeight, name: "textArea maxHeight", range: 40...360)

        case .stepper(let key, let title, let value, let minVal, let maxVal, let step, let unit, let actionID):
            try Self.validateIdentifier(key, field: "stepper key")
            try Self.validateIdentifier(actionID, field: "stepper actionID")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "Stepper title must be 1...128 characters.")

            }
            try Self.validateNumericBounds(value: value, minVal: minVal, maxVal: maxVal, label: "Stepper")
            let span = maxVal - minVal
            guard step.isFinite, step >= MacHooUIValidationLimits.minNumericSpan, step <= span else {

                throw .invalidPayload(reason: "Stepper step must be finite, positive, and <= range span.")

            }
            if let unit, unit.count > 24 {

                throw .invalidPayload(reason: "Stepper unit exceeded 24 characters.")

            }

        case .markdown(let text, let maxLines, let color):
            guard text.count <= MacHooUIValidationLimits.maxMarkdownLength else {

                throw .invalidPayload(
                    reason: "Markdown text exceeded \(MacHooUIValidationLimits.maxMarkdownLength) characters."
                )

            }
            if let maxLines, maxLines < 1 || maxLines > 100 {

                throw .invalidPayload(reason: "Markdown maxLines must be within 1...100.")

            }
            try color?.validate()

        case .copyableCode(let text, let label, _):
            guard !text.isEmpty, text.count <= 512 else {

                throw .invalidPayload(reason: "CopyableCode text must be 1...512 characters.")

            }
            if let label, label.count > 64 {

                throw .invalidPayload(reason: "CopyableCode label exceeded 64 characters.")

            }

        case .timedLyrics(let lines, let anchorEpoch, let elapsedAtAnchor, let playbackRate, _, _, let accent):
            guard lines.count <= MacHooUIValidationLimits.maxLyricLines else {

                throw .invalidPayload(
                    reason: "TimedLyrics exceeded maximum of \(MacHooUIValidationLimits.maxLyricLines) lines."
                )

            }
            guard anchorEpoch.isFinite, elapsedAtAnchor.isFinite, elapsedAtAnchor >= 0,
                  playbackRate.isFinite, playbackRate >= 0, playbackRate <= 4.0
            else {

                throw .invalidPayload(reason: "TimedLyrics clock anchor, elapsed, or playbackRate is out of bounds.")

            }
            try accent?.validate()
            var seenLineIDs = Set<String>()
            for line in lines {

                try Self.validateIdentifier(line.id, field: "timedLyrics line id")
                guard seenLineIDs.insert(line.id).inserted else {

                    throw .invalidPayload(reason: "Duplicate timedLyrics line id '\(line.id)'.")

                }
                guard line.startSeconds.isFinite, line.endSeconds.isFinite,
                      line.startSeconds >= 0, line.endSeconds >= line.startSeconds,
                      line.text.count <= 512,
                      (line.romanization?.count ?? 0) <= 512,
                      line.words.count <= MacHooUIValidationLimits.maxWordsPerLyricLine,
                      line.romanizationWords.count <= MacHooUIValidationLimits.maxWordsPerLyricLine
                else {

                    throw .invalidPayload(reason: "Invalid timedLyrics line '\(line.id)' bounds or timing.")

                }
                for word in line.words + line.romanizationWords {

                    guard word.startSeconds.isFinite, word.endSeconds.isFinite,
                          word.startSeconds >= 0, word.endSeconds >= word.startSeconds,
                          word.text.count <= 128
                    else {

                        throw .invalidPayload(reason: "Invalid timedLyrics word span inside line '\(line.id)'.")

                    }

                }

            }

        case .animated(_, let child):
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .localizedText(let content, _, _, let color, let lineLimit):
            try content.validate(maxLength: MacHooUIValidationLimits.maxTextLength)
            try color?.validate()
            if let lineLimit, lineLimit < 1 || lineLimit > 20 {

                throw .invalidPayload(reason: "LocalizedText lineLimit must be within 1...20.")

            }

        case .styled(
            let minWidth, let maxWidth, let minHeight, let maxHeight,
            let opacity, let cornerRadius, let background, let border,
            let borderWidth, _, let child
        ):
            if let minWidth { try Self.validateFinite(minWidth, name: "styled minWidth", range: 0...1_200) }
            if let maxWidth { try Self.validateFinite(maxWidth, name: "styled maxWidth", range: 0...1_200) }
            if let minWidth, let maxWidth, minWidth > maxWidth {

                throw .invalidPayload(reason: "styled minWidth must not exceed maxWidth.")

            }
            if let minHeight { try Self.validateFinite(minHeight, name: "styled minHeight", range: 0...1_200) }
            if let maxHeight { try Self.validateFinite(maxHeight, name: "styled maxHeight", range: 0...1_200) }
            if let minHeight, let maxHeight, minHeight > maxHeight {

                throw .invalidPayload(reason: "styled minHeight must not exceed maxHeight.")

            }
            try Self.validateFinite(opacity, name: "styled opacity", range: 0...1)
            if let cornerRadius { try Self.validateFinite(cornerRadius, name: "styled cornerRadius", range: 0...256) }
            try background?.validate()
            try border?.validate()
            try Self.validateFinite(borderWidth, name: "styled borderWidth", range: 0...12)
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .hoverOverlay(let scrimOpacity, _, let content, let overlay):
            try Self.validateFinite(scrimOpacity, name: "hoverOverlay scrimOpacity", range: 0...0.85)
            try content.validateRecursive(depth: depth + 1, validation: &validation)
            try overlay.validateRecursive(depth: depth + 1, validation: &validation)

        case .mediaArtwork(let base64Data, let motionReference, let size, let cornerRadius):
            try Self.validateFinite(size, name: "mediaArtwork size", range: 16...600)
            try Self.validateFinite(cornerRadius, name: "mediaArtwork cornerRadius", range: 0...256)
            if let base64Data, !base64Data.isEmpty {

                guard let decoded = Data(base64Encoded: base64Data),
                      !decoded.isEmpty,
                      decoded.count <= MacHooUIValidationLimits.maxImageBytes
                else {

                    throw .invalidPayload(
                        reason: "mediaArtwork base64Data must decode to 1...\(MacHooUIValidationLimits.maxImageBytes) bytes."
                    )

                }

            }
            if let motionReference {

                guard motionReference.count <= 1_024,
                      !motionReference.contains("\0"),
                      !motionReference.contains("\n"),
                      !motionReference.contains("\r")
                else {

                    throw .invalidPayload(reason: "mediaArtwork motionReference must be <= 1024 single-line characters.")

                }

            }

        case .mediaProgress(
            let clockAnchorEpoch, let elapsedAtAnchor, let duration,
            let playbackRate, _, let seekActionID, let color
        ):
            guard clockAnchorEpoch.isFinite, elapsedAtAnchor.isFinite, elapsedAtAnchor >= 0,
                  duration.isFinite, duration >= 0, duration <= 86_400,
                  playbackRate.isFinite, playbackRate >= 0, playbackRate <= 4.0
            else {

                throw .invalidPayload(reason: "mediaProgress timing parameters are out of bounds.")

            }
            if let seekActionID { try Self.validateIdentifier(seekActionID, field: "mediaProgress seekActionID") }
            try color?.validate()

        case .presentation(let style, let child, let detail):
            guard (style.dialog != nil) == (detail != nil), (1...2).contains(style.lyricLines ?? 1) else {

                throw .invalidPayload(reason: "Pair dialog and detail. Compact lyrics show one or two lines.")

            }
            for id in style.actionIDs { try Self.validateIdentifier(id, field: "presentation actionID") }
            if let data = style.backdropData {

                guard let bytes = Data(base64Encoded: data), !bytes.isEmpty, bytes.count <= 65_536 else {

                    throw .invalidPayload(reason: "Backdrop requires up to 64 KiB of image data.")

                }

            }
            try child.validateRecursive(depth: depth + 1, validation: &validation)
            try detail?.validateRecursive(depth: depth + 1, validation: &validation)

        case .contextMenu(let items, let child):
            guard !items.isEmpty, items.count <= MacHooUIValidationLimits.maxContextMenuItems else {

                throw .invalidPayload(
                    reason: "contextMenu requires 1...\(MacHooUIValidationLimits.maxContextMenuItems) items."
                )

            }
            var seenMenuIDs = Set<String>()
            for item in items {

                try Self.validateIdentifier(item.id, field: "contextMenu item id")
                try Self.validateIdentifier(item.actionID, field: "contextMenu item actionID")
                guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      item.title.count <= 128
                else {

                    throw .invalidPayload(reason: "contextMenu item title must be 1...128 characters.")

                }
                if let symbol = item.symbolName { try Self.validateIdentifier(symbol, field: "contextMenu symbolName") }
                guard seenMenuIDs.insert(item.id).inserted else {

                    throw .invalidPayload(reason: "Duplicate contextMenu item id '\(item.id)'.")

                }

            }
            try child.validateRecursive(depth: depth + 1, validation: &validation)

        case .link(let title, let url, let symbolName, let color):
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "Link title must be 1...128 characters.")

            }
            try Self.validateSafeExternalURL(url)
            if let symbolName { try Self.validateIdentifier(symbolName, field: "link symbolName") }
            try color?.validate()

        case .colorPicker(let key, let title, let hexValue, let actionID):
            try Self.validateIdentifier(key, field: "colorPicker key")
            try Self.validateIdentifier(actionID, field: "colorPicker actionID")
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "ColorPicker title must be 1...128 characters.")

            }
            try Self.validateHexColor(hexValue)

        case .datePicker(let key, let title, let epochSeconds, _, let actionID):
            try Self.validateIdentifier(key, field: "datePicker key")
            try Self.validateIdentifier(actionID, field: "datePicker actionID")
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 128 else {

                throw .invalidPayload(reason: "DatePicker title must be 1...128 characters.")

            }
            try Self.validateFinite(
                epochSeconds,
                name: "datePicker epochSeconds",
                range: 0...7_258_118_400
            )

        }

    }

    // MARK: - Internal Validators

    /// Validates that a floating-point value is finite and lies within `range`.
    ///
    /// - Parameters:
    ///   - value: Candidate numeric value.
    ///   - name: Field name reported in the thrown validation error.
    ///   - range: Inclusive permitted interval.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if `value` is `NaN`, infinite, or out of range.
    static func validateFinite(
        _ value: Double,
        name: String,
        range: ClosedRange<Double>
    ) throws(MacHooUIValidationError) {

        guard value.isFinite, range.contains(value) else {

            throw .invalidPayload(
                reason: "\(name) must be finite and within \(range.lowerBound)...\(range.upperBound)."
            )

        }

    }

    /// Validates finite control values and strictly ordered `[minVal, maxVal]` numeric bounds.
    ///
    /// - Parameters:
    ///   - value: Current finite reading (intentionally not rejected when transiently outside `[minVal, maxVal]`).
    ///   - minVal: Lower bound within `MacHooUIValidationLimits.minNumericValue...MacHooUIValidationLimits.maxNumericValue`.
    ///   - maxVal: Upper bound strictly exceeding `minVal` by at least `MacHooUIValidationLimits.minNumericSpan`.
    ///   - label: Control name reported in the thrown validation error.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if any bound is non-finite, inverted, or degenerate.
    static func validateNumericBounds(
        value: Double,
        minVal: Double,
        maxVal: Double,
        label: String
    ) throws(MacHooUIValidationError) {

        // `value` only needs to be finite—host widgets clamp transient out-of-range telemetry instead
        // of nuking the whole surface. Checking `(maxVal - minVal).isFinite` guards against IEEE 754
        // overflow if limits ever widen past 1e9, and minNumericSpan stops division-by-near-zero ticks.
        guard value.isFinite,
              minVal.isFinite,
              maxVal.isFinite,
              minVal >= MacHooUIValidationLimits.minNumericValue,
              maxVal <= MacHooUIValidationLimits.maxNumericValue,
              maxVal > minVal,
              (maxVal - minVal).isFinite,
              (maxVal - minVal) >= MacHooUIValidationLimits.minNumericSpan
        else {

            throw .invalidPayload(reason: "\(label) requires finite bounds with max > min.")

        }

    }

    /// Validates picker or segmented control options for bounded count, unique identifiers, and a valid selection.
    ///
    /// - Parameters:
    ///   - options: Candidate option entries.
    ///   - selectedID: Currently selected option identifier that must exist in `options`.
    ///   - controlName: Control display name used in validation errors.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if options are empty, duplicated, oversized,
    ///   or `selectedID` does not match any entry.
    static func validatePickerOptions(
        _ options: [MacHooPickerOption],
        selectedID: String,
        controlName: String
    ) throws(MacHooUIValidationError) {

        guard !options.isEmpty, options.count <= MacHooUIValidationLimits.maxPickerOptions else {

            throw .invalidPayload(
                reason: "\(controlName) options must contain 1...\(MacHooUIValidationLimits.maxPickerOptions) entries."
            )

        }
        var seenIDs = Set<String>()
        for option in options {

            try validateIdentifier(option.id, field: "\(controlName) option id")
            guard !option.label.isEmpty, option.label.count <= 128 else {

                throw .invalidPayload(reason: "\(controlName) option label must be 1...128 characters.")

            }
            guard seenIDs.insert(option.id).inserted else {

                throw .invalidPayload(reason: "Duplicate \(controlName) option id '\(option.id)'.")

            }

        }
        guard seenIDs.contains(selectedID) else {

            throw .invalidPayload(reason: "\(controlName) selectedID '\(selectedID)' does not match any option.")

        }

    }

    /// Validates that an identifier is non-empty, single-line, NUL-free, and within `MacHooUIValidationLimits.maxIdentifierLength`.
    ///
    /// - Parameters:
    ///   - value: Candidate identifier string.
    ///   - field: Field name reported in the thrown validation error.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if `value` is blank, oversized, or contains control delimiters.
    static func validateIdentifier(_ value: String, field: String) throws(MacHooUIValidationError) {

        // SAFETY: Reject NUL, LF, and CR so crafted IDs cannot truncate C-API bridges or forge extra
        // lines into structured IPC logs.
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= MacHooUIValidationLimits.maxIdentifierLength,
              !value.contains("\0"),
              !value.contains("\n"),
              !value.contains("\r")
        else {

            throw .invalidPayload(reason: "\(field) must be a non-empty single-line identifier.")

        }

    }

    /// Validates that a macOS bundle identifier is dot-separated ASCII alphanumeric text with hyphens or underscores.
    ///
    /// - Parameter bundleID: Candidate reverse-DNS application bundle identifier.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if `bundleID` is malformed or contains non-ASCII scalars.
    public static func validateBundleIdentifier(_ bundleID: String) throws(MacHooUIValidationError) {

        // Raw ASCII scalar bounds instead of Character.isLetter: Swift's Unicode-aware checks gladly
        // accept Cyrillic homoglyphs and fullwidth characters that spoof real bundle IDs or choke LaunchServices.
        guard !bundleID.isEmpty,
              bundleID.count <= 128,
              bundleID.contains("."),
              !bundleID.hasPrefix("."),
              !bundleID.hasSuffix("."),
              !bundleID.contains(".."),
              bundleID.unicodeScalars.allSatisfy({ scalar in
                  let v = scalar.value
                  return (v >= 97 && v <= 122) || (v >= 65 && v <= 90) || (v >= 48 && v <= 57)
                      || v == 46 || v == 45 || v == 95
              })
        else {

            throw .invalidPayload(reason: "Invalid appIcon bundleID '\(bundleID)'.")

        }

    }

    /// Validates an optional hexadecimal color string when non-`nil`.
    ///
    /// - Parameter hex: Optional 6- or 8-digit hex string with or without a leading `"#"`.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if a non-`nil` value is not valid RGB or RGBA hex.
    static func validateOptionalHex(_ hex: String?) throws(MacHooUIValidationError) {

        guard let hex else { return }
        try validateHexColor(hex)

    }

    /// Validates a safe external or deep-link URL string restricted to explicit benign schemes.
    ///
    /// - Parameter raw: Candidate URL string.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if the URL is empty, oversized,
    ///   contains control characters, or uses a disallowed scheme such as `file:` or `javascript:`.
    public static func validateSafeExternalURL(_ raw: String) throws(MacHooUIValidationError) {

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 1_024,
              !trimmed.contains("\0"),
              !trimmed.contains("\n"),
              !trimmed.contains("\r"),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["https", "http", "mailto", "machoo"].contains(scheme)
        else {

            throw .invalidPayload(reason: "URL must use https, http, mailto, or machoo scheme and be <= 1024 chars.")

        }
        if (scheme == "https" || scheme == "http"), (url.host?.isEmpty ?? true) {

            throw .invalidPayload(reason: "HTTP/HTTPS URL must include a non-empty host.")

        }

    }

    /// Validates a 6-digit RGB or 8-digit RGBA hexadecimal color literal, with or without a leading `"#"`.
    ///
    /// - Parameter hex: Candidate hexadecimal color string.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if `hex` is not 6 or 8 hexadecimal digits.
    static func validateHexColor(_ hex: String) throws(MacHooUIValidationError) {

        // Strictly 6 (RRGGBB) or 8 (RRGGBBAA) digits—no 3- or 4-char CSS shorthand so every host
        // decoder parses exact channel nibbles without inventing expansion rules.
        let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard stripped.count == 6 || stripped.count == 8,
              stripped.allSatisfy({ $0.isHexDigit })
        else {

            throw .invalidPayload(reason: "Invalid hex color '\(hex)'.")

        }

    }

}
