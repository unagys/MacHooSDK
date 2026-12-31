import Foundation

/// Strict structural bounds enforced on remote declarative `MacHooViewNode` trees
/// to keep host rendering lightweight, deterministic, and resistant to malformed payloads.
public enum MacHooUIValidationLimits {

    public static let maxDepth            = 12
    public static let maxNodes            = 128
    public static let maxTextLength       = 1_024
    public static let maxIdentifierLength = 128
    public static let maxImageBytes       = 262_144
    public static let maxSparklineSamples = 64
    public static let maxPickerOptions    = 32

}

/// Semantic typography styles mapped directly to native macOS system fonts by the host.
public enum MacHooFontStyle: String, CaseIterable, Sendable, Hashable, Codable {

    case title
    case headline
    case subheadline
    case body
    case caption
    case monospaced
    case monospacedDigit

}

/// Font weights permitted in remote declarative views (capped at `.semibold` to preserve native visual hierarchy).
public enum MacHooFontWeight: String, CaseIterable, Sendable, Hashable, Codable {

    case regular
    case medium
    case semibold

}

/// Stack alignment modes for `vstack`, `hstack`, and `zstack` containers.
public enum MacHooStackAlignment: String, CaseIterable, Sendable, Hashable, Codable {

    case leading
    case center
    case trailing
    case top
    case bottom

}

/// Scroll direction for scrollable remote containers.
public enum MacHooAxis: String, CaseIterable, Sendable, Hashable, Codable {

    case horizontal
    case vertical

}

/// Semantic role for interactive remote buttons.
public enum MacHooActionRole: String, CaseIterable, Sendable, Hashable, Codable {

    case standard
    case primary
    case destructive

}

/// Option item displayed inside a declarative `picker` control.
public struct MacHooPickerOption: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let label: String

    public init(id: String, label: String) {

        self.id    = id
        self.label = label

    }

}

/// Declarative, serializable native UI AST rendered by the host using native glass, typography,
/// and Dynamic Island camera-cutout geometry without loading plugin code into the host process.
public indirect enum MacHooViewNode: Sendable, Hashable, Codable {

    case vstack(spacing: Double = 8, alignment: MacHooStackAlignment = .leading, children: [MacHooViewNode])
    case hstack(spacing: Double = 8, alignment: MacHooStackAlignment = .center, children: [MacHooViewNode])
    case zstack(alignment: MacHooStackAlignment = .center, children: [MacHooViewNode])
    case glassCard(cornerRadius: Double = 16, padding: Double = 12, accentHex: String? = nil, child: MacHooViewNode)
    case cameraKeepoutRow(
        leading: MacHooViewNode? = nil,
        centerBelowCamera: MacHooViewNode? = nil,
        trailing: MacHooViewNode? = nil
    )
    case scroll(axis: MacHooAxis = .vertical, maxHeight: Double? = nil, child: MacHooViewNode)
    case text(
        value: String,
        style: MacHooFontStyle = .body,
        weight: MacHooFontWeight = .regular,
        colorHex: String? = nil,
        lineLimit: Int? = nil
    )
    case symbol(name: String, size: Double = 16, weight: MacHooFontWeight = .medium, colorHex: String? = nil)
    case badge(text: String, colorHex: String? = nil, symbolName: String? = nil)
    case progress(value: Double? = nil, label: String? = nil, colorHex: String? = nil, circular: Bool = false)
    case gauge(value: Double, min: Double = 0, max: Double = 1, label: String, unit: String? = nil, colorHex: String? = nil)
    case sparkline(samples: [Double], colorHex: String? = nil, height: Double = 28)
    case image(base64Data: String, width: Double, height: Double, cornerRadius: Double = 8)
    case button(
        id: String,
        title: String,
        symbolName: String? = nil,
        role: MacHooActionRole = .standard,
        parameters: [String: String] = [:]
    )
    case toggle(key: String, title: String, isOn: Bool, actionID: String)
    case slider(key: String, title: String? = nil, value: Double, min: Double, max: Double, step: Double? = nil, actionID: String)
    case picker(key: String, title: String, options: [MacHooPickerOption], selectedID: String, actionID: String)
    case textField(key: String, placeholder: String, value: String, submitActionID: String)
    case dropZone(id: String, title: String, subtitle: String? = nil, acceptedTypes: [String] = [], actionID: String)
    case divider
    case spacer(minLength: Double? = nil)
    case padded(top: Double, leading: Double, bottom: Double, trailing: Double, child: MacHooViewNode)

    /// Returns a padded copy of this node.
    public func padded(_ all: Double) -> MacHooViewNode {

        .padded(top: all, leading: all, bottom: all, trailing: all, child: self)

    }

    /// Returns a copy with explicit horizontal and vertical padding.
    public func padded(horizontal: Double = 0, vertical: Double = 0) -> MacHooViewNode {

        .padded(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal, child: self)

    }

    /// Validates depth, total node count, numeric finiteness, color hex strings, and payload size bounds.
    public func validate() throws(MacHooError) {

        var totalNodes = 0
        try validateRecursive(depth: 1, totalNodes: &totalNodes)

    }

    private func validateRecursive(depth: Int, totalNodes: inout Int) throws(MacHooError) {

        guard depth <= MacHooUIValidationLimits.maxDepth else {

            throw .invalidWirePayload(
                reason: "MacHooViewNode depth exceeded maximum of \(MacHooUIValidationLimits.maxDepth)."
            )

        }

        totalNodes += 1
        guard totalNodes <= MacHooUIValidationLimits.maxNodes else {

            throw .invalidWirePayload(
                reason: "MacHooViewNode count exceeded maximum of \(MacHooUIValidationLimits.maxNodes)."
            )

        }

        switch self {
        case .vstack(let spacing, _, let children), .hstack(let spacing, _, let children):
            try Self.validateFinite(spacing, name: "spacing", range: 0...120)
            for child in children {

                try child.validateRecursive(depth: depth + 1, totalNodes: &totalNodes)

            }

        case .zstack(_, let children):
            for child in children {

                try child.validateRecursive(depth: depth + 1, totalNodes: &totalNodes)

            }

        case .glassCard(let cornerRadius, let padding, let accentHex, let child):
            try Self.validateFinite(cornerRadius, name: "cornerRadius", range: 0...64)
            try Self.validateFinite(padding, name: "padding", range: 0...64)
            try Self.validateOptionalHex(accentHex)
            try child.validateRecursive(depth: depth + 1, totalNodes: &totalNodes)

        case .cameraKeepoutRow(let leading, let centerBelowCamera, let trailing):
            if let leading { try leading.validateRecursive(depth: depth + 1, totalNodes: &totalNodes) }
            if let centerBelowCamera { try centerBelowCamera.validateRecursive(depth: depth + 1, totalNodes: &totalNodes) }
            if let trailing { try trailing.validateRecursive(depth: depth + 1, totalNodes: &totalNodes) }

        case .scroll(_, let maxHeight, let child):
            if let maxHeight { try Self.validateFinite(maxHeight, name: "maxHeight", range: 24...1_200) }
            try child.validateRecursive(depth: depth + 1, totalNodes: &totalNodes)

        case .text(let value, _, _, let colorHex, let lineLimit):
            guard value.count <= MacHooUIValidationLimits.maxTextLength else {

                throw .invalidWirePayload(reason: "Text node exceeded \(MacHooUIValidationLimits.maxTextLength) characters.")

            }
            try Self.validateOptionalHex(colorHex)
            if let lineLimit, lineLimit < 1 || lineLimit > 50 {

                throw .invalidWirePayload(reason: "Text lineLimit must be within 1...50.")

            }

        case .symbol(let name, let size, _, let colorHex):
            try Self.validateIdentifier(name, field: "symbol name")
            try Self.validateFinite(size, name: "symbol size", range: 6...128)
            try Self.validateOptionalHex(colorHex)

        case .badge(let text, let colorHex, let symbolName):
            guard !text.isEmpty, text.count <= 64 else {

                throw .invalidWirePayload(reason: "Badge text must be 1...64 characters.")

            }
            try Self.validateOptionalHex(colorHex)
            if let symbolName { try Self.validateIdentifier(symbolName, field: "badge symbolName") }

        case .progress(let value, let label, let colorHex, _):
            if let value { try Self.validateFinite(value, name: "progress", range: 0...1) }
            if let label, label.count > 128 {

                throw .invalidWirePayload(reason: "Progress label exceeded 128 characters.")

            }
            try Self.validateOptionalHex(colorHex)

        case .gauge(let value, let minVal, let maxVal, let label, let unit, let colorHex):
            guard value.isFinite, minVal.isFinite, maxVal.isFinite, maxVal > minVal else {

                throw .invalidWirePayload(reason: "Gauge requires finite bounds with max > min.")

            }
            guard !label.isEmpty, label.count <= 128 else {

                throw .invalidWirePayload(reason: "Gauge label must be 1...128 characters.")

            }
            if let unit, unit.count > 32 {

                throw .invalidWirePayload(reason: "Gauge unit exceeded 32 characters.")

            }
            try Self.validateOptionalHex(colorHex)

        case .sparkline(let samples, let colorHex, let height):
            guard samples.count <= MacHooUIValidationLimits.maxSparklineSamples else {

                throw .invalidWirePayload(
                    reason: "Sparkline exceeded \(MacHooUIValidationLimits.maxSparklineSamples) samples."
                )

            }
            for sample in samples {

                guard sample.isFinite else {

                    throw .invalidWirePayload(reason: "Sparkline sample must be finite.")

                }

            }
            try Self.validateFinite(height, name: "sparkline height", range: 8...200)
            try Self.validateOptionalHex(colorHex)

        case .image(let base64Data, let width, let height, let cornerRadius):
            try Self.validateFinite(width, name: "image width", range: 8...512)
            try Self.validateFinite(height, name: "image height", range: 8...512)
            try Self.validateFinite(cornerRadius, name: "image cornerRadius", range: 0...256)
            guard let decoded = Data(base64Encoded: base64Data),
                  !decoded.isEmpty,
                  decoded.count <= MacHooUIValidationLimits.maxImageBytes
            else {

                throw .invalidWirePayload(
                    reason: "Image base64Data must decode to 1...\(MacHooUIValidationLimits.maxImageBytes) bytes."
                )

            }

        case .button(let id, let title, let symbolName, _, _):
            try Self.validateIdentifier(id, field: "button id")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidWirePayload(reason: "Button title must be 1...128 characters.")

            }
            if let symbolName { try Self.validateIdentifier(symbolName, field: "button symbolName") }

        case .toggle(let key, let title, _, let actionID):
            try Self.validateIdentifier(key, field: "toggle key")
            try Self.validateIdentifier(actionID, field: "toggle actionID")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidWirePayload(reason: "Toggle title must be 1...128 characters.")

            }

        case .slider(let key, let title, let value, let minVal, let maxVal, let step, let actionID):
            try Self.validateIdentifier(key, field: "slider key")
            try Self.validateIdentifier(actionID, field: "slider actionID")
            guard value.isFinite, minVal.isFinite, maxVal.isFinite, maxVal > minVal else {

                throw .invalidWirePayload(reason: "Slider requires finite bounds with max > min.")

            }
            if let step, (!step.isFinite || step <= 0) {

                throw .invalidWirePayload(reason: "Slider step must be finite and positive.")

            }
            if let title, title.count > 128 {

                throw .invalidWirePayload(reason: "Slider title exceeded 128 characters.")

            }

        case .picker(let key, let title, let options, let selectedID, let actionID):
            try Self.validateIdentifier(key, field: "picker key")
            try Self.validateIdentifier(actionID, field: "picker actionID")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidWirePayload(reason: "Picker title must be 1...128 characters.")

            }
            guard !options.isEmpty, options.count <= MacHooUIValidationLimits.maxPickerOptions else {

                throw .invalidWirePayload(
                    reason: "Picker options must contain 1...\(MacHooUIValidationLimits.maxPickerOptions) entries."
                )

            }
            var seenIDs = Set<String>()
            for option in options {

                try Self.validateIdentifier(option.id, field: "picker option id")
                guard seenIDs.insert(option.id).inserted else {

                    throw .invalidWirePayload(reason: "Duplicate picker option id '\(option.id)'.")

                }

            }
            guard seenIDs.contains(selectedID) else {

                throw .invalidWirePayload(reason: "Picker selectedID '\(selectedID)' does not match any option.")

            }

        case .textField(let key, let placeholder, let value, let submitActionID):
            try Self.validateIdentifier(key, field: "textField key")
            try Self.validateIdentifier(submitActionID, field: "textField submitActionID")
            guard placeholder.count <= 128, value.count <= MacHooUIValidationLimits.maxTextLength else {

                throw .invalidWirePayload(reason: "TextField placeholder or value exceeded limits.")

            }

        case .dropZone(let id, let title, let subtitle, let acceptedTypes, let actionID):
            try Self.validateIdentifier(id, field: "dropZone id")
            try Self.validateIdentifier(actionID, field: "dropZone actionID")
            guard !title.isEmpty, title.count <= 128 else {

                throw .invalidWirePayload(reason: "DropZone title must be 1...128 characters.")

            }
            if let subtitle, subtitle.count > 256 {

                throw .invalidWirePayload(reason: "DropZone subtitle exceeded 256 characters.")

            }
            guard acceptedTypes.count <= 32 else {

                throw .invalidWirePayload(reason: "DropZone acceptedTypes exceeded 32 entries.")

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
            try child.validateRecursive(depth: depth + 1, totalNodes: &totalNodes)
        }

    }

    private static func validateFinite(_ value: Double, name: String, range: ClosedRange<Double>) throws(MacHooError) {

        guard value.isFinite, range.contains(value) else {

            throw .invalidWirePayload(reason: "\(name) must be finite and within \(range.lowerBound)...\(range.upperBound).")

        }

    }

    private static func validateIdentifier(_ value: String, field: String) throws(MacHooError) {

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= MacHooUIValidationLimits.maxIdentifierLength,
              !value.contains("\0"),
              !value.contains("\n"),
              !value.contains("\r")
        else {

            throw .invalidWirePayload(reason: "\(field) must be a non-empty single-line identifier.")

        }

    }

    private static func validateOptionalHex(_ hex: String?) throws(MacHooError) {

        guard let hex else { return }
        let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard stripped.count == 6 || stripped.count == 8,
              stripped.allSatisfy({ $0.isHexDigit })
        else {

            throw .invalidWirePayload(reason: "Invalid hex color '\(hex)'.")

        }

    }

}
