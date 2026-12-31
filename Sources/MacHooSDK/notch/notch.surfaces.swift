import Foundation

// MARK: - Overlay Surface Level

/// Defines the window elevation tier requested by a standalone overlay surface.
public enum OverlaySurfaceLevel: String, CaseIterable, Sendable, Hashable, Codable {

    /// Positions a standard floating utility panel above normal application windows.
    case floating

    /// Positions a status-level transient HUD overlay.
    case statusHUD

    /// Positions a full-screen lock or ambient overlay managed across displays.
    case lockOverlay

}

// MARK: - Overlay Surface Descriptor

/// Declares a standalone window or full-screen overlay presented by a plugin alongside notch activities.
///
/// Use this descriptor for surfaces such as custom lock screens, teleprompters, or floating HUDs.
public struct OverlaySurfaceDescriptor: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Identifies the overlay surface within its owning plugin.
    public let id: String

    /// Identifies the owning plugin in reverse-DNS format.
    public let pluginID: String

    /// Provides a display title used for debugging and accessibility.
    public let title: String

    /// Specifies the desired window elevation tier.
    public let level: OverlaySurfaceLevel

    /// Indicates whether the surface spans all connected displays or follows the active display.
    public let spansAllDisplays: Bool

    /// Indicates whether the host releases GPU and backing surfaces automatically when displays sleep.
    public let releaseOnDisplaySleep: Bool

    // MARK: - Initialization

    /// Creates an overlay surface descriptor.
    ///
    /// - Parameters:
    ///   - id: Plugin-local surface identifier.
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - title: Display title for debugging and accessibility.
    ///   - level: Desired window elevation tier.
    ///   - spansAllDisplays: `true` to span all connected displays; `false` to follow the active display.
    ///   - releaseOnDisplaySleep: `true` to tear down backing stores automatically on display sleep.
    public init(
        id: String,
        pluginID: String,
        title: String,
        level: OverlaySurfaceLevel = .floating,
        spansAllDisplays: Bool = false,
        releaseOnDisplaySleep: Bool = true
    ) {

        // WARNING: releaseOnDisplaySleep defaults to true for a reason — keeping full-screen
        // CAMetalLayer / NSWindow backing stores alive while the lid is shut burns idle RAM
        // and wakes WindowServer for an audience of zero.
        self.id                    = id
        self.pluginID              = pluginID
        self.title                 = title
        self.level                 = level
        self.spansAllDisplays      = spansAllDisplays
        self.releaseOnDisplaySleep = releaseOnDisplaySleep

    }

}

// MARK: - Widget Surface Family

/// Defines the size family for plugin widgets presented in host launchers or lock overlays.
public enum WidgetSurfaceFamily: String, CaseIterable, Sendable, Hashable, Codable {

    /// Represents a compact inline strip or badge widget.
    case inline

    /// Represents a small square tile widget.
    case small

    /// Represents a medium horizontal card widget.
    case medium

    /// Represents a large panel widget.
    case large

}

// MARK: - Widget Surface Descriptor

/// Describes a reusable plugin widget hosted in launchers or overlays.
public struct WidgetSurfaceDescriptor: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Identifies the widget within its owning plugin.
    public let id: String

    /// Identifies the owning plugin in reverse-DNS format.
    public let pluginID: String

    /// Displays the widget title in pickers.
    public let title: String

    /// Summarizes the widget's purpose concisely.
    public let summary: String

    /// Specifies the SF Symbol representing the widget in pickers.
    public let symbolName: String

    /// Lists the widget size families supported by this widget.
    public let supportedFamilies: [WidgetSurfaceFamily]

    // MARK: - Initialization

    /// Creates a widget surface descriptor.
    ///
    /// - Parameters:
    ///   - id: Plugin-local widget identifier.
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - title: Display title shown in widget pickers.
    ///   - summary: Short description of the widget.
    ///   - symbolName: SF Symbol name shown in pickers.
    ///   - supportedFamilies: Size families supported by the widget.
    public init(
        id: String,
        pluginID: String,
        title: String,
        summary: String,
        symbolName: String = "square.grid.2x2",
        supportedFamilies: [WidgetSurfaceFamily] = [.small, .medium]
    ) {

        self.id                = id
        self.pluginID          = pluginID
        self.title             = title
        self.summary           = summary
        self.symbolName        = symbolName
        self.supportedFamilies = supportedFamilies

    }

}
