import Foundation

// MARK: - Plugin Category

/// Defines the functional grouping used by hosts to organize plugins and Settings pages.
public enum PluginCategory: String, CaseIterable, Sendable, Hashable, Codable, Identifiable {

    // MARK: - Categories

    /// Groups timers, focus sessions, notes, and task workflows.
    case productivity

    /// Groups playback controls, audio visualizers, and media integrations.
    case media

    /// Groups general-purpose desktop and notch tools.
    case utilities

    /// Groups build status, coding workflows, and developer tools.
    case developer

    /// Groups messaging, calls, and notification integrations.
    case communication

    /// Groups hardware, battery, device, and system monitors.
    case system

    /// Groups file transfers, quick drops, and download tracking.
    case files

    /// Groups assistant workflows and generative AI integrations.
    case ai

    // MARK: - Identifiable

    /// Returns the stable category identifier matching `rawValue`.
    public var id: String { rawValue }

    // MARK: - Display Metadata

    /// Returns the localized-ready display title shown in catalog headings and filters.
    public var displayName: String {

        switch self {
        case .productivity:  "Productivity"
        case .media:         "Media"
        case .utilities:     "Utilities"
        case .developer:     "Developer"
        case .communication: "Communication"
        case .system:        "System"
        case .files:         "Files"
        case .ai:            "AI"
        }

    }

    /// Returns the default SF Symbol name representing this category.
    public var defaultSymbolName: String {

        switch self {
        case .productivity:  "checkmark.circle"
        case .media:         "play.circle"
        case .utilities:     "wrench.and.screwdriver"
        case .developer:     "hammer"
        case .communication: "bubble.left.and.bubble.right"
        case .system:        "gearshape"
        case .files:         "folder"
        case .ai:            "sparkles"
        }

    }

}

// MARK: - Plugin Permission

/// Declares a capability required by a plugin so hosts can disclose requirements before activation.
public enum PluginPermission: String, CaseIterable, Sendable, Hashable, Codable, Identifiable {

    // MARK: - Permissions

    /// Permits posting or reacting to user notifications.
    case notifications

    /// Permits performing outbound network requests.
    case network

    /// Permits reading cached weather and the configured location without outbound network access.
    case weather

    /// Permits reading or writing user-selected files.
    case files

    /// Permits reading or writing the system pasteboard.
    case clipboard

    /// Permits reading calendar events or reminders.
    case calendar

    /// Permits subscribing to playback snapshots without transport control.
    case mediaRead
    case drives
    case vpn
    case sleepAssertion
    case haptics

    /// Requests a separate user decision before taking over a host surface.
    case surfaceOverride

    /// Permits inspecting or controlling media playback through public APIs.
    case mediaControl

    /// Permits registering global keyboard shortcuts.
    case shortcuts

    /// Permits communicating with an out-of-process binary or CLI over local IPC.
    case ipc

    /// Permits subscribing to host-multiplexed system events such as Caps Lock, display lock, or power state.
    case systemEvents

    /// Permits participating in host-mediated file transfer or share handoffs.
    case transfer

    /// Permits presenting standalone overlay or floating window surfaces.
    case overlay

    /// Permits publishing declarative `MacHooUI` content to the host Expanded Panel.
    case expandedPanel

    /// Permits publishing interactive widgets or drop targets to the host Shelf or Tray.
    case shelfWidget

    /// Permits contributing a status item or popover to the macOS Menu Bar.
    case menuBarExtra

    /// Permits publishing declarative widgets on the host Lock Screen.
    case lockScreenWidget

    /// Permits publishing live declarative forms inside host Settings.
    case settingsForm

    /// Permits presenting non-activating floating popover panels via the host.
    case floatingPopover

    /// Permits contributing searchable commands or results to the host Launcher.
    case launcher

    /// Permits contributing radial actions to the host Action Ring.
    case actionRing

    /// Permits exposing structured Model Context Protocol (MCP) tools through the host.
    case mcpTools

    /// Permits observing coarse, read-only frontmost application metadata without raw accessibility access.
    case activeApp

    /// Permits receiving host-multiplexed CPU, memory, and thermal statistics.
    case systemStats

    /// Permits observing the current Focus or Do Not Disturb state.
    case focus

    /// Permits observing the current audio output device and mute state.
    case audioDevice

    /// Permits receiving verified external deep-link URL routes targeting this plugin.
    case urlRoutes

    /// Permits requesting execution of a named Apple Shortcut via the host.
    case runShortcuts

    /// Permits publishing auto-dismissing system HUD toast pills.
    case hudToast

    /// Permits contributing ambient compact wings flanking the notch or Dynamic Island camera cutout.
    case compactWing

    /// Permits contributing interactive toggle, slider, or action tiles to the host Command Center.
    case commandCenterTile

    /// Permits presenting interactive, draggable, edge-stashing floating mini-widgets.
    case pinnedMiniWidget

    /// Permits registering contextual drag-to-action handlers when files are dropped onto the notch.
    case notchDropActions

    /// Permits storing and reading plugin-scoped secrets in the macOS Keychain via the host.
    case secrets

    /// Permits initiating host-mediated OAuth2 PKCE authentication flows.
    case oauth

    /// Permits inspecting active window geometry and issuing snap/tile commands via the host.
    case windowControl

    /// Permits presenting host-mediated open/save file dialogs returning scoped leases.
    case fileDialog

    /// Permits reading connected Bluetooth battery and USB/Thunderbolt accessory snapshots.
    case devices

    /// Permits requesting opt-in on-device text assist (summarize/classify/extract) from the host.
    case aiAssist

    /// Permits exposing or invoking typed inter-extension intents and host App Intents.
    case extensionIntents

    /// Permits observing word-timed lyrics and romanization snapshots for active media playback.
    case mediaLyrics

    /// Permits playing bounded host-mediated semantic audio feedback cues.
    case audioCue

    /// Permits asking the host to open validated external URLs or launch apps by bundle identifier.
    case openURL

    // MARK: - Identifiable

    /// Returns the stable permission identifier matching `rawValue`.
    public var id: String { rawValue }

    // MARK: - Display Metadata

    /// Returns a short display label suitable for permission disclosure interfaces.
    public var displayName: String {

        switch self {
        case .notifications: "Notifications"
        case .network:       "Network Access"
        case .weather:       "Weather and Location"
        case .files:         "File Access"
        case .clipboard:     "Clipboard"
        case .calendar:      "Calendar"
        case .mediaRead:     "Media Playback"
        case .drives:        "Mounted Drives"
        case .vpn:           "VPN"
        case .sleepAssertion: "Prevent Sleep"
        case .haptics:       "Haptics"
        case .surfaceOverride: "Surface Handoff"
        case .mediaControl:  "Media Control"
        case .shortcuts:     "Keyboard Shortcuts"
        case .ipc:           "Local Process IPC"
        case .systemEvents:  "System Events"
        case .transfer:      "File Transfers"
        case .overlay:          "Overlay Surfaces"
        case .expandedPanel:    "Expanded Panels"
        case .shelfWidget:      "Shelf Widgets"
        case .menuBarExtra:     "Menu Bar Extras"
        case .lockScreenWidget: "Lock Screen Widgets"
        case .settingsForm:     "Settings Forms"
        case .floatingPopover:  "Floating Popovers"
        case .launcher:      "Launcher Commands"
        case .actionRing:    "Action Ring"
        case .mcpTools:      "MCP Tools"
        case .activeApp:     "Active Application"
        case .systemStats:   "System Statistics"
        case .focus:         "Focus Status"
        case .audioDevice:   "Audio Devices"
        case .urlRoutes:         "URL Routes"
        case .runShortcuts:      "Run Shortcuts"
        case .hudToast:          "HUD Toasts"
        case .compactWing:       "Compact Wings"
        case .commandCenterTile: "Command Center Tiles"
        case .pinnedMiniWidget:  "Pinned Mini-Widgets"
        case .notchDropActions:  "Notch Drop Actions"
        case .secrets:           "Keychain Secrets"
        case .oauth:             "OAuth Sign-In"
        case .windowControl:     "Window Control"
        case .fileDialog:        "File Picker"
        case .devices:           "Connected Devices"
        case .aiAssist:          "On-Device AI Assist"
        case .extensionIntents:  "Extension Intents"
        case .mediaLyrics:       "Timed Media Lyrics"
        case .audioCue:          "Audio Cues"
        case .openURL:           "Open Links & Apps"
        }

    }

}

// MARK: - Key Modifiers

/// Represents the set of modifier keys associated with a `ShortcutDescriptor`.
public struct KeyModifiers: OptionSet, Sendable, Hashable {

    // MARK: - Properties

    /// Stores the raw bitmask backing this option set.
    public let rawValue: UInt8

    // MARK: - Initialization

    /// Creates a modifier key set from a raw bitmask.
    ///
    /// - Parameter rawValue: Bitmask encoding the active modifier flags.
    public init(rawValue: UInt8) {

        self.rawValue = rawValue

    }

    // MARK: - Standard Modifiers

    /// Represents the Control (`⌃`) modifier key.
    public static let control = KeyModifiers(rawValue: 1 << 0)

    /// Represents the Option (`⌥`) modifier key.
    public static let option  = KeyModifiers(rawValue: 1 << 1)

    /// Represents the Shift (`⇧`) modifier key.
    public static let shift   = KeyModifiers(rawValue: 1 << 2)

    /// Represents the Command (`⌘`) modifier key.
    public static let command = KeyModifiers(rawValue: 1 << 3)

    // MARK: - Formatting

    /// Returns the macOS modifier glyph string in Apple's canonical order (`⌃⌥⇧⌘`).
    public var displaySymbols: String {

        // Apple HIG strictly orders modifier glyphs as Control, Option, Shift, Command;
        // permuting them even slightly screams "non-native app" to every macOS user.
        var result = ""
        if contains(.control) { result.append("⌃") }
        if contains(.option) { result.append("⌥") }
        if contains(.shift) { result.append("⇧") }
        if contains(.command) { result.append("⌘") }

        return result

    }

}

// MARK: - KeyModifiers + Codable

extension KeyModifiers: Codable {

    // Serializes as readable string tokens instead of the raw UInt8 bitmask so persisted JSON
    // manifests stay self-documenting and survive bit-layout changes without turning Command into Control.
    private enum Token: String, Codable {

        case control
        case option
        case shift
        case command

    }

    /// Decodes a modifier key set from an array of string token names.
    ///
    /// - Parameter decoder: Decoder containing an array of modifier token strings.
    /// - Throws: `DecodingError` if the encoded value is not a valid modifier token list.
    public init(from decoder: any Decoder) throws {

        let container = try decoder.singleValueContainer()
        let tokens    = try container.decode([Token].self)
        var value     = KeyModifiers()

        for token in tokens {

            switch token {
            case .control: value.insert(.control)
            case .option:  value.insert(.option)
            case .shift:   value.insert(.shift)
            case .command: value.insert(.command)
            }

        }

        self = value

    }

    /// Encodes the active modifier keys as an ordered array of string tokens.
    ///
    /// - Parameter encoder: Encoder receiving the serialized modifier token array.
    /// - Throws: `EncodingError` if encoding the single-value container fails.
    public func encode(to encoder: any Encoder) throws {

        var tokens: [Token] = []
        if contains(.control) { tokens.append(.control) }
        if contains(.option) { tokens.append(.option) }
        if contains(.shift) { tokens.append(.shift) }
        if contains(.command) { tokens.append(.command) }

        var container = encoder.singleValueContainer()
        try container.encode(tokens)

    }

}

// MARK: - Shortcut Descriptor

/// Describes a declarative keyboard shortcut offered by a plugin.
public struct ShortcutDescriptor: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Identifies the plugin-scoped action invoked when the shortcut triggers.
    public let id: String

    /// Displays the shortcut title in Settings or shortcut sheets.
    public let title: String

    /// Specifies the primary key equivalent such as `"p"`, `"space"`, or `"1"`.
    public let key: String

    /// Specifies the modifier keys combined with `key`.
    public let modifiers: KeyModifiers

    // MARK: - Initialization

    /// Creates a shortcut descriptor.
    ///
    /// - Parameters:
    ///   - id: Plugin-scoped action identifier triggered by the shortcut.
    ///   - title: User-facing title shown in Settings.
    ///   - key: Primary key equivalent string.
    ///   - modifiers: Modifier keys combined with `key`.
    public init(
        id: String,
        title: String,
        key: String,
        modifiers: KeyModifiers
    ) {

        self.id        = id
        self.title     = title
        self.key       = key
        self.modifiers = modifiers

    }

    // MARK: - Formatting

    /// Returns a formatted macOS shortcut label such as `"⌃⌥P"` or `"⌘⇧Space"`.
    public var displayString: String {

        let formattedKey: String
        switch key.lowercased() {
        case "space":               formattedKey = "Space"
        case "return", "enter":     formattedKey = "↩"
        case "escape", "esc":       formattedKey = "⎋"
        case "tab":                 formattedKey = "⇥"
        case "delete", "backspace": formattedKey = "⌫"
        default:                    formattedKey = key.uppercased()
        }

        return "\(modifiers.displaySymbols)\(formattedKey)"

    }

}

// MARK: - Plugin Command

/// Describes a declarative command exposed by a plugin to host command palettes, menus, or quick launchers.
public struct PluginCommand: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Identifies the plugin-scoped action routed to `MacHooPlugin.handleAction(_:in:)`.
    public let id: String

    /// Displays the primary command label shown to users.
    public let title: String

    /// Displays an optional secondary description for search results or subtitles.
    public let subtitle: String?

    /// Specifies the SF Symbol name displayed alongside the command.
    public let symbolName: String

    /// Specifies an optional default keyboard shortcut associated with the command.
    public let defaultShortcut: ShortcutDescriptor?

    // MARK: - Initialization

    /// Creates a command descriptor.
    ///
    /// - Parameters:
    ///   - id: Plugin-scoped action identifier routed to `MacHooPlugin.handleAction(_:in:)`.
    ///   - title: Primary command label shown to users.
    ///   - subtitle: Optional secondary description.
    ///   - symbolName: SF Symbol name displayed alongside the command.
    ///   - defaultShortcut: Optional default keyboard shortcut for the command.
    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String = "command",
        defaultShortcut: ShortcutDescriptor? = nil
    ) {

        self.id              = id
        self.title           = title
        self.subtitle        = subtitle
        self.symbolName      = symbolName
        self.defaultShortcut = defaultShortcut

    }

}
