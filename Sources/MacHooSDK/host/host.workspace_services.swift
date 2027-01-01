import Foundation

// MARK: - MacHooServices Workspace Domain Accessors

public extension MacHooServices {

    /// Exposes typed desktop workspace services and guarded convenience actions.
    var workspace: MacHooWorkspace { MacHooWorkspace(services: self) }

    /// Exposes typed frontmost application state and activation transitions (`.activeApp`).
    var frontmostApp: MacHooActiveApp { MacHooActiveApp(services: self) }

    /// Exposes typed non-concealed clipboard updates, redacted metadata, and bounded writes (`.clipboard`).
    var pasteboard: MacHooClipboard { MacHooClipboard(services: self) }

    /// Exposes typed Focus mode state and activation transitions (`.focus`).
    var focusMode: MacHooFocus { MacHooFocus(services: self) }

    /// Exposes cached weather and temperature threshold crossings with the weather grant.
    var weatherConditions: MacHooWeather { MacHooWeather(services: self) }

    /// Exposes typed upcoming calendar snapshots and deterministic time-window queries (`.calendar`).
    var schedule: MacHooCalendar { MacHooCalendar(services: self) }

}

// MARK: - Workspace Facade & Convenience Actions

/// Aggregates typed desktop workspace services and guarded host-mediated actions.
///
/// Manifest declarations checked here are client-side guards only; the host still evaluates live
/// authorization grants and session eligibility for every event and action.
@MainActor
public struct MacHooWorkspace {

    // MARK: - Properties

    let services: MacHooServices

    /// Typed frontmost application observation (`.activeApp`).
    public var activeApp: MacHooActiveApp { MacHooActiveApp(services: services) }

    /// Typed clipboard observation and bounded text writes (`.clipboard`).
    public var clipboard: MacHooClipboard { MacHooClipboard(services: services) }

    /// Typed Focus / Do Not Disturb observation (`.focus`).
    public var focus: MacHooFocus { MacHooFocus(services: services) }

    /// Weather observations require explicit access to the configured location.
    public var weather: MacHooWeather { MacHooWeather(services: services) }

    /// Typed calendar summary observation and queries (`.calendar`).
    public var calendar: MacHooCalendar { MacHooCalendar(services: services) }

    // MARK: - Validated Host Actions

    /// Requests that the host open a validated external URL (`https`, `http`, `mailto`, or `machoo`) (`.openURL`).
    ///
    /// - Parameter url: External URL to open through the host workspace.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func openURL(_ url: URL) async throws {

        try services.require(.openURL)
        try Task.checkCancellation()
        do {

            try MacHooViewNode.validateSafeExternalURL(url.absoluteString)

        } catch {

            throw MacHooServiceError.invalidValue

        }
        let system = services.context.capabilities.system
        try await services.runCommand(requiring: .openURL) {

            try await system.openURL(url)

        }

    }

    /// Requests that the host launch or activate an application by reverse-DNS bundle identifier (`.openURL`).
    ///
    /// - Parameter bundleID: Validated reverse-DNS macOS bundle identifier.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func openApplication(bundleID: String) async throws {

        try services.require(.openURL)
        try Task.checkCancellation()
        do {

            try MacHooViewNode.validateBundleIdentifier(bundleID)

        } catch {

            throw MacHooServiceError.invalidValue

        }
        let system = services.context.capabilities.system
        try await services.runCommand(requiring: .openURL) {

            try await system.openApplication(bundleID: bundleID)

        }

    }

    /// Queries the frontmost window frame snapshot mediated by the host (`.windowControl`).
    ///
    /// - Returns: The coarse `WindowFrameSnapshot`, or `nil` when no standard window is available.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func activeWindowFrame() async throws -> WindowFrameSnapshot? {

        let windowControl = services.context.capabilities.windowControl
        return try await services.runCommand(requiring: .windowControl) {

            try await windowControl.activeWindowFrame()

        }

    }

    /// Requests a declarative placement action on the frontmost window (`.windowControl`).
    ///
    /// - Parameter action: Window snap or center placement command.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func snapWindow(_ action: WindowSnapAction) async throws {

        let windowControl = services.context.capabilities.windowControl
        try await services.runCommand(requiring: .windowControl) {

            try await windowControl.performSnap(action)

        }

    }

    /// Requests execution of a named Apple Shortcut through the host (`.runShortcuts`).
    ///
    /// - Parameters:
    ///   - name: Non-empty Shortcut name (`<= 128` characters, no leading `-`, NUL, or newlines).
    ///   - input: Optional UTF-8 text input capped at `16,384` bytes.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func runShortcut(named name: String, input: String? = nil) async throws {

        try services.require(.runShortcuts)
        try Task.checkCancellation()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            !trimmed.hasPrefix("-"),
            trimmed.count <= 128,
            !trimmed.contains("\0"),
            !trimmed.contains("\n"),
            !trimmed.contains("\r")
        else {

            throw MacHooServiceError.invalidValue

        }
        if let input, input.utf8.count > 16_384 {

            throw MacHooServiceError.invalidValue

        }
        let shortcuts = services.context.capabilities.shortcuts
        try await services.runCommand(requiring: .runShortcuts) {

            try await shortcuts.runShortcut(named: trimmed, input: input)

        }

    }

    /// Plays a host-mediated haptic feedback pattern (`.haptics`).
    ///
    /// - Parameter style: Tactile feedback pattern to trigger.
    ///
    /// - Throws: `MacHooServiceError.inactive` or `MacHooServiceError.undeclared(.haptics)`.
    public func playHaptic(_ style: HapticFeedbackStyle) throws {

        try services.require(.haptics)
        services.context.capabilities.haptics.play(style)

    }

    /// Plays a host-mediated semantic audio cue (`.audioCue` or `.haptics`).
    ///
    /// - Parameter cue: Semantic sound cue style to play.
    ///
    /// - Throws: `MacHooServiceError.inactive` or `MacHooServiceError.undeclared(.audioCue)`.
    public func playSoundCue(_ cue: AudioCueStyle) throws {

        try services.requireAny([.audioCue, .haptics])
        services.context.capabilities.haptics.playSoundCue(cue)

    }

    /// Posts a validated local notification mediated by the host (`.notifications`).
    ///
    /// - Parameter request: Bounded `LocalNotificationRequest` payload.
    ///
    /// - Throws: `MacHooServiceError`, `MacHooError`, `CancellationError`, or any host capability error.
    public func postNotification(_ request: LocalNotificationRequest) async throws {

        try services.require(.notifications)
        try Task.checkCancellation()
        try request.validate()
        let notifications = services.context.capabilities.notifications
        try await services.runCommand(requiring: .notifications) {

            try await notifications.postNotification(request)

        }

    }

    /// Requests that the host reveal an authorized local file path in Finder (`.transfer`).
    ///
    /// - Parameter url: Absolute local `file://` URL without NUL bytes.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func revealFile(at url: URL) async throws {

        try services.require(.transfer)
        try Task.checkCancellation()
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0") else {

            throw MacHooServiceError.invalidValue

        }
        let transfer = services.context.capabilities.transfer
        try await services.runCommand(requiring: .transfer) {

            try await transfer.revealFile(at: url)

        }

    }

}

// MARK: - Active Application Service

/// Represents a frontmost application activation transition reported by the host.
///
/// Transitions capture frontmost application changes rather than process launches or terminations.
public struct ActiveAppTransition: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The previously active application snapshot, or `nil` when unobserved prior to this transition.
    public let previous: ActiveAppSnapshot?

    /// The newly active frontmost application snapshot.
    public let current: ActiveAppSnapshot

    /// Indicates whether the frontmost bundle identifier changed across this transition.
    public var didSwitchApplication: Bool { previous?.bundleID != current.bundleID }

    // MARK: - Lifecycle

    /// Creates a frontmost application transition.
    ///
    /// - Parameters:
    ///   - previous: Previously observed frontmost application, or `nil` if unobserved.
    ///   - current: Newly active frontmost application.
    public init(previous: ActiveAppSnapshot?, current: ActiveAppSnapshot) {

        self.previous = previous
        self.current  = current

    }

}

/// Provides declaration- and lifetime-scoped frontmost application state and activation transitions (`.activeApp`).
@MainActor
public struct MacHooActiveApp {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any ActiveAppCapability { services.context.capabilities.activeApp }

    /// Exposes the guarded frontmost application state (`.activeApp`).
    public var state: MacHooState<ActiveAppSnapshot?> {

        let activeApp = provider
        return services.guardedOptionalState(
            requiring: .activeApp,
            current: { activeApp.currentApp },
            events: activeApp.onActiveAppChanged
        )

    }

    /// Returns the latest frontmost application snapshot, or `nil` when unobserved or unauthorized.
    public var current: ActiveAppSnapshot? { state.current }

    /// Returns the frontmost application's bundle identifier, or `nil` when unobserved or unauthorized.
    public var bundleID: String? { current?.bundleID }

    /// Returns the frontmost application's localized display name, or `nil` when unobserved or unauthorized.
    public var localizedName: String? { current?.localizedName }

    /// Returns the focused window title when provided by the host, or `nil` when unavailable or redacted.
    public var windowTitle: String? { current?.windowTitle }

    /// Returns whether the frontmost application is occupying a full-screen space, or `nil` when unobserved.
    public var isFullScreen: Bool? { current?.isFullScreen }

    /// Returns `true` when `bundleID` is non-empty and matches the current frontmost application.
    ///
    /// - Parameter bundleID: Exact reverse-DNS bundle identifier to check.
    public func isFrontmost(bundleID: String) -> Bool {

        let target = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        return current?.bundleID == target

    }

    // MARK: - Streams

    /// Emits whenever any field of the frontmost application snapshot changes (including full-screen or window title).
    public var changes: MacHooEvents<ActiveAppSnapshot> { state.changes.compactMap { $0 } }

    /// Emits whenever the frontmost application switches to a different `bundleID`.
    ///
    /// Same-application updates (such as window title or full-screen toggles) update internal state
    /// without firing a bundle-switch transition.
    public var transitions: MacHooEvents<ActiveAppTransition> {

        let state  = self.state
        let source = state.changes
        return MacHooEvents(owner: source.owner) { receive in

            var prior = state.current
            return source.subscribe { next in

                guard let next else { return }
                let old = prior
                prior = next
                guard old?.bundleID != next.bundleID else { return }
                receive(ActiveAppTransition(previous: old, current: next))

            }

        }

    }

    /// Emits when `bundleID` becomes the frontmost application after another app (or unknown state) was active.
    ///
    /// - Parameter bundleID: Exact reverse-DNS bundle identifier. Blank values return an inert stream.
    public func entered(bundleID: String) -> MacHooEvents<ActiveAppSnapshot> {

        let target = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .inert }
        return transitions.compactMap { transition in

            transition.current.bundleID == target ? transition.current : nil

        }

    }

    /// Emits when frontmost focus leaves `bundleID` for another application.
    ///
    /// - Parameter bundleID: Exact reverse-DNS bundle identifier. Blank values return an inert stream.
    public func left(bundleID: String) -> MacHooEvents<ActiveAppTransition> {

        let target = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .inert }
        return transitions.filter { $0.previous?.bundleID == target && $0.current.bundleID != target }

    }

    /// Emits whenever the frontmost full-screen presentation flag changes.
    public var fullScreenChanged: MacHooEvents<Bool> {

        state.map { $0?.isFullScreen }.changes.compactMap { $0 }

    }

}

// MARK: - Clipboard Service

/// Summarizes non-sensitive clipboard metadata without storing or printing the copied text payload.
public struct ClipboardMetadata: Sendable, Hashable, Codable, CustomStringConvertible {

    // MARK: - Properties

    /// UTF-8 byte count of the copied plain-text entry.
    public let utf8ByteCount: Int

    /// Character count of the copied plain-text entry.
    public let characterCount: Int

    /// Originating application bundle identifier, or `nil` when unavailable or redacted by the host.
    public let sourceBundleID: String?

    /// Timestamp when the host observed the pasteboard change.
    public let observedAt: Date

    /// Redacted diagnostic summary guaranteed never to include copied text.
    public var description: String {

        "ClipboardMetadata(bytes: \(utf8ByteCount), source: \(sourceBundleID ?? "redacted"))"

    }

    // MARK: - Lifecycle

    /// Creates redacted clipboard metadata from a `ClipboardEntrySnapshot`.
    ///
    /// - Parameter snapshot: Non-concealed clipboard snapshot emitted by the host.
    public init(snapshot: ClipboardEntrySnapshot) {

        self.utf8ByteCount  = snapshot.text.utf8.count
        self.characterCount = snapshot.text.count
        self.sourceBundleID = snapshot.sourceBundleID
        self.observedAt     = snapshot.observedAt

    }

}

/// Provides declaration- and lifetime-scoped clipboard observation, redacted metadata, and bounded writes (`.clipboard`).
@MainActor
public struct MacHooClipboard {

    // MARK: - Constants

    /// Maximum UTF-8 byte size accepted for host-mediated plain-text clipboard writes (`64 KiB`).
    public static let maxUTF8Bytes = 65_536

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any ClipboardCapability { services.context.capabilities.clipboard }

    /// Exposes the guarded latest non-concealed clipboard snapshot (`.clipboard`).
    public var latest: MacHooState<ClipboardEntrySnapshot?> {

        let clipboard = provider
        return services.guardedOptionalState(
            requiring: .clipboard,
            current: { clipboard.latestEntry },
            events: clipboard.onClipboardChanged
        )

    }

    /// Returns the latest non-concealed clipboard entry, or `nil` when absent, inactive, or unauthorized.
    public var current: ClipboardEntrySnapshot? { latest.current }

    /// Returns the latest non-concealed clipboard plain text, or `nil` when absent, inactive, or unauthorized.
    public var text: String? { current?.text }

    /// Returns the originating application bundle identifier, or `nil` when unavailable, redacted, or unauthorized.
    public var sourceBundleID: String? { current?.sourceBundleID }

    /// Returns non-sensitive metadata for the latest clipboard entry without exposing its text payload.
    public var latestMetadata: ClipboardMetadata? {

        current.map(ClipboardMetadata.init(snapshot:))

    }

    // MARK: - Streams

    /// Emits every future non-concealed clipboard entry forwarded by the host.
    ///
    /// Unlike `latest.observe(_:)`, this stream does not replay the pre-existing clipboard on connect.
    public var updates: MacHooEvents<ClipboardEntrySnapshot> {

        services.guardedEvents(requiring: .clipboard, from: provider.onClipboardChanged)

    }

    /// Emits redacted metadata for every future non-concealed clipboard entry.
    public var metadataUpdates: MacHooEvents<ClipboardMetadata> {

        updates.map(ClipboardMetadata.init(snapshot:))

    }

    /// Emits future plain-text clipboard values whenever the text differs from the previous value.
    public var textChanges: MacHooEvents<String> {

        latest.map { $0?.text }.changes.compactMap { $0 }

    }

    /// Emits future clipboard entries attributed to `bundleID`.
    ///
    /// Entries whose `sourceBundleID` is `nil` (unavailable or host-redacted) never match.
    ///
    /// - Parameter bundleID: Exact reverse-DNS bundle identifier. Blank values return an inert stream.
    public func updates(fromBundleID bundleID: String) -> MacHooEvents<ClipboardEntrySnapshot> {

        let target = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .inert }
        return updates.filter { $0.sourceBundleID == target }

    }

    // MARK: - Actions

    /// Writes bounded plain text (`<= 64 KiB` UTF-8) to the host pasteboard (`.clipboard`).
    ///
    /// - Parameter text: Plain text to place on the host pasteboard.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func copy(_ text: String) async throws {

        try services.require(.clipboard)
        try Task.checkCancellation()
        guard text.utf8.count <= Self.maxUTF8Bytes else { throw MacHooServiceError.invalidValue }
        let clipboard = provider
        try await services.runCommand(requiring: .clipboard) {

            try await clipboard.writeText(text)

        }

    }

}

// MARK: - Focus Service

/// Provides declaration- and lifetime-scoped Focus / Do Not Disturb state and transitions (`.focus`).
@MainActor
public struct MacHooFocus {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any FocusCapability { services.context.capabilities.focus }

    /// Exposes the guarded Focus state (`.focus`).
    public var state: MacHooState<FocusStateSnapshot?> {

        let focus = provider
        return services.guardedOptionalState(
            requiring: .focus,
            current: { focus.currentFocus },
            events: focus.onFocusChanged
        )

    }

    /// Returns the latest Focus snapshot, or `nil` when unobserved, inactive, or unauthorized.
    public var current: FocusStateSnapshot? { state.current }

    /// Returns whether a Focus mode is active, or `nil` when unobserved, inactive, or unauthorized.
    public var isActive: Bool? { current?.isActive }

    /// Returns the active Focus display name when provided by the host, or `nil` when absent or redacted.
    public var name: String? { current?.name }

    /// Returns the SF Symbol name for the active Focus mode, or `nil` when unavailable.
    public var symbolName: String? { current?.symbolName }

    // MARK: - Streams

    /// Emits whenever the host publishes a changed Focus snapshot.
    public var changes: MacHooEvents<FocusStateSnapshot> { state.changes.compactMap { $0 } }

    /// Emits when a Focus mode activates or switches to a differently named active Focus mode.
    public var activated: MacHooEvents<FocusStateSnapshot> {

        let state  = self.state
        let source = state.changes
        return MacHooEvents(owner: source.owner) { receive in

            var prior = state.current
            return source.subscribe { next in

                guard let next else { return }
                let old = prior
                prior = next
                guard next.isActive else { return }
                if let old, old.isActive, old.name == next.name { return }
                receive(next)

            }

        }

    }

    /// Emits when Focus transitions from active to inactive.
    public var deactivated: MacHooEvents<FocusStateSnapshot> {

        state.exiting { $0?.isActive == true }.compactMap { $0 }

    }

    /// Emits when a Focus mode whose `name` matches `name` (trimmed, case-insensitive) activates.
    ///
    /// - Parameter name: Focus mode display name. Blank values return an inert stream.
    public func activated(named name: String) -> MacHooEvents<FocusStateSnapshot> {

        let target = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return .inert }
        return activated.filter { snapshot in

            guard let focusName = snapshot.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {

                return false

            }
            return focusName == target

        }

    }

}

// MARK: - Weather Service

/// Provides declaration- and lifetime-scoped weather snapshots and temperature threshold streams.
///
/// Access to cached location data is independent of general system events and outbound networking.
@MainActor
public struct MacHooWeather {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any WeatherCapability { services.context.capabilities.weather }

    /// Exposes the guarded weather snapshot state.
    public var state: MacHooState<WeatherSnapshot?> {

        let weather = provider
        return services.guardedOptionalSignalState(
            requiring: .weather,
            current: { weather.currentWeather },
            events: weather.onWeatherChanged
        )

    }

    /// Returns the latest weather snapshot, or `nil` when unavailable, inactive, or unauthorized.
    public var current: WeatherSnapshot? { state.current }

    /// Projects the last received forecast, including its expiry, from the existing weather stream.
    public var forecast: MacHooState<WeatherForecast?> { state.map { $0?.forecast } }

    /// Returns details that have not expired at the requested instant. No timer or refresh is scheduled.
    public func freshForecast(at date: Date = Date()) -> WeatherForecast? {

        guard let details = current?.forecast, !details.isExpired(asOf: date) else { return nil }
        return details

    }

    /// Returns the observed weather location display name, or `nil`.
    public var locationName: String? { current?.locationName }

    /// Returns the finite temperature in degrees Celsius, or `nil`.
    public var temperatureCelsius: Double? {

        guard let value = current?.temperatureCelsius, value.isFinite else { return nil }
        return value

    }

    /// Returns the finite temperature converted to degrees Fahrenheit, or `nil`.
    public var temperatureFahrenheit: Double? {

        temperatureCelsius.map { ($0 * 9.0 / 5.0) + 32.0 }

    }

    /// Returns the localized short condition summary, or `nil`.
    public var conditionSummary: String? { current?.conditionSummary }

    /// Returns the SF Symbol name describing the weather condition, or `nil`.
    public var conditionSymbol: String? { current?.conditionSymbol }

    /// Returns the timestamp when the weather reading was refreshed, or `nil`.
    public var updatedAt: Date? { current?.updatedAt }

    // MARK: - Streams

    /// Emits whenever the cached weather snapshot updates or clears.
    public var changes: MacHooEvents<WeatherSnapshot?> { state.changes }

    /// Emits when the observed temperature crosses strictly below `celsius`.
    ///
    /// - Parameter celsius: Finite temperature threshold in degrees Celsius.
    public func temperatureBelow(_ celsius: Double) -> MacHooEvents<WeatherSnapshot> {

        guard celsius.isFinite else { return .inert }
        return state.entering { snapshot in

            guard let snapshot, snapshot.temperatureCelsius.isFinite else { return false }
            return snapshot.temperatureCelsius < celsius

        }
        .compactMap { $0 }

    }

    /// Emits when the observed temperature crosses strictly above `celsius`.
    ///
    /// - Parameter celsius: Finite temperature threshold in degrees Celsius.
    public func temperatureAbove(_ celsius: Double) -> MacHooEvents<WeatherSnapshot> {

        guard celsius.isFinite else { return .inert }
        return state.entering { snapshot in

            guard let snapshot, snapshot.temperatureCelsius.isFinite else { return false }
            return snapshot.temperatureCelsius > celsius

        }
        .compactMap { $0 }

    }

}

// MARK: - Calendar Service

/// Provides declaration- and lifetime-scoped calendar snapshots and pure time-window queries (`.calendar`).
///
/// Time-window queries evaluate on demand against a supplied timestamp without scheduling background timers.
@MainActor
public struct MacHooCalendar {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any CalendarCapability { services.context.capabilities.calendar }

    /// Exposes the guarded upcoming calendar event list state (`.calendar`).
    public var events: MacHooState<[CalendarEventSummary]> {

        let calendar = provider
        return services.guardedState(
            requiring: .calendar,
            fallback: [],
            current: { calendar.upcomingEvents },
            events: calendar.onEventsChanged
        )

    }

    /// Returns the latest upcoming calendar event summaries, or `[]` when inactive or unauthorized.
    public var upcoming: [CalendarEventSummary] { events.current }

    /// Emits whenever the host refreshes the upcoming calendar event list.
    public var changes: MacHooEvents<[CalendarEventSummary]> { events.changes }

    // MARK: - Deterministic Queries

    /// Returns events currently in progress at `now`, ordered by start date, end date, and identifier.
    ///
    /// - Parameter now: Evaluation timestamp; defaults to `.now`.
    public func ongoingEvents(at now: Date = .now) -> [CalendarEventSummary] {

        Self.sortEvents(upcoming.filter { $0.startDate <= now && $0.endDate > now })

    }

    /// Returns the earliest event starting strictly after `now`, or `nil` when none exists.
    ///
    /// - Parameters:
    ///   - now: Evaluation timestamp; defaults to `.now`.
    ///   - includeAllDay: When `false`, skips all-day events; defaults to `true`.
    public func nextEvent(
        at now: Date = .now,
        includeAllDay: Bool = true
    ) -> CalendarEventSummary? {

        Self.resolveNextEvent(in: upcoming, at: now, includeAllDay: includeAllDay)

    }

    /// Returns upcoming events starting within `(now...(now + interval)]`.
    ///
    /// - Parameters:
    ///   - interval: Positive finite lookahead window in seconds. Non-positive or non-finite values return `[]`.
    ///   - now: Evaluation timestamp; defaults to `.now`.
    ///   - includeAllDay: When `false`, skips all-day events; defaults to `true`.
    public func events(
        within interval: TimeInterval,
        at now: Date = .now,
        includeAllDay: Bool = true
    ) -> [CalendarEventSummary] {

        guard interval.isFinite, interval > 0 else { return [] }
        let cutoff = now.addingTimeInterval(interval)
        let matching = upcoming.filter { event in

            (includeAllDay || !event.isAllDay) && event.startDate > now && event.startDate <= cutoff

        }
        return Self.sortEvents(matching)

    }

    /// Returns the earliest ongoing or upcoming event carrying a validated `http`/`https` meeting URL.
    ///
    /// Unsafe URL schemes (such as `file:` or `javascript:`) are rejected and skipped.
    ///
    /// - Parameter now: Evaluation timestamp; defaults to `.now`.
    ///
    /// - Returns: A tuple pairing the event and validated meeting `URL`, or `nil`.
    public func nextMeeting(at now: Date = .now) -> (event: CalendarEventSummary, url: URL)? {

        let candidates = Self.sortEvents(upcoming.filter { $0.endDate > now })
        for event in candidates {

            guard let raw = event.meetingURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                (try? MacHooViewNode.validateSafeExternalURL(raw)) != nil,
                let url = URL(string: raw),
                let scheme = url.scheme?.lowercased(),
                scheme == "https" || scheme == "http"
            else {

                continue

            }
            return (event: event, url: url)

        }
        return nil

    }

    /// Emits when the next upcoming event changes in response to host calendar updates.
    ///
    /// - Parameters:
    ///   - now: Closure supplying the evaluation timestamp on each calendar update; defaults to `{ .now }`.
    ///   - includeAllDay: When `false`, skips all-day events; defaults to `true`.
    public func nextEventChanged(
        at now: @escaping @MainActor () -> Date = { .now },
        includeAllDay: Bool = true
    ) -> MacHooEvents<CalendarEventSummary?> {

        events.map { list in

            Self.resolveNextEvent(in: list, at: now(), includeAllDay: includeAllDay)

        }
        .changes

    }

    // MARK: - Private Helpers

    private static func resolveNextEvent(
        in list: [CalendarEventSummary],
        at now: Date,
        includeAllDay: Bool
    ) -> CalendarEventSummary? {

        let future = list.filter { event in

            (includeAllDay || !event.isAllDay) && event.startDate > now

        }
        return sortEvents(future).first

    }

    private static func sortEvents(_ list: [CalendarEventSummary]) -> [CalendarEventSummary] {

        list.sorted { lhs, rhs in

            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            if lhs.endDate != rhs.endDate { return lhs.endDate < rhs.endDate }
            return lhs.id < rhs.id

        }

    }

}
