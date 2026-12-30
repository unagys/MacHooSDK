import Foundation

/// Placement level requested by a standalone overlay surface (for example, a lock screen or HUD).
public enum OverlaySurfaceLevel: String, CaseIterable, Sendable, Hashable, Codable {

    /// Standard floating utility panel above normal application windows.
    case floating

    /// Status-level transient HUD overlay.
    case statusHUD

    /// Full-screen lock or ambient overlay managed across displays.
    case lockOverlay

}

/// Declarative contract for plugins that present standalone windows or full-screen overlays
/// alongside notch activities (for example, custom lock screens, teleprompters, or floating HUDs).
public struct OverlaySurfaceDescriptor: Sendable, Hashable, Codable, Identifiable {

    /// Plugin-local surface identifier.
    public let id: String

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Display title for debugging and accessibility.
    public let title: String

    /// Desired window elevation tier.
    public let level: OverlaySurfaceLevel

    /// Whether the surface should span all connected displays or follow the active display.
    public let spansAllDisplays: Bool

    /// Whether the host should tear down GPU/backing surfaces automatically when displays sleep.
    public let releaseOnDisplaySleep: Bool

    /// Creates an overlay surface descriptor.
    public init(
        id: String,
        pluginID: String,
        title: String,
        level: OverlaySurfaceLevel = .floating,
        spansAllDisplays: Bool = false,
        releaseOnDisplaySleep: Bool = true
    ) {

        self.id                    = id
        self.pluginID              = pluginID
        self.title                 = title
        self.level                 = level
        self.spansAllDisplays      = spansAllDisplays
        self.releaseOnDisplaySleep = releaseOnDisplaySleep

    }

}

/// Size family for plugin widgets presented in host launchers or lock overlays.
public enum WidgetSurfaceFamily: String, CaseIterable, Sendable, Hashable, Codable {

    /// Compact inline strip or badge widget.
    case inline

    /// Small square tile widget.
    case small

    /// Medium horizontal card widget.
    case medium

    /// Large panel widget.
    case large

}

/// Declarative descriptor for a reusable plugin widget hosted in launchers or overlays.
public struct WidgetSurfaceDescriptor: Sendable, Hashable, Codable, Identifiable {

    /// Plugin-local widget identifier.
    public let id: String

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Display title shown in widget pickers.
    public let title: String

    /// Short description of the widget.
    public let summary: String

    /// SF Symbol representing the widget in pickers.
    public let symbolName: String

    /// Supported widget size families.
    public let supportedFamilies: [WidgetSurfaceFamily]

    /// Creates a widget surface descriptor.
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
