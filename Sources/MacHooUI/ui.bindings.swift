import Foundation

// MARK: - Host-resolved data

/// Closed set of service domains. Raw values match the corresponding permission on the wire.
public enum MacHooBindingDomain: String, CaseIterable, Codable, Hashable, Sendable {

    case mediaRead, systemEvents, activeApp, weather, devices, calendar, systemStats

}

/// Distinguishes a missing first sample from a confirmed empty or failed provider.
public enum MacHooBindingStatus: String, CaseIterable, Codable, Hashable, Sendable {

    case loading, available, empty, failed

}

/// Text and bounded, locale-aware numeric formats supplied by the host.
public enum MacHooTextSource: String, CaseIterable, Codable, Hashable, Sendable {

    case musicTitle, musicArtist, musicAlbum, batteryPercentage, activeAppName
    case weatherLocation, weatherCondition, temperatureCelsius, temperatureFahrenheit
    case cpuPercentage, memoryPercentage

}

/// Image sources carry no file paths, remote URLs or raw image bytes.
public enum MacHooImageSource: String, CaseIterable, Codable, Hashable, Sendable {

    case musicArtwork, activeAppIcon

}

/// System symbols chosen from the current provider state.
public enum MacHooSymbolSource: String, CaseIterable, Codable, Hashable, Sendable {

    case playPause, battery, weather

}

/// Fractions are normalized by the host. Playback uses the native anchored media clock.
public enum MacHooProgressSource: String, CaseIterable, Codable, Hashable, Sendable {

    case playback, battery, cpu, memory

}

/// A condition never executes extension code and has no arbitrary property lookup.
public enum MacHooCondition: Codable, Hashable, Sendable {

    case playing, favorite, shuffled, charging, lowPowerMode, capsLock, fullScreen
    case status(domain: MacHooBindingDomain, state: MacHooBindingStatus)

}

/// The host provides stable identity and display fields for each bounded list.
public enum MacHooListSource: String, CaseIterable, Codable, Hashable, Sendable {

    case queue, devices, calendar

}

/// Transport buttons routed to the current session with its effective control grant.
public enum MacHooNativeAction: String, CaseIterable, Codable, Hashable, Sendable {

    case playPause, nextTrack, previousTrack

}

/// Boolean updates always carry an explicit desired value.
public enum MacHooNativeToggle: String, CaseIterable, Codable, Hashable, Sendable {

    case favorite, shuffle

}

/// A validated service selector and its native presentation. Only containers accept child nodes.
public enum MacHooBinding: Codable, Hashable, Sendable {

    case text(
        source: MacHooTextSource,
        style: MacHooFontStyle = .body,
        weight: MacHooFontWeight = .regular,
        color: MacHooColorToken = .primary,
        lineLimit: Int = 1
    )
    case image(source: MacHooImageSource, size: Double = 48, cornerRadius: Double = 8)
    case symbol(source: MacHooSymbolSource, size: Double = 16, color: MacHooColorToken = .primary)
    case progress(source: MacHooProgressSource, color: MacHooColorToken = .accent)
    case list(source: MacHooListSource, limit: Int = 5)
    case action(command: MacHooNativeAction, title: String)
    case toggle(control: MacHooNativeToggle, title: String)
    case when(condition: MacHooCondition)
    case enabled(condition: MacHooCondition)
    case tint(condition: MacHooCondition, active: MacHooColorToken, inactive: MacHooColorToken)

    /// The provider necessary to resolve this node, independent of its currently visible branch.
    public var domain: MacHooBindingDomain {

        switch self {

        case .text(let source, _, _, _, _):
            switch source {

            case .musicTitle, .musicArtist, .musicAlbum: .mediaRead
            case .batteryPercentage: .systemEvents
            case .activeAppName: .activeApp
            case .weatherLocation, .weatherCondition, .temperatureCelsius, .temperatureFahrenheit: .weather
            case .cpuPercentage, .memoryPercentage: .systemStats

            }
        case .image(let source, _, _):
            switch source {

            case .musicArtwork: .mediaRead
            case .activeAppIcon: .activeApp

            }
        case .symbol(let source, _, _):
            switch source {

            case .playPause: .mediaRead
            case .battery: .systemEvents
            case .weather: .weather

            }
        case .progress(let source, _):
            switch source {

            case .playback: .mediaRead
            case .battery: .systemEvents
            case .cpu, .memory: .systemStats

            }
        case .list(let source, _):
            switch source {

            case .queue: .mediaRead
            case .devices: .devices
            case .calendar: .calendar

            }
        case .action, .toggle: .mediaRead
        case .when(let condition), .enabled(let condition), .tint(let condition, _, _):
            switch condition {

            case .playing, .favorite, .shuffled: .mediaRead
            case .charging, .lowPowerMode, .capsLock: .systemEvents
            case .fullScreen: .activeApp
            case .status(let domain, _): domain

            }

        }

    }

    /// Native controls require separate write access even when disabled or hidden.
    public var requiresMediaControl: Bool {

        switch self {

        case .action, .toggle: true
        default: false

        }

    }

    /// Checks tree shape and accounts for rows that materialize only at render time.
    func validate(
        content: MacHooViewNode?,
        alternate: MacHooViewNode?
    ) throws(MacHooUIValidationError) -> Int {

        switch self {

        case .when:
            guard content != nil else { throw .invalidPayload(reason: "A conditional needs content.") }
        case .enabled, .tint:
            guard content != nil, alternate == nil else {

                throw .invalidPayload(reason: "A binding modifier requires exactly one child.")

            }
        default:
            guard content == nil, alternate == nil else {

                throw .invalidPayload(reason: "A binding leaf cannot contain children.")

            }

        }

        switch self {

        case .text(_, _, _, let color, let lines):
            try color.validate()
            guard (1...20).contains(lines) else { throw .invalidPayload(reason: "Expected 1...20 lines.") }
        case .image(_, let size, let radius):
            try MacHooViewNode.validateFinite(size, name: "binding image size", range: 1...256)
            try MacHooViewNode.validateFinite(radius, name: "binding image radius", range: 0...128)
        case .symbol(_, let size, let color):
            try MacHooViewNode.validateFinite(size, name: "binding symbol size", range: 1...128)
            try color.validate()
        case .progress(_, let color):
            try color.validate()
        case .list(_, let limit):
            guard (1...16).contains(limit) else { throw .invalidPayload(reason: "Expected 1...16 bound rows.") }
            return limit
        case .toggle(_, let title), .action(_, let title):
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.utf8.count <= 128 else {

                throw .invalidPayload(reason: "A native control needs a short accessible label.")

            }
        case .tint(_, let active, let inactive):
            try active.validate()
            try inactive.validate()
        case .when, .enabled:
            break

        }
        return 0

    }

}

/// Requirements collected across the entire validated tree, including inactive branches.
public struct MacHooBindingRequirements: Sendable, Hashable {

    public internal(set) var domains: Set<MacHooBindingDomain> = []
    public internal(set) var requiresMediaControl = false

}

// MARK: - Builders

/// Displays a formatted service field without a stream subscription in the extension.
public func MacHooText(
    _ source: MacHooTextSource,
    style: MacHooFontStyle = .body,
    weight: MacHooFontWeight = .regular,
    color: MacHooColorToken = .primary,
    lineLimit: Int = 1
) -> MacHooViewNode {

    .binding(spec: .text(source: source, style: style, weight: weight, color: color, lineLimit: lineLimit))

}

/// Draws host artwork or an application icon at its final display size.
public func MacHooImage(
    _ source: MacHooImageSource,
    size: Double = 48,
    cornerRadius: Double = 8
) -> MacHooViewNode {

    .binding(spec: .image(source: source, size: size, cornerRadius: cornerRadius))

}

/// Uses the host clock for playback and provider samples for other fractions.
public func MacHooProgress(_ source: MacHooProgressSource, color: MacHooColorToken = .accent) -> MacHooViewNode {

    .binding(spec: .progress(source: source, color: color))

}

/// Presents the next playback action using the host's current playing state.
///
/// Pass localized titles to keep the visible and accessibility labels in sync with the command.
/// The host resolves both branches without an additional extension subscription or wire message.
public func MacHooPlayPauseButton(playTitle: String = "Play", pauseTitle: String = "Pause") -> MacHooViewNode {

    MacHooWhen(.playing, otherwise: .binding(spec: .action(command: .playPause, title: playTitle))) {

        MacHooViewNode.binding(spec: .action(command: .playPause, title: pauseTitle))

    }

}

/// Renders the matching layout while keeping both branches in the validated tree.
public func MacHooWhen(
    _ condition: MacHooCondition,
    otherwise alternate: MacHooViewNode? = nil,
    @MacHooUIBuilder content: () -> [MacHooViewNode]
) -> MacHooViewNode {

    let nodes = content()
    return .binding(
        spec: .when(condition: condition),
        content: nodes.count == 1 ? nodes[0] : .vstack(children: nodes),
        alternate: alternate
    )

}

public extension MacHooViewNode {

    /// Shows the subtree only while the condition holds.
    func visible(when condition: MacHooCondition) -> Self {

        .binding(spec: .when(condition: condition), content: self)

    }

    /// Disables interaction until the host resolves the condition to true.
    func enabled(when condition: MacHooCondition) -> Self {

        .binding(spec: .enabled(condition: condition), content: self)

    }

    /// Tints controls in place so a state change preserves focus and scroll position.
    func tint(
        when condition: MacHooCondition,
        active: MacHooColorToken,
        inactive: MacHooColorToken = .secondary
    ) -> Self {

        .binding(spec: .tint(condition: condition, active: active, inactive: inactive), content: self)

    }

}
