import Foundation
import MacHooSDK

// MARK: - Scenario Models

/// Groups deterministic simulator scenarios by functional capability domain.
public enum SimulatorScenarioCategory: String, CaseIterable, Sendable, Hashable {

    /// Media playback, queue, lyrics, and transport readback scenarios.
    case media

    /// Audio output route and volume/mute scenarios.
    case audio

    /// Battery, Low Power Mode, and thermal pressure scenarios.
    case power

    /// Connected Bluetooth, USB, and Thunderbolt accessory scenarios.
    case devices

    /// Clipboard, active application, and Focus desktop scenarios.
    case desktop

    /// Calendar and schedule scenarios.
    case productivity

    /// Network reachability and VPN connectivity scenarios.
    case system

    /// Upstream provider loss and graceful nil/empty recovery scenarios.
    case resilience

    /// Host display environment, screen lock, display sleep, and session lifecycle scenarios.
    case lifecycle

    /// Human-readable category label for menus and documentation.
    public var displayName: String {

        switch self {
        case .media:        "Media"
        case .audio:        "Audio"
        case .power:        "Power"
        case .devices:      "Devices"
        case .desktop:      "Desktop"
        case .productivity: "Productivity"
        case .system:       "System"
        case .resilience:   "Resilience"
        case .lifecycle:    "Lifecycle"
        }

    }

}

/// Represents a single deterministic typed `HostEventPayload` emitted as part of a scenario.
public struct SimulatorScenarioStep: Sendable, Hashable {

    // MARK: - Properties

    /// The `HostEventKind` discriminator transmitted on the wire.
    public let kind: HostEventKind

    /// Concise non-sensitive structural label describing this step.
    public let label: String

    /// The deterministic ISO-8601 JSON-encoded `HostEventPayload` dispatched over IPC.
    public let payload: HostEventPayload

    // MARK: - Initialization

    /// Creates a deterministic scenario step.
    ///
    /// - Parameters:
    ///   - kind: Wire event discriminator.
    ///   - label: Safe structural step label.
    ///   - payload: Encoded `HostEventPayload` ready for `MacHooIPCServer.broadcastEvent(_:)`.
    public init(kind: HostEventKind, label: String, payload: HostEventPayload) {

        self.kind    = kind
        self.label   = label
        self.payload = payload

    }

}

/// Describes a named deterministic simulator scenario exercising typed public `MacHooSDK` events over IPC.
public struct SimulatorScenarioDescriptor: Sendable, Hashable, Identifiable {

    // MARK: - Properties

    /// Canonical CLI and API identifier (for example `"media"`, `"sleep-lock"`, `"provider-loss"`).
    public let id: String

    /// Alternative accepted names resolved by `SimulatorScenarioCatalog.canonicalID(for:)`.
    public let aliases: [String]

    /// Concise human-readable title displayed in simulator menus.
    public let title: String

    /// Functional capability category.
    public let category: SimulatorScenarioCategory

    /// Short summary describing which public event sequence the scenario emits.
    public let summary: String

    /// Ordered `HostEventKind` discriminators dispatched when this scenario runs.
    public let eventKinds: [HostEventKind]

    /// Explicit disclosure when any related wire message cannot be sent by `MacHooIPCServer`.
    public let limitationNote: String?

    // MARK: - Initialization

    /// Creates a scenario descriptor.
    public init(
        id: String,
        aliases: [String] = [],
        title: String,
        category: SimulatorScenarioCategory,
        summary: String,
        eventKinds: [HostEventKind],
        limitationNote: String? = nil
    ) {

        self.id             = id
        self.aliases        = aliases
        self.title          = title
        self.category       = category
        self.summary        = summary
        self.eventKinds     = eventKinds
        self.limitationNote = limitationNote

    }

}

/// Captures the outcome of executing a named scenario on `MacHooSimulatorModel`.
public struct SimulatorScenarioResult: Sendable, Hashable {

    // MARK: - Properties

    /// Canonical scenario identifier (or raw requested ID when unknown).
    public let scenarioID: String

    /// Indicates whether all scenario steps encoded and dispatched cleanly.
    public let succeeded: Bool

    /// Number of typed `HostEventPayload` frames dispatched over `MacHooIPCServer`.
    public let eventsDispatched: Int

    /// Ordered `HostEventKind` discriminators emitted during execution.
    public let eventKinds: [HostEventKind]

    /// Optional sanitized failure explanation when `succeeded` is `false`.
    public let errorMessage: String?

    /// Timestamp when the scenario completed.
    public let executedAt: Date

    // MARK: - Initialization

    /// Creates a scenario execution result.
    public init(
        scenarioID: String,
        succeeded: Bool,
        eventsDispatched: Int,
        eventKinds: [HostEventKind],
        errorMessage: String? = nil,
        executedAt: Date = Date()
    ) {

        self.scenarioID       = scenarioID
        self.succeeded        = succeeded
        self.eventsDispatched = eventsDispatched
        self.eventKinds       = eventKinds
        self.errorMessage     = errorMessage
        self.executedAt       = executedAt

    }

}

// MARK: - Scenario Catalog

/// Provides deterministic, synthetic named IPC scenarios covering all supported public host event domains.
///
/// All scenarios use fixed reference timestamps (`referenceEpoch`) and synthetic RFC 5737 / `example.invalid`
/// fixture values so repeated runs produce byte-identical payloads without reading real user data.
public enum SimulatorScenarioCatalog {

    // MARK: - Deterministic Reference Clock

    /// Fixed UTC reference epoch (`2026-01-01T00:00:00Z`) used by all scenario fixtures for deterministic encoding.
    public static let referenceEpoch: Double = 1_767_225_600

    private static var referenceDate: Date { Date(timeIntervalSince1970: referenceEpoch) }

    // MARK: - Catalog Listing

    /// Ordered list shared by the CLI and the simulator.
    public static let all: [SimulatorScenarioDescriptor] = [
        SimulatorScenarioDescriptor(
            id: "preview",
            aliases: ["blank", "notch-activity", "floating-card", "menu-bar", "settings"],
            title: "Preview Environment",
            category: .lifecycle,
            summary: "Supplies the selected surface, camera clearance, and motion preference.",
            eventKinds: [.environmentChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "media-playing",
            title: "Playback, Lyrics and Output",
            category: .media,
            summary: "Supplies a playing track, word-timed lyrics, and the active audio route.",
            eventKinds: [.mediaPlayback, .mediaLyrics, .audioDeviceChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "automation",
            title: "Launcher Query",
            category: .desktop,
            summary: "Sends a deterministic query to the extension's launcher provider.",
            eventKinds: [.launcherQuery]
        ),
        SimulatorScenarioDescriptor(
            id: "media",
            title: "Media Playing (Wire 1.7)",
            category: .media,
            summary: "Broadcasts a rich wire 1.7 MediaPlaybackSnapshot with session, track, capabilities, and lossless flags.",
            eventKinds: [.mediaPlayback]
        ),
        SimulatorScenarioDescriptor(
            id: "queue",
            title: "Media Queue",
            category: .media,
            summary: "Broadcasts a MediaPlaybackSnapshot populated with three deterministic upcoming queue items.",
            eventKinds: [.mediaPlayback]
        ),
        SimulatorScenarioDescriptor(
            id: "lyrics",
            title: "Word-Timed Lyrics",
            category: .media,
            summary: "Broadcasts matching MediaPlaybackSnapshot and word-timed MediaLyricsSnapshot with romanization.",
            eventKinds: [.mediaPlayback, .mediaLyrics]
        ),
        SimulatorScenarioDescriptor(
            id: "output",
            title: "Audio Output Routes",
            category: .audio,
            summary: "Broadcasts AudioDeviceSnapshot containing three selectable wire 1.7 output routes.",
            eventKinds: [.audioDeviceChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "play",
            title: "Playback State & Readback",
            category: .media,
            summary: "Transitions media playback from playing to paused with discontinuity bump and confirmed MediaCommandResult.",
            eventKinds: [.mediaPlayback, .mediaPlayback, .mediaCommandResult]
        ),
        SimulatorScenarioDescriptor(
            id: "volume",
            title: "Volume & Mute Transitions",
            category: .audio,
            summary: "Steps output volume, engages mute, and aligns playback volume across AudioDeviceSnapshot and MediaPlaybackSnapshot.",
            eventKinds: [.audioDeviceChanged, .audioDeviceChanged, .mediaPlayback]
        ),
        SimulatorScenarioDescriptor(
            id: "battery",
            title: "Battery Discharge & Charge",
            category: .power,
            summary: "Broadcasts low-battery discharging followed by external power charging SystemBatterySnapshot events.",
            eventKinds: [.batteryChanged, .batteryChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "devices",
            title: "Connected Accessories",
            category: .devices,
            summary: "Broadcasts deterministic Bluetooth and USB ConnectedDeviceSnapshot accessories.",
            eventKinds: [.devicesChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "clipboard",
            title: "Synthetic Clipboard Entry",
            category: .desktop,
            summary: "Broadcasts a synthetic non-sensitive ClipboardEntrySnapshot (payload redacted in inspector telemetry).",
            eventKinds: [.clipboardChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "calendar",
            title: "Upcoming Calendar Events",
            category: .productivity,
            summary: "Broadcasts deterministic timed and all-day CalendarEventSummary fixtures.",
            eventKinds: [.calendarChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "app",
            title: "Active Application Switch",
            category: .desktop,
            summary: "Broadcasts frontmost ActiveAppSnapshot transitions between windowed and full-screen synthetic apps.",
            eventKinds: [.activeAppChanged, .activeAppChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "focus",
            title: "Focus Mode Active",
            category: .desktop,
            summary: "Broadcasts an active FocusStateSnapshot followed by structured Focus metadata.",
            eventKinds: [.focusChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "weather",
            title: "Cached Weather Snapshot",
            category: .desktop,
            summary: "Delivers current conditions, one hourly forecast and a daily range for a simulated location.",
            eventKinds: [.weather]
        ),
        SimulatorScenarioDescriptor(
            id: "connectivity",
            title: "Network & VPN Transitions",
            category: .system,
            summary: "Exercises Wi-Fi online, VPN connected, VPN dropped, and offline NetworkStatusSnapshot transitions.",
            eventKinds: [.networkChanged, .vpnChanged, .vpnChanged, .networkChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "power",
            aliases: ["desktop-widget"],
            title: "Low Power & Thermal Pressure",
            category: .power,
            summary: "Broadcasts Low Power Mode battery/environment updates alongside serious thermal SystemStatsSnapshot.",
            eventKinds: [.batteryChanged, .environmentChanged, .systemStatsChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "sleep-lock",
            aliases: ["sleep_lock", "sleep/lock", "sleep", "lock"],
            title: "Sleep & Screen Lock Cycle",
            category: .lifecycle,
            summary: "Broadcasts screen lock, display sleep, display wake, and screen unlock transitions.",
            eventKinds: [.screenLockChanged, .displaySleepChanged, .displaySleepChanged, .screenLockChanged]
        ),
        SimulatorScenarioDescriptor(
            id: "provider-loss",
            aliases: ["provider_loss", "provider loss"],
            title: "Upstream Provider Loss",
            category: .resilience,
            summary: "Clears media, lyrics, audio output routes, VPN, weather, devices, calendar, and network reachability.",
            eventKinds: [
                .mediaPlayback, .mediaLyrics, .audioDeviceChanged, .vpnChanged,
                .weather, .devicesChanged, .calendarChanged, .networkChanged
            ]
        ),
        SimulatorScenarioDescriptor(
            id: "lifecycle",
            title: "Host Environment & Session Lifecycle",
            category: .lifecycle,
            summary: "Transitions display surface kind, Reduced Motion, screen lock, and display sleep over real IPC.",
            eventKinds: [
                .environmentChanged, .environmentChanged, .screenLockChanged,
                .displaySleepChanged, .displaySleepChanged, .screenLockChanged, .environmentChanged
            ],
            limitationNote: "Host-initiated lifecycle.hibernateNotice is unavailable because MacHooIPCServer does not expose a public hibernation dispatch method."
        )
    ]

    // MARK: - Lookup

    /// Resolves a raw scenario name or alias to its canonical scenario identifier, or `nil` if unknown.
    ///
    /// - Parameter raw: User-supplied scenario identifier or alias (case-insensitive).
    ///
    /// - Returns: The canonical `SimulatorScenarioDescriptor.id`, or `nil` if no match exists.
    public static func canonicalID(for raw: String) -> String? {

        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }

        for descriptor in all {

            if descriptor.id == normalized { return descriptor.id }
            if descriptor.aliases.contains(normalized) { return descriptor.id }

        }
        return nil

    }

    /// Returns the scenario descriptor matching `raw` (by canonical ID or alias), or `nil` if unknown.
    ///
    /// - Parameter raw: Canonical scenario identifier or alias.
    ///
    /// - Returns: Matching `SimulatorScenarioDescriptor`, or `nil`.
    public static func scenario(named raw: String) -> SimulatorScenarioDescriptor? {

        guard let id = canonicalID(for: raw) else { return nil }
        return all.first { $0.id == id }

    }

    // MARK: - Deterministic Event Builders

    /// Builds the ordered, deterministic `HostEventPayload` steps for `scenarioID`.
    ///
    /// - Parameters:
    ///   - scenarioID: Canonical identifier or alias from `SimulatorScenarioCatalog`.
    ///   - surfaceKind: Active simulator surface kind used for environment-aware scenarios.
    ///   - prefersReducedMotion: Active Reduced Motion setting used for environment-aware scenarios.
    ///
    /// - Returns: Ordered deterministic `SimulatorScenarioStep` values ready for `MacHooIPCServer.broadcastEvent(_:)`.
    ///
    /// - Throws: `SimulatorLaunchOptionsError.unknownScenario` if `scenarioID` is unrecognized, or any JSON encoding error.
    public static func buildSteps(
        for scenarioID: String,
        surfaceKind: NotchSurfaceKind = .dynamicIsland,
        prefersReducedMotion: Bool = false
    ) throws -> [SimulatorScenarioStep] {

        guard let canonical = canonicalID(for: scenarioID) else {

            throw SimulatorLaunchOptionsError.unknownScenario(scenarioID)

        }

        let cutout: CameraCutoutMetrics = surfaceKind == .dynamicIsland ? .standardPill : .none

        switch canonical {
        case "preview":
            let environment = HostEnvironmentInfo(
                surfaceKind: surfaceKind,
                cameraCutout: cutout,
                prefersReducedMotion: prefersReducedMotion,
                appearance: .dark,
                isLowPowerMode: false
            )
            return [try makeStep(kind: .environmentChanged, label: "preview.environment", value: environment)]
        case "media-playing":
            return try buildSteps(for: "lyrics") + buildSteps(for: "output")
        case "automation":
            let query = LauncherQueryEvent(queryID: "sim-query-1", query: "sample")
            return [try makeStep(kind: .launcherQuery, label: "automation.query", value: query)]
        case "media":
            let playback = makeBasePlayback(
                isPlaying: true,
                elapsed: 42,
                playbackRate: 1.0,
                discontinuitySequence: 1,
                volume: 0.72,
                queue: nil
            )
            return [try makeStep(kind: .mediaPlayback, label: "media.playing", value: playback)]

        case "queue":
            let queue = [
                MediaQueueItem(id: "sim-q-1", title: "Track Two", artist: "Simulator Trio", album: "Fixture Session", duration: 198),
                MediaQueueItem(id: "sim-q-2", title: "Track Three", artist: "Simulator Trio", album: "Fixture Session", duration: 245),
                MediaQueueItem(id: "sim-q-3", title: "Track Four", artist: "Simulator Quartet", album: "Fixture Session", duration: 176)
            ]
            let playback = makeBasePlayback(
                isPlaying: true,
                elapsed: 58,
                playbackRate: 1.0,
                discontinuitySequence: 1,
                volume: 0.72,
                queue: queue
            )
            return [try makeStep(kind: .mediaPlayback, label: "media.queue", value: playback)]

        case "lyrics":
            let playback = makeBasePlayback(
                isPlaying: true,
                elapsed: 12,
                playbackRate: 1.0,
                discontinuitySequence: 1,
                volume: 0.72,
                queue: nil
            )
            let lyrics = MediaLyricsSnapshot(
                trackID: "sim-track-01",
                lines: [
                    MacHooTimedLyricLine(
                        id: "sim-line-1",
                        startSeconds: 0,
                        endSeconds: 18,
                        text: "Deterministic simulator lyric one",
                        romanization: "de-ter-mi-nis-tic one",
                        words: [
                            MacHooTimedLyricWord(text: "Deterministic", startSeconds: 0, endSeconds: 6),
                            MacHooTimedLyricWord(text: "simulator", startSeconds: 6, endSeconds: 12),
                            MacHooTimedLyricWord(text: "lyric", startSeconds: 12, endSeconds: 15),
                            MacHooTimedLyricWord(text: "one", startSeconds: 15, endSeconds: 18)
                        ]
                    ),
                    MacHooTimedLyricLine(
                        id: "sim-line-2",
                        startSeconds: 18,
                        endSeconds: 36,
                        text: "Word timed span two",
                        romanization: "word timed span two",
                        words: [
                            MacHooTimedLyricWord(text: "Word", startSeconds: 18, endSeconds: 22),
                            MacHooTimedLyricWord(text: "timed", startSeconds: 22, endSeconds: 27),
                            MacHooTimedLyricWord(text: "span", startSeconds: 27, endSeconds: 31),
                            MacHooTimedLyricWord(text: "two", startSeconds: 31, endSeconds: 36)
                        ]
                    ),
                    MacHooTimedLyricLine(
                        id: "sim-line-3",
                        startSeconds: 36,
                        endSeconds: 54,
                        text: "Closing chorus line",
                        romanization: nil,
                        words: [
                            MacHooTimedLyricWord(text: "Closing", startSeconds: 36, endSeconds: 42),
                            MacHooTimedLyricWord(text: "chorus", startSeconds: 42, endSeconds: 48),
                            MacHooTimedLyricWord(text: "line", startSeconds: 48, endSeconds: 54)
                        ]
                    )
                ],
                hasRomanization: true
            )
            return [
                try makeStep(kind: .mediaPlayback, label: "lyrics.track", value: playback),
                try makeStep(kind: .mediaLyrics, label: "lyrics.timed", value: lyrics)
            ]

        case "output":
            let snapshot = makeOutputSnapshot(currentID: "sim-out-studio", volume: 0.68, isMuted: false)
            return [try makeStep(kind: .audioDeviceChanged, label: "output.routes", value: snapshot)]

        case "play":
            let playing = makeBasePlayback(
                isPlaying: true,
                elapsed: 42,
                playbackRate: 1.0,
                discontinuitySequence: 1,
                volume: 0.72,
                queue: nil
            )
            let paused = makeBasePlayback(
                isPlaying: false,
                elapsed: 48,
                playbackRate: 0.0,
                discontinuitySequence: 2,
                volume: 0.72,
                queue: nil
            )
            let confirmed = MediaCommandResult(
                requestID: "sim-cmd-play-1",
                status: .confirmed,
                activeTrackID: "sim-track-01",
                confirmedSnapshot: paused
            )
            return [
                try makeStep(kind: .mediaPlayback, label: "play.playing", value: playing),
                try makeStep(kind: .mediaPlayback, label: "play.paused", value: paused),
                try makeStep(kind: .mediaCommandResult, label: "play.readback", value: confirmed)
            ]

        case "volume":
            let stepped = makeOutputSnapshot(currentID: "sim-out-studio", volume: 0.35, isMuted: false)
            let muted   = makeOutputSnapshot(currentID: "sim-out-studio", volume: 0.0, isMuted: true)
            let media   = makeBasePlayback(
                isPlaying: true,
                elapsed: 42,
                playbackRate: 1.0,
                discontinuitySequence: 1,
                volume: 0.35,
                queue: nil
            )
            return [
                try makeStep(kind: .audioDeviceChanged, label: "volume.step", value: stepped),
                try makeStep(kind: .audioDeviceChanged, label: "volume.mute", value: muted),
                try makeStep(kind: .mediaPlayback, label: "volume.mediaSync", value: media)
            ]

        case "battery":
            let low      = SystemBatterySnapshot(percentage: 18, isCharging: false, isLowPowerMode: false)
            let charging = SystemBatterySnapshot(percentage: 22, isCharging: true, isLowPowerMode: false)
            return [
                try makeStep(kind: .batteryChanged, label: "battery.low", value: low),
                try makeStep(kind: .batteryChanged, label: "battery.charging", value: charging)
            ]

        case "devices":
            let devices = [
                ConnectedDeviceSnapshot(id: "sim-dev-buds", name: "Studio Pods", kind: "headphones", batteryPercentage: 88, isCharging: false),
                ConnectedDeviceSnapshot(id: "sim-dev-kbd", name: "Wireless Keyboard", kind: "keyboard", batteryPercentage: 64, isCharging: true),
                ConnectedDeviceSnapshot(id: "sim-dev-mouse", name: "Wireless Mouse", kind: "mouse", batteryPercentage: 41, isCharging: false),
                ConnectedDeviceSnapshot(id: "sim-dev-dock", name: "Thunderbolt Dock", kind: "thunderbolt", batteryPercentage: nil, isCharging: false)
            ]
            return [try makeStep(kind: .devicesChanged, label: "devices.connected", value: devices)]

        case "clipboard":
            let entry = ClipboardEntrySnapshot(
                text: "https://example.invalid/machoo-sim-sample",
                sourceBundleID: "com.example.simulator",
                observedAt: referenceDate
            )
            return [try makeStep(kind: .clipboardChanged, label: "clipboard.synthetic", value: entry)]

        case "calendar":
            let events = [
                CalendarEventSummary(
                    id: "sim-cal-1",
                    title: "Architecture Review",
                    startDate: referenceDate.addingTimeInterval(900),
                    endDate: referenceDate.addingTimeInterval(2_700),
                    isAllDay: false,
                    meetingURL: "https://example.invalid/meet/sim-review"
                ),
                CalendarEventSummary(
                    id: "sim-cal-2",
                    title: "Release Freeze",
                    startDate: referenceDate,
                    endDate: referenceDate.addingTimeInterval(86_400),
                    isAllDay: true,
                    meetingURL: nil
                )
            ]
            return [try makeStep(kind: .calendarChanged, label: "calendar.upcoming", value: events)]

        case "app":
            let editor = ActiveAppSnapshot(
                bundleID: "com.example.editor",
                localizedName: "Simulator Editor",
                windowTitle: "Workspace",
                isFullScreen: false
            )
            let browser = ActiveAppSnapshot(
                bundleID: "com.example.browser",
                localizedName: "Simulator Browser",
                windowTitle: "Documentation",
                isFullScreen: true
            )
            return [
                try makeStep(kind: .activeAppChanged, label: "app.windowed", value: editor),
                try makeStep(kind: .activeAppChanged, label: "app.fullscreen", value: browser)
            ]

        case "focus":
            let focus = FocusStateSnapshot(isActive: true, name: "Deep Work", symbolName: "moon.fill")
            return [try makeStep(kind: .focusChanged, label: "focus.active", value: focus)]

        case "weather":
            let weather = WeatherSnapshot(
                locationName: "Cupertino",
                temperatureCelsius: 20.0,
                conditionSymbol: "sun.max.fill",
                conditionSummary: "Clear",
                updatedAt: referenceDate,
                forecast: WeatherForecast(
                    timeZoneIdentifier: "America/Los_Angeles",
                    expiresAt: referenceDate.addingTimeInterval(3_600),
                    highCelsius: 23, lowCelsius: 12,
                    hourly: [.init(
                        date: referenceDate.addingTimeInterval(3_600),
                        temperatureCelsius: 19, conditionSymbol: "sun.max.fill", precipitationChancePercent: 5
                    )],
                    daily: [.init(
                        date: referenceDate.addingTimeInterval(-16 * 3_600),
                        lowCelsius: 12, highCelsius: 23, conditionSymbol: "sun.max.fill"
                    )]
                )
            )
            return [try makeStep(kind: .weather, label: "weather.clear", value: weather)]

        case "connectivity":
            let online = NetworkStatusSnapshot(
                isOnline: true,
                interfaceKind: .wifi,
                networkName: "Simulator-WiFi",
                hasInternetReachability: true,
                isExpensive: false
            )
            let vpnConnected: VPNSnapshot? = VPNSnapshot(
                id: "sim-vpn-1",
                name: "Simulator VPN",
                state: .connected,
                serverAddress: "203.0.113.10",
                connectedSince: referenceDate
            )
            let vpnDropped: VPNSnapshot? = VPNSnapshot(
                id: "sim-vpn-1",
                name: "Simulator VPN",
                state: .dropped,
                serverAddress: "203.0.113.10",
                connectedSince: nil
            )
            let offline = NetworkStatusSnapshot(
                isOnline: false,
                interfaceKind: .none,
                networkName: nil,
                hasInternetReachability: false,
                isExpensive: false
            )
            return [
                try makeStep(kind: .networkChanged, label: "connectivity.wifiOnline", value: online),
                try makeStep(kind: .vpnChanged, label: "connectivity.vpnConnected", value: vpnConnected),
                try makeStep(kind: .vpnChanged, label: "connectivity.vpnDropped", value: vpnDropped),
                try makeStep(kind: .networkChanged, label: "connectivity.offline", value: offline)
            ]

        case "power":
            let battery = SystemBatterySnapshot(percentage: 14, isCharging: false, isLowPowerMode: true)
            let env = HostEnvironmentInfo(
                surfaceKind: surfaceKind,
                cameraCutout: cutout,
                prefersReducedMotion: prefersReducedMotion,
                appearance: .dark,
                isLowPowerMode: true
            )
            let stats = SystemStatsSnapshot(
                cpuPercent: 86,
                memoryUsedMB: 11_200,
                memoryTotalMB: 16_384,
                thermalState: "serious",
                sampledAt: referenceDate
            )
            return [
                try makeStep(kind: .batteryChanged, label: "power.lowPowerBattery", value: battery),
                try makeStep(kind: .environmentChanged, label: "power.lowPowerEnv", value: env),
                try makeStep(kind: .systemStatsChanged, label: "power.thermalSerious", value: stats)
            ]

        case "sleep-lock":
            return [
                try makeStep(kind: .screenLockChanged, label: "sleepLock.locked", value: true),
                try makeStep(kind: .displaySleepChanged, label: "sleepLock.asleep", value: true),
                try makeStep(kind: .displaySleepChanged, label: "sleepLock.awake", value: false),
                try makeStep(kind: .screenLockChanged, label: "sleepLock.unlocked", value: false)
            ]

        case "provider-loss":
            let nilMedia: MediaPlaybackSnapshot? = nil
            let nilLyrics: MediaLyricsSnapshot?  = nil
            let emptyAudio = AudioDeviceSnapshot(outputDeviceName: "", volume: 0, isMuted: true, outputDevices: [])
            let nilVPN: VPNSnapshot?             = nil
            let nilWeather: WeatherSnapshot?     = nil
            let emptyDevices: [ConnectedDeviceSnapshot] = []
            let emptyCalendar: [CalendarEventSummary]   = []
            let offline = NetworkStatusSnapshot(
                isOnline: false,
                interfaceKind: .none,
                networkName: nil,
                hasInternetReachability: false,
                isExpensive: false
            )
            return [
                try makeStep(kind: .mediaPlayback, label: "providerLoss.media", value: nilMedia),
                try makeStep(kind: .mediaLyrics, label: "providerLoss.lyrics", value: nilLyrics),
                try makeStep(kind: .audioDeviceChanged, label: "providerLoss.audioOutput", value: emptyAudio),
                try makeStep(kind: .vpnChanged, label: "providerLoss.vpn", value: nilVPN),
                try makeStep(kind: .weather, label: "providerLoss.weather", value: nilWeather),
                try makeStep(kind: .devicesChanged, label: "providerLoss.devices", value: emptyDevices),
                try makeStep(kind: .calendarChanged, label: "providerLoss.calendar", value: emptyCalendar),
                try makeStep(kind: .networkChanged, label: "providerLoss.network", value: offline)
            ]

        case "lifecycle":
            let notchEnv = HostEnvironmentInfo(
                surfaceKind: .hardwareNotch,
                cameraCutout: .none,
                prefersReducedMotion: false,
                appearance: .dark,
                isLowPowerMode: false
            )
            let islandReducedEnv = HostEnvironmentInfo(
                surfaceKind: .dynamicIsland,
                cameraCutout: .standardPill,
                prefersReducedMotion: true,
                appearance: .dark,
                isLowPowerMode: false
            )
            let restoredEnv = HostEnvironmentInfo(
                surfaceKind: surfaceKind,
                cameraCutout: cutout,
                prefersReducedMotion: prefersReducedMotion,
                appearance: .dark,
                isLowPowerMode: false
            )
            return [
                try makeStep(kind: .environmentChanged, label: "lifecycle.hardwareNotch", value: notchEnv),
                try makeStep(kind: .environmentChanged, label: "lifecycle.islandReducedMotion", value: islandReducedEnv),
                try makeStep(kind: .screenLockChanged, label: "lifecycle.screenLock", value: true),
                try makeStep(kind: .displaySleepChanged, label: "lifecycle.displaySleep", value: true),
                try makeStep(kind: .displaySleepChanged, label: "lifecycle.displayWake", value: false),
                try makeStep(kind: .screenLockChanged, label: "lifecycle.screenUnlock", value: false),
                try makeStep(kind: .environmentChanged, label: "lifecycle.restored", value: restoredEnv)
            ]

        default:
            throw SimulatorLaunchOptionsError.unknownScenario(scenarioID)
        }

    }

    // MARK: - Private Fixture Builders

    private static func makeStep<T: Encodable>(
        kind: HostEventKind,
        label: String,
        value: T
    ) throws -> SimulatorScenarioStep {

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // Sort keys so repeated runs of any scenario produce byte-identical JSON payloads.
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        let payload = HostEventPayload(kind: kind, targetPluginID: nil, data: data)
        return SimulatorScenarioStep(kind: kind, label: label, payload: payload)

    }

    private static func makeBasePlayback(
        isPlaying: Bool,
        elapsed: TimeInterval,
        playbackRate: Double,
        discontinuitySequence: UInt64,
        volume: Double,
        queue: [MediaQueueItem]?
    ) -> MediaPlaybackSnapshot {

        MediaPlaybackSnapshot(
            isPlaying: isPlaying,
            title: "Midnight Groove",
            artist: "Simulator Trio",
            album: "Fixture Session",
            duration: 214,
            elapsed: elapsed,
            artworkData: nil,
            artworkMotionReference: "sim-motion-track-01",
            trackID: "sim-track-01",
            clockAnchorEpoch: referenceEpoch,
            playbackRate: playbackRate,
            discontinuitySequence: discontinuitySequence,
            isLossless: true,
            isDolbyAtmos: false,
            repeatMode: .off,
            isShuffled: false,
            isFavorite: true,
            volume: volume,
            activeOutputDeviceID: "sim-out-studio",
            queue: queue,
            sessionID: "sim-session-01",
            isHiResLossless: true,
            isExplicit: false,
            canSeek: true,
            canFavorite: true,
            canRepeat: true,
            canShuffle: true
        )

    }

    private static func makeOutputSnapshot(
        currentID: String,
        volume: Double,
        isMuted: Bool
    ) -> AudioDeviceSnapshot {

        let routes = [
            AudioDeviceSnapshot.Output(id: "sim-out-speakers", name: "Built-in Speakers", isCurrent: currentID == "sim-out-speakers"),
            AudioDeviceSnapshot.Output(id: "sim-out-studio", name: "Studio Monitor", isCurrent: currentID == "sim-out-studio"),
            AudioDeviceSnapshot.Output(id: "sim-out-headphones", name: "Studio Pods", isCurrent: currentID == "sim-out-headphones")
        ]
        let currentName = routes.first(where: \.isCurrent)?.name ?? "Studio Monitor"
        return AudioDeviceSnapshot(
            outputDeviceName: currentName,
            volume: volume,
            isMuted: isMuted,
            outputDevices: routes
        )

    }

}
