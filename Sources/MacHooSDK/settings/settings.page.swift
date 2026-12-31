import SwiftUI

// MARK: - Settings Page

/// Describes a plugin-provided Settings page rendered inside the host Preferences interface.
public struct SettingsPage: Sendable, Identifiable {

    // MARK: - Properties

    /// Identifies the Settings page stably, commonly matching the owning plugin's identifier.
    public let id: String

    /// Displays the page title in the Settings sidebar and header.
    public let title: String

    /// Displays an optional short subtitle describing the plugin's preferences.
    public let subtitle: String?

    /// Specifies the SF Symbol icon rendered beside `title` in Settings.
    public let symbolName: String

    /// Groups the page under a host Settings category.
    public let category: PluginCategory

    // SAFETY: Typing the builder @MainActor @Sendable keeps SettingsPage safe to cross concurrency
    // boundaries while guaranteeing the SwiftUI view hierarchy is only materialized on the main actor.
    private let contentBuilder: @MainActor @Sendable () -> AnyView

    // MARK: - Initialization

    /// Creates a Settings page descriptor with a SwiftUI body builder.
    ///
    /// - Parameters:
    ///   - id: Stable page identifier.
    ///   - title: Page title shown in the Settings sidebar and header.
    ///   - subtitle: Optional short subtitle describing the preferences.
    ///   - symbolName: SF Symbol icon rendered beside `title`.
    ///   - category: Settings grouping category.
    ///   - content: Main-actor SwiftUI view builder producing the Settings page body.
    public init<Content: View>(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String = "gearshape",
        category: PluginCategory = .utilities,
        @ViewBuilder content: @escaping @MainActor @Sendable () -> Content
    ) {

        self.id             = id
        self.title          = title
        self.subtitle       = subtitle
        self.symbolName     = symbolName
        self.category       = category
        self.contentBuilder = { AnyView(content()) }

    }

    // MARK: - View Construction

    /// Instantiates the Settings page view on the main actor.
    ///
    /// - Returns: A type-erased SwiftUI view for the host Preferences window.
    @MainActor
    public func makeView() -> AnyView {

        contentBuilder()

    }

}
