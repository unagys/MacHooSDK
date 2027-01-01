import Foundation
import MacHooUI

// MARK: - Focused panel keys

/// Identifies a semantic shortcut that a supporting host may resolve inside the focused panel.
///
/// The host owns physical keys, keyboard layouts and system shortcuts. No key event is sent to the plugin.
public enum MacHooFocusedKey: String, CaseIterable, Hashable, Sendable, Codable {

    case digit0, digit1, digit2, digit3, digit4, digit5, digit6, digit7, digit8, digit9
    case decimal, add, subtract, multiply, divide, percent, equals, enter, delete, clear
    case openParenthesis, closeParenthesis, power, factorial, exponent, pi
    case primaryMode, secondaryMode

}

/// Associates one semantic key with a button's existing action identifier.
public struct MacHooFocusedKeyBinding: Hashable, Sendable, Codable {

    /// Identifies the shortcut without exposing characters or modifier flags.
    public let key: MacHooFocusedKey

    /// Names the parameter-free button on this panel.
    public let actionID: String

    /// Creates a declaration for validation as part of a focused key map.
    public init(key: MacHooFocusedKey, actionID: String) {

        self.key      = key
        self.actionID = actionID

    }

    /// Rejects empty, oversized and non-identifier action names.
    public func validate() throws(MacHooError) {

        guard (1...MacHooUIValidationLimits.maxIdentifierLength).contains(actionID.utf8.count),
              actionID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._:-".contains($0)) })
        else {

            throw .invalidWirePayload(reason: "Expected a bounded ASCII button identifier for focusedKeys.")

        }

    }

    // Synthesized CodingKeys silently discard unknown fields, including modifiers and parameters.
    private enum Field: String, CodingKey {

        case key, actionID, unsupported

        init?(stringValue: String) {

            self = Self(rawValue: stringValue) ?? .unsupported

        }

    }

    /// Decodes only the two fields that identify a shortcut and its existing button.
    public init(from decoder: any Decoder) throws {

        let fields = try decoder.container(keyedBy: Field.self)
        guard !fields.allKeys.contains(.unsupported) else {

            throw MacHooError.invalidWirePayload(reason: "Unexpected field in focusedKeys declaration.")

        }
        key      = try fields.decode(MacHooFocusedKey.self, forKey: .key)
        actionID = try fields.decode(String.self, forKey: .actionID)
        try validate()

    }

}

/// Declares a bounded, explicit map of focused keys to actions on one expanded panel.
///
/// Each key may appear once. Different keys, such as `enter` and `equals`, may share one button.
/// Omit the map when the surface has no shortcuts.
public struct MacHooFocusedKeys: Hashable, Sendable, Codable, ExpressibleByArrayLiteral {

    /// Preserves declaration order on the wire.
    public let bindings: [MacHooFocusedKeyBinding]

    /// Limits the map to at most one declaration per known key.
    public static let maxBindings = MacHooFocusedKey.allCases.count

    /// Creates a map that the enclosing surface validates before publication.
    public init(bindings: [MacHooFocusedKeyBinding]) {

        self.bindings = bindings

    }

    /// Creates a map from an array literal of bindings.
    public init(arrayLiteral elements: MacHooFocusedKeyBinding...) {

        self.init(bindings: elements)

    }

    /// Checks the declaration count, action identifiers and key uniqueness.
    public func validate() throws(MacHooError) {

        guard (1...Self.maxBindings).contains(bindings.count) else {

            throw .invalidWirePayload(reason: "Expected 1...\(Self.maxBindings) focused key bindings.")

        }
        var seen = Set<MacHooFocusedKey>()
        for binding in bindings {

            try binding.validate()
            guard seen.insert(binding.key).inserted else {

                throw .invalidWirePayload(reason: "Duplicate key in focusedKeys.")

            }

        }

    }

    /// Checks known array lengths up front and bounds collection even when the decoder omits the count.
    public init(from decoder: any Decoder) throws {

        var list = try decoder.unkeyedContainer()
        var entries: [MacHooFocusedKeyBinding] = []
        while !list.isAtEnd {

            guard (list.count ?? 0) <= Self.maxBindings, entries.count < Self.maxBindings else {

                throw MacHooError.invalidWirePayload(reason: "Too many focused key bindings.")

            }
            entries.append(try list.decode(MacHooFocusedKeyBinding.self))

        }
        self.init(bindings: entries)
        try validate()

    }

    /// Encodes a validated map as an array so repeated keys remain detectable.
    public func encode(to encoder: any Encoder) throws {

        try validate()
        try bindings.encode(to: encoder)

    }

}

// MARK: - Button eligibility

extension MacHooFocusedKeys {

    /// Validates the complete tree and requires a single unconditional button for each mapped action.
    ///
    /// Check the merged tree again before committing a patch. A supporting host must also verify focus,
    /// visibility, enabled state and ownership at dispatch time.
    public func validate(for kind: MacHooSurfaceKind, node: MacHooViewNode) throws(MacHooError) {

        guard kind == .expandedPanel else {

            throw .invalidWirePayload(reason: "Only an expandedPanel can declare focusedKeys.")

        }
        try validate()
        try node.validate()
        let targets = Set(bindings.map(\.actionID))
        var matched = Set<String>()

        func reject_alias(_ id: String?) throws(MacHooError) {

            if let id, targets.contains(id) {

                throw .invalidWirePayload(reason: "A focused button action cannot also identify another control.")

            }

        }

        // Inspect inactive branches too. A hidden control must not alias a visible button's callback.
        func visit(_ current: MacHooViewNode, eligible: Bool) throws(MacHooError) {

            switch current {

            case .button(let id, let title, _, _, let parameters):
                guard targets.contains(id) else { return }
                // Swift string equality can match non-ASCII scalars to the same canonical ASCII spelling.
                guard eligible, parameters.isEmpty, id.utf8.allSatisfy({ $0 < 128 }),
                      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, matched.insert(id).inserted
                else {

                    throw .invalidWirePayload(reason: "Expected one visible, enabled button without parameters.")

                }
            case .textField, .secureField, .textArea:
                throw .invalidWirePayload(reason: "A panel with text entry cannot declare focusedKeys.")
            case .vstack(_, _, let children), .hstack(_, _, let children), .grid(_, _, let children):
                for child in children { try visit(child, eligible: eligible) }
            case .zstack(_, let children):
                for (index, child) in children.enumerated() {

                    try visit(child, eligible: eligible && index == children.count - 1)

                }
            case .cameraKeepoutRow(let leading, let center, let trailing):
                for case let child? in [leading, center, trailing] { try visit(child, eligible: eligible) }
            case .keyed(_, let child), .glassCard(_, _, _, let child), .padded(_, _, _, _, let child),
                 .animated(_, let child):
                try visit(child, eligible: eligible)
            case .styled(_, let width, _, let height, let opacity, _, _, _, _, _, let child):
                try visit(child, eligible: eligible && opacity > 0 && width != 0 && height != 0)
            case .binding(.tint, let content, _):
                if let content { try visit(content, eligible: eligible) }
            case .binding(_, let content, let alternate):
                if let content { try visit(content, eligible: false) }
                if let alternate { try visit(alternate, eligible: false) }
            case .scroll(_, _, let child):
                try visit(child, eligible: false)
            case .disclosure(_, _, _, _, let action, let child):
                try reject_alias(action)
                try visit(child, eligible: false)
            case .hoverOverlay(_, _, let content, let overlay):
                try visit(content, eligible: eligible)
                try visit(overlay, eligible: false)
            case .presentation(let style, let child, let detail):
                for action in style.actionIDs { try reject_alias(action) }
                try visit(child, eligible: eligible && detail == nil)
                if let detail { try visit(detail, eligible: false) }
            case .contextMenu(let items, let child):
                for item in items { try reject_alias(item.actionID) }
                try visit(child, eligible: eligible)
            case .mediaProgress(_, _, _, _, _, let action, _):
                try reject_alias(action)
            case .toggle(_, _, _, let action), .slider(_, _, _, _, _, _, let action),
                 .picker(_, _, _, _, let action), .segmented(_, _, _, let action),
                 .dropZone(_, _, _, _, let action), .stepper(_, _, _, _, _, _, _, let action),
                 .colorPicker(_, _, _, let action), .datePicker(_, _, _, _, let action):
                try reject_alias(action)
            case .text, .symbol, .badge, .progress, .gauge, .sparkline, .image, .divider, .spacer,
                 .liveTimer, .waveform, .activityRings, .appIcon, .filePreview, .markdown, .copyableCode,
                 .timedLyrics, .localizedText, .mediaArtwork, .link:
                break

            }

        }

        try visit(node, eligible: true)
        guard matched == targets else {

            throw .invalidWirePayload(reason: "A focused key must target a button on the same panel.")

        }

    }

}
