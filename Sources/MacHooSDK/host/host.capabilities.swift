import Foundation

/// Owned connection token returned by `MacHooSignal.connect(_:)`.
///
/// Calling `disconnect()` is idempotent, and dropping the last reference disconnects automatically.
@MainActor
public final class MacHooSubscription {

    private nonisolated(unsafe) var onDisconnect: (@MainActor @Sendable () -> Void)?

    public init(onDisconnect: @escaping @MainActor @Sendable () -> Void) {

        self.onDisconnect = onDisconnect

    }

    deinit {

        guard let callback = onDisconnect else { return }
        onDisconnect = nil
        if Thread.isMainThread {

            MainActor.assumeIsolated { callback() }

        } else {

            Task { @MainActor in callback() }

        }

    }

    /// Cancels this subscription so no further callbacks begin for it.
    public func disconnect() {

        guard let callback = onDisconnect else { return }
        onDisconnect = nil
        callback()

    }

}

/// Main-actor multicast signal with deterministic delivery order, reentrant-safe emission,
/// and automatic disconnect when a consumer's `MacHooSubscription` is released.
@MainActor
public final class MacHooSignal<Value: Sendable> {

    private struct Listener {

        let id: UInt64
        let oneShot: Bool
        let handler: @MainActor (Value) -> Void

    }

    private var nextID: UInt64 = 0
    private var listeners: [Listener] = []

    public init() {}

    /// Number of currently connected listeners.
    public var listenerCount: Int { listeners.count }

    /// Subscribes to future values emitted by this signal.
    @discardableResult
    public func connect(_ handler: @escaping @MainActor (Value) -> Void) -> MacHooSubscription {

        register(oneShot: false, handler: handler)

    }

    /// Subscribes to at most one future value, disconnecting atomically before invoking `handler`.
    @discardableResult
    public func connectOnce(_ handler: @escaping @MainActor (Value) -> Void) -> MacHooSubscription {

        register(oneShot: true, handler: handler)

    }

    /// Emits `value` to all listeners that were connected when emission started.
    public func emit(_ value: Value) {

        let snapshot = listeners
        for entry in snapshot {

            guard let index = listeners.firstIndex(where: { $0.id == entry.id }) else {

                // Listener disconnected during an earlier callback in this emission.
                continue

            }

            if entry.oneShot {

                listeners.remove(at: index)

            }

            entry.handler(value)

        }

    }

    /// Disconnects every active listener.
    public func removeAll() {

        listeners.removeAll()

    }

    private func register(
        oneShot: Bool,
        handler: @escaping @MainActor (Value) -> Void
    ) -> MacHooSubscription {

        nextID &+= 1
        let id = nextID
        listeners.append(Listener(id: id, oneShot: oneShot, handler: handler))

        return MacHooSubscription { [weak self] in
            self?.listeners.removeAll { $0.id == id }
        }

    }

}

// MARK: - System Events Capability

/// State transition emitted when the host observes a Caps Lock toggle.
public struct CapsLockEvent: Sendable, Hashable, Codable {

    /// `true` when Caps Lock is currently engaged.
    public let isEnabled: Bool

    /// Timestamp when the host observed the transition.
    public let observedAt: Date

    public init(isEnabled: Bool, observedAt: Date = Date()) {

        self.isEnabled  = isEnabled
        self.observedAt = observedAt

    }

}

/// Power and battery snapshot exposed by the host.
public struct SystemBatterySnapshot: Sendable, Hashable, Codable {

    /// Charge percentage in `0...100`.
    public let percentage: Int

    /// `true` when connected to external power.
    public let isCharging: Bool

    /// `true` when macOS Low Power Mode is active.
    public let isLowPowerMode: Bool

    public init(percentage: Int, isCharging: Bool, isLowPowerMode: Bool = false) {

        self.percentage     = max(0, min(100, percentage))
        self.isCharging     = isCharging
        self.isLowPowerMode = isLowPowerMode

    }

}

/// Host-multiplexed system event stream so plugins never install duplicate global OS monitors.
@MainActor
public protocol SystemEventsCapability: AnyObject {

    /// Latest known Caps Lock state, or `nil` if unobserved.
    var isCapsLockEnabled: Bool? { get }

    /// `true` while the macOS session is locked.
    var isScreenLocked: Bool { get }

    /// `true` while the system or displays are asleep.
    var isDisplayAsleep: Bool { get }

    /// Latest battery snapshot, if available.
    var battery: SystemBatterySnapshot? { get }

    /// Emits when Caps Lock transitions on or off.
    var onCapsLockChanged: MacHooSignal<CapsLockEvent> { get }

    /// Emits when the macOS lock state changes (`true` = locked, `false` = unlocked).
    var onScreenLockChanged: MacHooSignal<Bool> { get }

    /// Emits when display sleep state changes (`true` = asleep, `false` = awake).
    var onDisplaySleepChanged: MacHooSignal<Bool> { get }

    /// Emits when battery state changes significantly.
    var onBatteryChanged: MacHooSignal<SystemBatterySnapshot> { get }

}

// MARK: - Notification Bridge Capability

/// Incoming interactive request forwarded by the host's notification bridge
/// (for example, an incoming peer share request, pairing prompt, or consent alert).
public struct NotificationRequestEvent: Sendable, Hashable, Codable, Identifiable {

    /// Host-assigned request identifier used when calling `respond(to:instanceToken:actionID:)`.
    public let id: String

    /// Optional immutable host-issued token binding a specific request instance end-to-end.
    public let instanceToken: String?

    /// Logical channel tag (for example, `"airdrop"`, `"pairing"`, or `"call"`).
    public let channel: String

    /// Primary display title.
    public let title: String

    /// Verbatim prompt or subtitle supplied by the request source.
    public let prompt: String

    /// Optional sender or peer display name.
    public let senderName: String?

    /// Optional verification or pairing code.
    public let code: String?

    /// Optional compressed avatar image bytes (kept in memory only).
    public let avatarData: Data?

    /// Optional compressed preview thumbnail bytes (kept in memory only).
    public let previewData: Data?

    /// Available action identifiers (for example, `"accept"`, `"decline"`).
    public let actionIDs: [String]

    public init(
        id: String,
        instanceToken: String? = nil,
        channel: String,
        title: String,
        prompt: String,
        senderName: String? = nil,
        code: String? = nil,
        avatarData: Data? = nil,
        previewData: Data? = nil,
        actionIDs: [String] = ["accept", "decline"]
    ) {

        self.id            = id
        self.instanceToken = instanceToken
        self.channel       = channel
        self.title         = title
        self.prompt        = prompt
        self.senderName    = senderName
        self.code          = code
        self.avatarData    = avatarData
        self.previewData   = previewData
        self.actionIDs     = actionIDs

    }

}

/// Follow-up code update for an active bridged notification request.
public struct NotificationCodeEvent: Sendable, Hashable, Codable {

    /// Logical channel tag matching the active request.
    public let channel: String

    /// Short human-readable verification or pairing code.
    public let code: String

    public init(channel: String, code: String) {

        self.channel = channel
        self.code    = code

    }

}

/// Host capability mediating interactive system notification cards without granting raw OS accessibility to plugins.
@MainActor
public protocol NotificationBridgeCapability: AnyObject {

    /// Emits when the host intercepts a matching interactive request card.
    var onRequestReceived: MacHooSignal<NotificationRequestEvent> { get }

    /// Emits when an active request updates its confirmation or pairing code.
    var onCodeReceived: MacHooSignal<NotificationCodeEvent> { get }

    /// Asks the host to trigger a safe action (such as `"accept"` or `"decline"`) on the originating request instance.
    func respond(to requestID: String, instanceToken: String?, actionID: String) async throws

    /// Convenience overload omitting `instanceToken` for hosts or tests that do not require per-instance tokens.
    func respond(to requestID: String, actionID: String) async throws

}

public extension NotificationBridgeCapability {

    func respond(to requestID: String, actionID: String) async throws {

        try await respond(to: requestID, instanceToken: nil, actionID: actionID)

    }

}

// MARK: - Transfer Capability

/// Phase reported by the host when an outbound file share or transfer updates.
public enum TransferEventPhase: String, CaseIterable, Sendable, Hashable, Codable {

    case waiting
    case active
    case finished
    case failed
    case declined
    case cancelled

}

/// Outbound transfer status emitted by the host's file shelf or share picker.
public struct TransferEvent: Sendable, Hashable, Codable, Identifiable {

    /// Host-assigned transfer identifier.
    public let id: String

    /// Channel identifier (for example, `"airdrop"` or `"localsend"`).
    public let channel: String

    /// Current transfer lifecycle phase.
    public let phase: TransferEventPhase

    /// Target peer or device name, if known.
    public let peerName: String?

    /// File paths participating in the transfer.
    public let filePaths: [String]

    /// Normalized progress in `0.0...1.0`, when known.
    public let progress: Double?

    /// Optional status prompt or failure reason.
    public let detail: String?

    public init(
        id: String,
        channel: String,
        phase: TransferEventPhase,
        peerName: String? = nil,
        filePaths: [String] = [],
        progress: Double? = nil,
        detail: String? = nil
    ) {

        self.id        = id
        self.channel   = channel
        self.phase     = phase
        self.peerName  = peerName
        self.filePaths = filePaths
        self.progress  = progress
        self.detail    = detail

    }

}

/// Host capability bridging outbound share sessions and safe file reveal actions.
@MainActor
public protocol TransferCapability: AnyObject {

    /// Emits outbound transfer updates originated from the host's file shelf or picker.
    var onOutgoingTransfer: MacHooSignal<TransferEvent> { get }

    /// Reveals a completed file in Finder (no-op in isolated test harnesses).
    func revealFile(at url: URL) async throws

}

// MARK: - Media & Weather Capabilities (Foundation for Lock Screen & Media Plugins)

/// Read-only playback snapshot exposed to plugins such as lock overlays or status widgets.
public struct MediaPlaybackSnapshot: Sendable, Hashable, Codable {

    public let isPlaying: Bool
    public let title: String
    public let artist: String
    public let album: String?
    public let duration: TimeInterval
    public let elapsed: TimeInterval
    public let artworkData: Data?

    public init(
        isPlaying: Bool,
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval = 0,
        elapsed: TimeInterval = 0,
        artworkData: Data? = nil
    ) {

        self.isPlaying   = isPlaying
        self.title       = title
        self.artist      = artist
        self.album       = album
        self.duration    = duration
        self.elapsed     = elapsed
        self.artworkData = artworkData

    }

}

/// Transport actions a plugin can request from the host's media owner.
public enum MediaTransportCommand: String, CaseIterable, Sendable, Hashable, Codable {

    case playPause
    case nextTrack
    case previousTrack

}

/// Host media playback capability.
@MainActor
public protocol MediaCapability: AnyObject {

    var currentPlayback: MediaPlaybackSnapshot? { get }
    var onPlaybackChanged: MacHooSignal<MediaPlaybackSnapshot?> { get }

    func sendTransportCommand(_ command: MediaTransportCommand) async throws

}

/// Weather snapshot exposed to widgets and overlays.
public struct WeatherSnapshot: Sendable, Hashable, Codable {

    public let locationName: String
    public let temperatureCelsius: Double
    public let conditionSymbol: String
    public let conditionSummary: String
    public let updatedAt: Date

    public init(
        locationName: String,
        temperatureCelsius: Double,
        conditionSymbol: String,
        conditionSummary: String,
        updatedAt: Date = Date()
    ) {

        self.locationName       = locationName
        self.temperatureCelsius = temperatureCelsius
        self.conditionSymbol    = conditionSymbol
        self.conditionSummary   = conditionSummary
        self.updatedAt          = updatedAt

    }

}

/// Host weather capability.
@MainActor
public protocol WeatherCapability: AnyObject {

    var currentWeather: WeatherSnapshot? { get }
    var onWeatherChanged: MacHooSignal<WeatherSnapshot?> { get }

}

/// Subtle haptic feedback styles routed through the host.
public enum HapticFeedbackStyle: String, CaseIterable, Sendable, Hashable, Codable {

    case subtle
    case success
    case warning
    case error

}

/// Host haptic feedback capability.
@MainActor
public protocol HapticsCapability: AnyObject {

    func play(_ style: HapticFeedbackStyle)

}

// MARK: - Aggregated Host Capabilities

/// Typed bundle of host-provided capabilities injected through `MacHooHostContext.capabilities`.
@MainActor
public protocol HostCapabilities: AnyObject {

    var system: any SystemEventsCapability { get }
    var notifications: any NotificationBridgeCapability { get }
    var transfer: any TransferCapability { get }
    var media: any MediaCapability { get }
    var weather: any WeatherCapability { get }
    var haptics: any HapticsCapability { get }
    var vpn: any VPNCapability { get }
    var network: any NetworkCapability { get }
    var drives: any DriveCapability { get }
    var sleepAssertion: any SleepAssertionCapability { get }
    var overlay: any OverlayCapability { get }
    var clipboard: any ClipboardCapability { get }
    var activeApp: any ActiveAppCapability { get }
    var systemStats: any SystemStatsCapability { get }
    var calendar: any CalendarCapability { get }
    var focus: any FocusCapability { get }
    var audioDevice: any AudioDeviceCapability { get }
    var urlRoutes: any URLRouteCapability { get }
    var shortcuts: any ShortcutsCapability { get }
    var surfaces: any SurfacePublishingCapability { get }

}

public extension HostCapabilities {

    var clipboard: any ClipboardCapability { DefaultHostCapabilities.noop }
    var activeApp: any ActiveAppCapability { DefaultHostCapabilities.noop }
    var systemStats: any SystemStatsCapability { DefaultHostCapabilities.noop }
    var calendar: any CalendarCapability { DefaultHostCapabilities.noop }
    var focus: any FocusCapability { DefaultHostCapabilities.noop }
    var audioDevice: any AudioDeviceCapability { DefaultHostCapabilities.noop }
    var urlRoutes: any URLRouteCapability { DefaultHostCapabilities.noop }
    var shortcuts: any ShortcutsCapability { DefaultHostCapabilities.noop }
    var surfaces: any SurfacePublishingCapability { DefaultHostCapabilities.noop }

}

/// Concrete, mutable `HostCapabilities` container usable by both production hosts and IPC runners.
@MainActor
public final class DefaultHostCapabilities:
    HostCapabilities,
    SystemEventsCapability,
    NotificationBridgeCapability,
    TransferCapability,
    MediaCapability,
    WeatherCapability,
    HapticsCapability,
    VPNCapability,
    NetworkCapability,
    DriveCapability,
    SleepAssertionCapability,
    OverlayCapability,
    ClipboardCapability,
    ActiveAppCapability,
    SystemStatsCapability,
    CalendarCapability,
    FocusCapability,
    AudioDeviceCapability,
    URLRouteCapability,
    ShortcutsCapability,
    SurfacePublishingCapability
{

    /// Shared no-op fallback instance for minimal contexts that do not wire capabilities.
    public static let noop = DefaultHostCapabilities()

    public var system: any SystemEventsCapability { self }
    public var notifications: any NotificationBridgeCapability { self }
    public var transfer: any TransferCapability { self }
    public var media: any MediaCapability { self }
    public var weather: any WeatherCapability { self }
    public var haptics: any HapticsCapability { self }
    public var vpn: any VPNCapability { self }
    public var network: any NetworkCapability { self }
    public var drives: any DriveCapability { self }
    public var sleepAssertion: any SleepAssertionCapability { self }
    public var overlay: any OverlayCapability { self }
    public var clipboard: any ClipboardCapability { self }
    public var activeApp: any ActiveAppCapability { self }
    public var systemStats: any SystemStatsCapability { self }
    public var calendar: any CalendarCapability { self }
    public var focus: any FocusCapability { self }
    public var audioDevice: any AudioDeviceCapability { self }
    public var urlRoutes: any URLRouteCapability { self }
    public var shortcuts: any ShortcutsCapability { self }
    public var surfaces: any SurfacePublishingCapability { self }

    // System
    public private(set) var isCapsLockEnabled: Bool?
    public private(set) var isScreenLocked = false
    public private(set) var isDisplayAsleep = false
    public private(set) var battery: SystemBatterySnapshot?
    public let onCapsLockChanged     = MacHooSignal<CapsLockEvent>()
    public let onScreenLockChanged   = MacHooSignal<Bool>()
    public let onDisplaySleepChanged = MacHooSignal<Bool>()
    public let onBatteryChanged      = MacHooSignal<SystemBatterySnapshot>()

    // Notifications
    public let onRequestReceived = MacHooSignal<NotificationRequestEvent>()
    public let onCodeReceived    = MacHooSignal<NotificationCodeEvent>()
    public var onRespondToRequest: (@MainActor (String, String) async throws -> Void)?
    public var onRespondToRequestWithToken: (@MainActor (String, String?, String) async throws -> Void)?

    // Transfer
    public let onOutgoingTransfer = MacHooSignal<TransferEvent>()
    public var onRevealFile: (@MainActor (URL) async throws -> Void)?

    // Media
    public private(set) var currentPlayback: MediaPlaybackSnapshot?
    public let onPlaybackChanged = MacHooSignal<MediaPlaybackSnapshot?>()
    public var onMediaCommand: (@MainActor (MediaTransportCommand) async throws -> Void)?

    // Weather
    public private(set) var currentWeather: WeatherSnapshot?
    public let onWeatherChanged = MacHooSignal<WeatherSnapshot?>()

    // Haptics
    public var onHaptic: (@MainActor (HapticFeedbackStyle) -> Void)?

    // VPN
    public private(set) var currentVPN: VPNSnapshot?
    public let onVPNChanged = MacHooSignal<VPNSnapshot?>()
    public var onRefreshVPN: (@MainActor () async throws -> Void)?

    // Network
    public private(set) var currentNetwork: NetworkStatusSnapshot?
    public let onNetworkChanged = MacHooSignal<NetworkStatusSnapshot>()

    // Drives
    public let onDriveEvent = MacHooSignal<MountedDriveEvent>()
    public var onEjectDrive: (@MainActor (String) async throws -> Void)?
    public var onEjectDriveWithToken: (@MainActor (String, String?) async throws -> Void)?

    // Sleep Assertions
    public private(set) var activeAssertion: SleepAssertionState?
    public var onAcquireSleepAssertion: (@MainActor (SleepAssertionState) async throws -> Void)?
    public var onReleaseSleepAssertion: (@MainActor (String) async throws -> Void)?

    // Overlays
    public private(set) var activeOverlays: [OverlaySurfaceDescriptor] = []
    public let onOverlayChanged = MacHooSignal<OverlaySurfaceUpdate>()
    public var onPresentOverlay: (@MainActor (OverlaySurfaceDescriptor, [String: String]) async throws -> Void)?
    public var onDismissOverlay: (@MainActor (String) async throws -> Void)?

    // Clipboard
    public private(set) var latestEntry: ClipboardEntrySnapshot?
    public let onClipboardChanged = MacHooSignal<ClipboardEntrySnapshot>()
    public var onWriteClipboard: (@MainActor (String) async throws -> Void)?

    // Active App
    public private(set) var currentApp: ActiveAppSnapshot?
    public let onActiveAppChanged = MacHooSignal<ActiveAppSnapshot>()

    // System Stats
    public private(set) var currentStats: SystemStatsSnapshot?
    public let onStatsChanged = MacHooSignal<SystemStatsSnapshot>()

    // Calendar
    public private(set) var upcomingEvents: [CalendarEventSummary] = []
    public let onEventsChanged = MacHooSignal<[CalendarEventSummary]>()

    // Focus
    public private(set) var currentFocus: FocusStateSnapshot?
    public let onFocusChanged = MacHooSignal<FocusStateSnapshot>()

    // Audio Device
    public private(set) var currentOutput: AudioDeviceSnapshot?
    public let onAudioDeviceChanged = MacHooSignal<AudioDeviceSnapshot>()

    // URL Routes & Shortcuts
    public let onURLRoute = MacHooSignal<URLRouteEvent>()
    public var onRunShortcut: (@MainActor (String, String?) async throws -> Void)?

    // Declarative Surfaces & Automation Contributions
    public let onFileDropped    = MacHooSignal<ShelfFileDropEvent>()
    public let onMCPToolInvoked = MacHooSignal<MCPToolInvocationEvent>()
    public var onPublishSurface: (@MainActor (SurfaceUpsertPayload) async throws -> Void)?
    public var onDismissSurface: (@MainActor (String?, MacHooSurfaceKind?) async throws -> Void)?
    public var onSyncContributions: (@MainActor (ContributionSyncPayload) async throws -> Void)?
    public var onSubmitMCPResult: (@MainActor (MCPToolResultPayload) async throws -> Void)?

    public init() {}

    // MARK: Host Push Helpers

    public func pushCapsLock(_ event: CapsLockEvent) {

        isCapsLockEnabled = event.isEnabled
        onCapsLockChanged.emit(event)

    }

    public func pushScreenLock(_ locked: Bool) {

        isScreenLocked = locked
        onScreenLockChanged.emit(locked)

    }

    public func pushDisplaySleep(_ asleep: Bool) {

        isDisplayAsleep = asleep
        onDisplaySleepChanged.emit(asleep)

    }

    public func pushBattery(_ snapshot: SystemBatterySnapshot) {

        battery = snapshot
        onBatteryChanged.emit(snapshot)

    }

    public func pushNotificationRequest(_ event: NotificationRequestEvent) {

        onRequestReceived.emit(event)

    }

    public func pushNotificationCode(_ event: NotificationCodeEvent) {

        onCodeReceived.emit(event)

    }

    public func pushOutgoingTransfer(_ event: TransferEvent) {

        onOutgoingTransfer.emit(event)

    }

    public func pushMediaPlayback(_ snapshot: MediaPlaybackSnapshot?) {

        currentPlayback = snapshot
        onPlaybackChanged.emit(snapshot)

    }

    public func pushWeather(_ snapshot: WeatherSnapshot?) {

        currentWeather = snapshot
        onWeatherChanged.emit(snapshot)

    }

    public func pushVPN(_ snapshot: VPNSnapshot?) {

        currentVPN = snapshot
        onVPNChanged.emit(snapshot)

    }

    public func pushNetwork(_ snapshot: NetworkStatusSnapshot) {

        currentNetwork = snapshot
        onNetworkChanged.emit(snapshot)

    }

    public func pushDriveEvent(_ event: MountedDriveEvent) {

        onDriveEvent.emit(event)

    }

    public func pushOverlayUpdate(_ update: OverlaySurfaceUpdate) {

        switch update.action {
        case .present, .update:
            activeOverlays.removeAll { $0.id == update.descriptor.id }
            activeOverlays.append(update.descriptor)
        case .dismiss:
            activeOverlays.removeAll { $0.id == update.descriptor.id }
        }
        onOverlayChanged.emit(update)

    }

    // MARK: Capability Actions

    public func respond(to requestID: String, instanceToken: String?, actionID: String) async throws {

        if let onRespondToRequestWithToken {

            try await onRespondToRequestWithToken(requestID, instanceToken, actionID)

        } else if let onRespondToRequest {

            try await onRespondToRequest(requestID, actionID)

        }

    }

    public func respond(to requestID: String, actionID: String) async throws {

        try await respond(to: requestID, instanceToken: nil, actionID: actionID)

    }

    public func revealFile(at url: URL) async throws {

        if let onRevealFile {

            try await onRevealFile(url)

        }

    }

    public func sendTransportCommand(_ command: MediaTransportCommand) async throws {

        if let onMediaCommand {

            try await onMediaCommand(command)

        }

    }

    public func play(_ style: HapticFeedbackStyle) {

        onHaptic?(style)

    }

    public func refreshVPNStatus() async throws {

        if let onRefreshVPN {

            try await onRefreshVPN()

        }

    }

    public func ejectDrive(volumeUUID: String, connectionToken: String?) async throws {

        if let onEjectDriveWithToken {

            try await onEjectDriveWithToken(volumeUUID, connectionToken)

        } else if let onEjectDrive {

            try await onEjectDrive(volumeUUID)

        }

    }

    public func ejectDrive(volumeUUID: String) async throws {

        try await ejectDrive(volumeUUID: volumeUUID, connectionToken: nil)

    }

    public func acquireAssertion(_ state: SleepAssertionState) async throws {

        activeAssertion = state
        if let onAcquireSleepAssertion {

            try await onAcquireSleepAssertion(state)

        }

    }

    public func releaseAssertion(id assertionID: String) async throws {

        if activeAssertion?.assertionID == assertionID {

            activeAssertion = nil

        }
        if let onReleaseSleepAssertion {

            try await onReleaseSleepAssertion(assertionID)

        }

    }

    public func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, metadata: [String: String]) async throws {

        activeOverlays.removeAll { $0.id == descriptor.id }
        activeOverlays.append(descriptor)
        onOverlayChanged.emit(OverlaySurfaceUpdate(descriptor: descriptor, action: .present, metadata: metadata))

        if let onPresentOverlay {

            try await onPresentOverlay(descriptor, metadata)

        }

    }

    public func dismissOverlay(id surfaceID: String) async throws {

        let removed = activeOverlays.first { $0.id == surfaceID }
        activeOverlays.removeAll { $0.id == surfaceID }

        if let removed {

            onOverlayChanged.emit(OverlaySurfaceUpdate(descriptor: removed, action: .dismiss))

        }
        if let onDismissOverlay {

            try await onDismissOverlay(surfaceID)

        }

    }

    public func pushClipboard(_ entry: ClipboardEntrySnapshot) {

        latestEntry = entry
        onClipboardChanged.emit(entry)

    }

    public func writeText(_ text: String) async throws {

        if let onWriteClipboard { try await onWriteClipboard(text) }

    }

    public func pushActiveApp(_ app: ActiveAppSnapshot) {

        currentApp = app
        onActiveAppChanged.emit(app)

    }

    public func pushSystemStats(_ stats: SystemStatsSnapshot) {

        currentStats = stats
        onStatsChanged.emit(stats)

    }

    public func pushCalendarEvents(_ events: [CalendarEventSummary]) {

        upcomingEvents = events
        onEventsChanged.emit(events)

    }

    public func pushFocus(_ focus: FocusStateSnapshot) {

        currentFocus = focus
        onFocusChanged.emit(focus)

    }

    public func pushAudioDevice(_ audio: AudioDeviceSnapshot) {

        currentOutput = audio
        onAudioDeviceChanged.emit(audio)

    }

    public func pushURLRoute(_ route: URLRouteEvent) {

        onURLRoute.emit(route)

    }

    public func runShortcut(named name: String, input: String?) async throws {

        if let onRunShortcut { try await onRunShortcut(name, input) }

    }

    public func pushFileDrop(_ event: ShelfFileDropEvent) {

        onFileDropped.emit(event)

    }

    public func pushMCPInvocation(_ event: MCPToolInvocationEvent) {

        onMCPToolInvoked.emit(event)

    }

    public func publishSurface(_ surface: SurfaceUpsertPayload) async throws {

        try surface.validate()
        if let onPublishSurface { try await onPublishSurface(surface) }

    }

    public func dismissSurface(id surfaceID: String?, kind: MacHooSurfaceKind?) async throws {

        if let onDismissSurface { try await onDismissSurface(surfaceID, kind) }

    }

    public func syncContributions(_ payload: ContributionSyncPayload) async throws {

        try payload.validate()
        if let onSyncContributions { try await onSyncContributions(payload) }

    }

    public func submitMCPResult(_ result: MCPToolResultPayload) async throws {

        try result.validate()
        if let onSubmitMCPResult { try await onSubmitMCPResult(result) }

    }

}
