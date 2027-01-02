import CoreGraphics
import Foundation
import MacHooUI
import SwiftUI

// MARK: - Lock Screen Surface Enums

/// Identifies the active lifecycle state of a host-presented native Lock Screen surface.
public enum LockScreenSurfaceMode: String, CaseIterable, Sendable, Hashable, Codable {

    /// Lock Screen surface is not presented.
    case hidden

    /// Host is actively presenting the real system Lock Screen.
    case locked

    /// Host is presenting an unlocked desktop preview of the Lock Screen.
    case preview

    /// Host is animating out of the Lock Screen back to the desktop.
    case unlocking

}

/// Identifies the active media player surface displayed on a native Lock Screen stage.
public enum LockScreenPlayerPage: String, CaseIterable, Sendable, Hashable, Codable {

    /// Compact media card integrated with the Lock Screen center column.
    case compact

    /// Expanded full-bleed artwork and playback controls stage.
    case media

    /// Expanded split stage with synchronized word-timed lyrics alongside album artwork.
    case lyrics

    /// Expanded split stage with the upcoming playback queue alongside album artwork.
    case queue

}

/// Identifies whether a Lock Screen surface is mounted on the interactive primary display or an ambient secondary screen.
public enum LockScreenDisplayRole: String, CaseIterable, Sendable, Hashable, Codable {

    /// Primary interactive display hosting controls, player, and widgets.
    case primary

    /// Secondary ambient display showing synchronized backdrop and clock.
    case secondary

}

// MARK: - Lock Screen Value Snapshots

/// Represents a connected Bluetooth or wireless accessory battery readout displayed on the Lock Screen.
public struct LockScreenAccessoryBattery: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let name: String
    public let symbolName: String
    public let percent: Int
    public let casePercent: Int?
    public let isCharging: Bool

    public init(
        id: String,
        name: String,
        symbolName: String = "headphones",
        percent: Int,
        casePercent: Int? = nil,
        isCharging: Bool = false
    ) {

        self.id          = id
        self.name        = name
        self.symbolName  = symbolName
        self.percent     = min(max(percent, 0), 100)
        self.casePercent = casePercent.map { min(max($0, 0), 100) }
        self.isCharging  = isCharging

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(String.self, forKey: .id),
            name: c.decode(String.self, forKey: .name),
            symbolName: c.decodeIfPresent(String.self, forKey: .symbolName) ?? "headphones",
            percent: c.decode(Int.self, forKey: .percent),
            casePercent: c.decodeIfPresent(Int.self, forKey: .casePercent),
            isCharging: c.decodeIfPresent(Bool.self, forKey: .isCharging) ?? false
        )

    }

}

/// Represents a summarized widget item supplied by the host for Lock Screen widget rows.
public struct LockScreenWidgetEntry: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let kind: String
    public let title: String
    public let subtitle: String?
    public let symbolName: String
    public let accentHex: String?
    public let progress: Double?

    public init(
        id: String,
        kind: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String,
        accentHex: String? = nil,
        progress: Double? = nil
    ) {

        self.id         = id
        self.kind       = kind
        self.title      = title
        self.subtitle   = subtitle
        self.symbolName = symbolName
        self.accentHex  = accentHex
        self.progress   = progress.map { $0.isFinite ? min(max($0, 0), 1) : 0 }

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(String.self, forKey: .id),
            kind: c.decode(String.self, forKey: .kind),
            title: c.decode(String.self, forKey: .title),
            subtitle: c.decodeIfPresent(String.self, forKey: .subtitle),
            symbolName: c.decode(String.self, forKey: .symbolName),
            accentHex: c.decodeIfPresent(String.self, forKey: .accentHex),
            progress: c.decodeIfPresent(Double.self, forKey: .progress)
        )

    }

}

/// Describes the active wallpaper and clock styling metadata provided by the host.
public struct LockScreenWallpaperSnapshot: Sendable, Hashable, Codable {

    public let id: String
    public let title: String
    public let paletteHexes: [String]
    public let prefersLightInk: Bool
    public let usesSystemWallpaper: Bool
    public let hasSubjectDepth: Bool
    public let clockTintHex: String?

    public static let standard = LockScreenWallpaperSnapshot(
        id: "system.default",
        title: "System Wallpaper",
        paletteHexes: ["#11141B", "#1E2638", "#0A0C12"],
        prefersLightInk: true,
        usesSystemWallpaper: true,
        hasSubjectDepth: false,
        clockTintHex: nil
    )

    public init(
        id: String,
        title: String,
        paletteHexes: [String] = ["#11141B", "#1E2638", "#0A0C12"],
        prefersLightInk: Bool = true,
        usesSystemWallpaper: Bool = true,
        hasSubjectDepth: Bool = false,
        clockTintHex: String? = nil
    ) {

        self.id                  = id
        self.title               = title
        self.paletteHexes        = paletteHexes
        self.prefersLightInk     = prefersLightInk
        self.usesSystemWallpaper = usesSystemWallpaper
        self.hasSubjectDepth     = hasSubjectDepth
        self.clockTintHex        = clockTintHex

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(String.self, forKey: .id),
            title: c.decode(String.self, forKey: .title),
            paletteHexes: c.decodeIfPresent([String].self, forKey: .paletteHexes) ?? Self.standard.paletteHexes,
            prefersLightInk: c.decodeIfPresent(Bool.self, forKey: .prefersLightInk) ?? true,
            usesSystemWallpaper: c.decodeIfPresent(Bool.self, forKey: .usesSystemWallpaper) ?? true,
            hasSubjectDepth: c.decodeIfPresent(Bool.self, forKey: .hasSubjectDepth) ?? false,
            clockTintHex: c.decodeIfPresent(String.self, forKey: .clockTintHex)
        )

    }

}

/// Authoritative host state snapshot delivered to a `NativeLockScreenScene`.
///
/// The host remains the sole authority for lock state, display sleep, authentication, and privacy
/// redaction (`reduceSensitiveContent`). Native Lock Screen plugins must respect these flags and
/// never render redacted personal details while `reduceSensitiveContent` is `true`.
public struct NativeLockScreenSnapshot: Sendable, Hashable, Codable {

    public static let defaultViewportSize = CGSize(width: 1512, height: 982)

    public let cycleID: UUID
    public let mode: LockScreenSurfaceMode
    public let displayRole: LockScreenDisplayRole
    public let viewportSize: CGSize
    public let controlsEnabled: Bool
    public let playerPage: LockScreenPlayerPage
    public let reduceSensitiveContent: Bool
    public let reducedMotion: Bool
    public let isDisplayAsleep: Bool
    public let isCharging: Bool
    public let batteryLevel: Int?
    public let accessories: [LockScreenAccessoryBattery]
    public let wallpaper: LockScreenWallpaperSnapshot
    public let widgets: [LockScreenWidgetEntry]
    public let profileDisplayName: String?

    public init(
        cycleID: UUID = UUID(),
        mode: LockScreenSurfaceMode = .hidden,
        displayRole: LockScreenDisplayRole = .primary,
        viewportSize: CGSize = Self.defaultViewportSize,
        controlsEnabled: Bool = false,
        playerPage: LockScreenPlayerPage = .compact,
        reduceSensitiveContent: Bool = false,
        reducedMotion: Bool = false,
        isDisplayAsleep: Bool = false,
        isCharging: Bool = false,
        batteryLevel: Int? = nil,
        accessories: [LockScreenAccessoryBattery] = [],
        wallpaper: LockScreenWallpaperSnapshot = .standard,
        widgets: [LockScreenWidgetEntry] = [],
        profileDisplayName: String? = nil
    ) {

        let validSize: CGSize =
            viewportSize.width.isFinite && viewportSize.height.isFinite
            && viewportSize.width >= 1 && viewportSize.height >= 1
            ? viewportSize
            : Self.defaultViewportSize

        self.cycleID                = cycleID
        self.mode                   = mode
        self.displayRole            = displayRole
        self.viewportSize           = validSize
        self.controlsEnabled        = controlsEnabled
        self.playerPage             = playerPage
        self.reduceSensitiveContent = reduceSensitiveContent
        self.reducedMotion          = reducedMotion
        self.isDisplayAsleep        = isDisplayAsleep
        self.isCharging             = isCharging
        self.batteryLevel           = batteryLevel.map { min(max($0, 0), 100) }
        self.accessories            = accessories
        self.wallpaper              = wallpaper
        self.widgets                = widgets
        self.profileDisplayName     = profileDisplayName

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            cycleID: c.decodeIfPresent(UUID.self, forKey: .cycleID) ?? UUID(),
            mode: c.decodeIfPresent(LockScreenSurfaceMode.self, forKey: .mode) ?? .hidden,
            displayRole: c.decodeIfPresent(LockScreenDisplayRole.self, forKey: .displayRole) ?? .primary,
            viewportSize: c.decodeIfPresent(CGSize.self, forKey: .viewportSize) ?? Self.defaultViewportSize,
            controlsEnabled: c.decodeIfPresent(Bool.self, forKey: .controlsEnabled) ?? false,
            playerPage: c.decodeIfPresent(LockScreenPlayerPage.self, forKey: .playerPage) ?? .compact,
            reduceSensitiveContent: c.decodeIfPresent(Bool.self, forKey: .reduceSensitiveContent) ?? false,
            reducedMotion: c.decodeIfPresent(Bool.self, forKey: .reducedMotion) ?? false,
            isDisplayAsleep: c.decodeIfPresent(Bool.self, forKey: .isDisplayAsleep) ?? false,
            isCharging: c.decodeIfPresent(Bool.self, forKey: .isCharging) ?? false,
            batteryLevel: c.decodeIfPresent(Int.self, forKey: .batteryLevel),
            accessories: c.decodeIfPresent([LockScreenAccessoryBattery].self, forKey: .accessories) ?? [],
            wallpaper: c.decodeIfPresent(LockScreenWallpaperSnapshot.self, forKey: .wallpaper) ?? .standard,
            widgets: c.decodeIfPresent([LockScreenWidgetEntry].self, forKey: .widgets) ?? [],
            profileDisplayName: c.decodeIfPresent(String.self, forKey: .profileDisplayName)
        )

    }

}

// MARK: - Host Callbacks & Context

/// Host-mediated actions invoked from a native Lock Screen scene without granting direct OS privileges.
public struct NativeLockScreenCallbacks: Sendable {

    public let setPlayerPage: @MainActor @Sendable (LockScreenPlayerPage) -> Void
    public let toggleExpanded: @MainActor @Sendable (LockScreenPlayerPage) -> Void
    public let requestDismissPreview: @MainActor @Sendable () -> Void
    public let requestUnlock: @MainActor @Sendable () -> Void
    public let requestOpenCustomizer: @MainActor @Sendable () -> Void
    public let onMediaTransport: @MainActor @Sendable (MediaTransportCommand) -> Void
    public let onMediaCommand: @MainActor @Sendable (MediaCommandRequest) -> Void
    public let onSelectOutputRoute: @MainActor @Sendable (String) -> Void
    public let onSetOutputVolume: @MainActor @Sendable (Double) -> Void

    public static let noop = NativeLockScreenCallbacks()

    public init(
        setPlayerPage: @escaping @MainActor @Sendable (LockScreenPlayerPage) -> Void = { _ in },
        toggleExpanded: @escaping @MainActor @Sendable (LockScreenPlayerPage) -> Void = { _ in },
        requestDismissPreview: @escaping @MainActor @Sendable () -> Void = {},
        requestUnlock: @escaping @MainActor @Sendable () -> Void = {},
        requestOpenCustomizer: @escaping @MainActor @Sendable () -> Void = {},
        onMediaTransport: @escaping @MainActor @Sendable (MediaTransportCommand) -> Void = { _ in },
        onMediaCommand: @escaping @MainActor @Sendable (MediaCommandRequest) -> Void = { _ in },
        onSelectOutputRoute: @escaping @MainActor @Sendable (String) -> Void = { _ in },
        onSetOutputVolume: @escaping @MainActor @Sendable (Double) -> Void = { _ in }
    ) {

        self.setPlayerPage         = setPlayerPage
        self.toggleExpanded        = toggleExpanded
        self.requestDismissPreview = requestDismissPreview
        self.requestUnlock         = requestUnlock
        self.requestOpenCustomizer = requestOpenCustomizer
        self.onMediaTransport      = onMediaTransport
        self.onMediaCommand        = onMediaCommand
        self.onSelectOutputRoute   = onSelectOutputRoute
        self.onSetOutputVolume     = onSetOutputVolume

    }

}

/// Combined immutable context passed to a `NativeLockScreenScene` on mount and live updates.
public struct NativeLockScreenContext: Sendable {

    public let snapshot: NativeLockScreenSnapshot
    public let playback: MediaPlaybackSnapshot?
    public let lyrics: MediaLyricsSnapshot?
    public let audioRoutes: [AudioOutputRoute]
    public let audioDevice: AudioDeviceSnapshot?
    public let weather: WeatherSnapshot?
    public let callbacks: NativeLockScreenCallbacks

    public init(
        snapshot: NativeLockScreenSnapshot = NativeLockScreenSnapshot(),
        playback: MediaPlaybackSnapshot? = nil,
        lyrics: MediaLyricsSnapshot? = nil,
        audioRoutes: [AudioOutputRoute] = [],
        audioDevice: AudioDeviceSnapshot? = nil,
        weather: WeatherSnapshot? = nil,
        callbacks: NativeLockScreenCallbacks = .noop
    ) {

        self.snapshot    = snapshot
        self.playback    = playback
        self.lyrics      = lyrics
        self.audioRoutes = audioRoutes
        self.audioDevice = audioDevice
        self.weather     = weather
        self.callbacks   = callbacks

    }

}

// MARK: - Native Lock Screen Scene

/// Describes a native SwiftUI / AppKit / Core Animation Lock Screen surface provided by an in-process
/// `MacHooSDKRuntime` plugin.
///
/// The host keeps sole ownership of privileged lock-space window presentation, authentication,
/// display-sleep teardown, and privacy redaction (`reduceSensitiveContent`), while the plugin owns
/// the native backdrop, clock, compact content column, and expanded fullscreen media stage.
public struct NativeLockScreenScene: Sendable, Identifiable {

    /// Canonical surface handoff domain claimed by native Lock Screen plugins.
    public static let handoffDomain = "system.lock_screen"

    // MARK: - Properties

    /// Stable scene identifier unique within the owning plugin.
    public let id: String

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Accessible human-readable title describing the Lock Screen scene.
    public let title: String

    /// Optional opt-in handoff policy claiming the host's built-in Lock Screen presentation while active.
    public let handoffPolicy: MacHooSurfaceHandoffPolicy?

    /// Indicates whether the scene supports unlocked desktop preview presentation.
    public let supportsPreviewMode: Bool

    /// Indicates whether the scene renders ambient backdrop/clock surfaces on secondary displays.
    public let supportsSecondaryDisplays: Bool

    /// Builds the full-screen backdrop view (adaptive artwork / wallpaper / scrim).
    public let makeBackdrop: @MainActor @Sendable (NativeLockScreenContext) -> AnyView

    /// Builds the Lock Screen clock and status header view.
    public let makeClock: @MainActor @Sendable (NativeLockScreenContext) -> AnyView

    /// Builds the center Lock Screen column (compact player, cards, and widgets).
    public let makeContent: @MainActor @Sendable (NativeLockScreenContext) -> AnyView

    /// Builds the expanded fullscreen media stage (artwork, word-timed lyrics, queue, and output routing).
    public let makeStage: @MainActor @Sendable (NativeLockScreenContext) -> AnyView

    /// Optional builder for a native notch lock/unlock beat view.
    public let makeNotchUnlockView: (@MainActor @Sendable (LockScreenSurfaceMode) -> AnyView)?

    /// Pushes live host state updates into the plugin's persistent stage model without recreating views.
    public let onUpdateContext: (@MainActor @Sendable (NativeLockScreenContext) -> Void)?

    // MARK: - Lifecycle

    public init<Backdrop: View, Clock: View, Content: View, Stage: View>(
        id: String,
        pluginID: String,
        title: String,
        handoffPolicy: MacHooSurfaceHandoffPolicy? = nil,
        supportsPreviewMode: Bool = true,
        supportsSecondaryDisplays: Bool = true,
        @ViewBuilder backdrop: @escaping @MainActor @Sendable (NativeLockScreenContext) -> Backdrop,
        @ViewBuilder clock: @escaping @MainActor @Sendable (NativeLockScreenContext) -> Clock,
        @ViewBuilder content: @escaping @MainActor @Sendable (NativeLockScreenContext) -> Content,
        @ViewBuilder stage: @escaping @MainActor @Sendable (NativeLockScreenContext) -> Stage,
        makeNotchUnlockView: (@MainActor @Sendable (LockScreenSurfaceMode) -> AnyView)? = nil,
        onUpdateContext: (@MainActor @Sendable (NativeLockScreenContext) -> Void)? = nil
    ) {

        let trimmedID    = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedID = trimmedID.isEmpty ? "default" : String(trimmedID.prefix(128))

        self.id                        = normalizedID
        self.pluginID                  = pluginID
        self.title                     = title
        self.handoffPolicy             = handoffPolicy
        self.supportsPreviewMode       = supportsPreviewMode
        self.supportsSecondaryDisplays = supportsSecondaryDisplays
        self.makeBackdrop              = { ctx in AnyView(backdrop(ctx)) }
        self.makeClock                 = { ctx in AnyView(clock(ctx)) }
        self.makeContent               = { ctx in AnyView(content(ctx)) }
        self.makeStage                 = { ctx in AnyView(stage(ctx)) }
        self.makeNotchUnlockView       = makeNotchUnlockView
        self.onUpdateContext           = onUpdateContext

    }

}
