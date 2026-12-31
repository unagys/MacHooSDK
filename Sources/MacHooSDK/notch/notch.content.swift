import SwiftUI

// MARK: - Action Role

/// Defines the visual emphasis hint for an interactive button inside declarative `NotchContent`.
public enum ActionRole: String, CaseIterable, Sendable, Hashable, Codable {

    /// Renders a standard neutral button.
    case standard

    /// Renders a prominent primary action button.
    case primary

    /// Renders a destructive action button such as stop, cancel, or delete.
    case destructive

}

// MARK: - Notch Content Action

/// Represents a declarative action button rendered by the host inside a banner or expanded activity.
public struct NotchContentAction: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Identifies the action routed back to the owning plugin via `PluginAction`.
    public let id: String

    /// Displays the concise label on the button.
    public let title: String

    /// Specifies an optional SF Symbol displayed alongside or in place of `title`.
    public let symbolName: String?

    /// Determines the visual emphasis applied to the button.
    public let role: ActionRole

    // MARK: - Initialization

    /// Creates a declarative notch content action.
    ///
    /// - Parameters:
    ///   - id: Action identifier routed back to the owning plugin.
    ///   - title: Concise button label shown to the user.
    ///   - symbolName: Optional SF Symbol name displayed with the button.
    ///   - role: Visual emphasis role for the button.
    public init(
        id: String,
        title: String,
        symbolName: String? = nil,
        role: ActionRole = .standard
    ) {

        self.id         = id
        self.title      = title
        self.symbolName = symbolName
        self.role       = role

    }

}

// MARK: - Notch Content

/// Represents declarative, serializable content rendered natively by the host across notch tiers.
///
/// Both compile-time SwiftPM plugins and out-of-process IPC clients can publish `NotchContent`
/// without authoring custom SwiftUI views. Compile-time plugins can also override individual
/// tiers with `NotchViewSlot` builders on `NotchActivity`.
public struct NotchContent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Displays the primary title in banners and expanded surfaces.
    public var title: String

    /// Displays an optional secondary status line such as `"24:59"` or `"Building target..."`.
    public var subtitle: String?

    /// Specifies an optional SF Symbol name rendered as the leading indicator.
    public var symbolName: String?

    /// Displays a short compact trailing label such as `"25m"` or `"84%"`.
    public var badgeText: String?

    /// Holds an optional normalized progress value within `0.0...1.0`.
    public var progress: Double?

    /// Specifies an optional CSS-style 6- or 8-digit hex accent color hint such as `"#FF6B35"`.
    public var accentHex: String?

    /// Lists optional interactive actions presented by the host.
    public var actions: [NotchContentAction]

    // MARK: - Initialization

    /// Creates declarative notch content.
    ///
    /// - Parameters:
    ///   - title: Primary title displayed in banners and expanded surfaces.
    ///   - subtitle: Optional secondary status line.
    ///   - symbolName: Optional leading SF Symbol name.
    ///   - badgeText: Optional compact trailing badge label.
    ///   - progress: Optional normalized progress value in `0.0...1.0`.
    ///   - accentHex: Optional 6- or 8-digit hex color string.
    ///   - actions: Interactive actions rendered by the host.
    public init(
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        badgeText: String? = nil,
        progress: Double? = nil,
        accentHex: String? = nil,
        actions: [NotchContentAction] = []
    ) {

        self.title      = title
        self.subtitle   = subtitle
        self.symbolName = symbolName
        self.badgeText  = badgeText
        self.progress   = progress
        self.accentHex  = accentHex
        self.actions    = actions

    }

    // MARK: - Validation

    /// Validates required fields, progress bounds, hex color syntax, and action uniqueness.
    ///
    /// - Throws: `MacHooError.invalidActivity` when any field violates schema or numeric bounds.
    public func validate() throws(MacHooError) {

        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

            throw .invalidActivity(reason: "NotchContent title must not be empty.")

        }

        if let progress {

            // WARNING: IEEE 754 NaN fails every ordering check silently, and .infinity slips past >= 0
            // straight into CALayer geometry assertions. Gate on isFinite first.
            guard progress.isFinite, progress >= 0, progress <= 1 else {

                throw .invalidActivity(reason: "NotchContent progress must be a finite value between 0.0 and 1.0.")

            }

        }

        if let accentHex, !Self.isValidHexColor(accentHex) {

            throw .invalidActivity(
                reason: "NotchContent accentHex '\(accentHex)' must be a 6- or 8-digit hex string (e.g. '#FF6B35')."
            )

        }

        // Duplicate action IDs poison SwiftUI ForEach identity and turn button dispatch into roulette.
        var seenActionIDs = Set<String>()
        for action in actions {

            if action.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidActivity(reason: "NotchContentAction id must not be empty.")

            }

            if action.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidActivity(reason: "NotchContentAction title must not be empty.")

            }

            if !seenActionIDs.insert(action.id).inserted {

                throw .invalidActivity(reason: "Duplicate NotchContentAction id '\(action.id)'.")

            }

        }

    }

    // MARK: - Private Helpers

    private static func isValidHexColor(_ hex: String) -> Bool {

        let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard stripped.count == 6 || stripped.count == 8 else { return false }

        // Check raw ASCII scalar bounds instead of regex or CharacterSet: zero heap allocation on
        // hot validation paths and immune to Unicode full-width digits sneaking past isHexDigit.
        return stripped.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 70)
                || (scalar.value >= 97 && scalar.value <= 102)
        }

    }

}

// MARK: - Notch View Slot

/// Wraps a type-erased main-actor SwiftUI view builder for a single notch presentation slot.
public struct NotchViewSlot: Sendable {

    // MARK: - Properties

    // SAFETY: Marking the closure @MainActor @Sendable lets NotchActivity stay Sendable across
    // actor hops while deferring AnyView construction until makeView() executes on the main actor.
    private let builder: @MainActor @Sendable () -> AnyView

    // MARK: - Initialization

    /// Stores a SwiftUI view builder for host rendering.
    ///
    /// - Parameter content: Main-actor closure producing the slot's SwiftUI view hierarchy.
    public init<Content: View>(
        @ViewBuilder _ content: @escaping @MainActor @Sendable () -> Content
    ) {

        self.builder = { AnyView(content()) }

    }

    // MARK: - View Construction

    /// Instantiates the stored SwiftUI view on the main actor.
    ///
    /// - Returns: A type-erased view ready for host presentation.
    @MainActor
    public func makeView() -> AnyView {

        builder()

    }

}
