import Foundation
import MacHooUI

// MARK: - Signals & Subscriptions

/// Represents an owned connection token returned by `MacHooSignal.connect(_:)` or `MacHooSignal.connectOnce(_:)`.
///
/// Calling `disconnect()` is idempotent, and releasing the last strong reference disconnects automatically.
@MainActor
public final class MacHooSubscription {

    // MARK: - Properties

    // SAFETY: Swift's `deinit` is still nonisolated on macOS 14 targets even on a `@MainActor`
    // class. Reading and nil-ing `onDisconnect` from `deinit` is race-free solely because ARC
    // guarantees zero live references remain when `deinit` executes.
    private nonisolated(unsafe) var onDisconnect: (@MainActor @Sendable () -> Void)?

    // MARK: - Lifecycle

    /// Creates a subscription token backed by a disconnect handler.
    ///
    /// - Parameter onDisconnect: The closure invoked at most once when the subscription cancels or deallocates.
    public init(onDisconnect: @escaping @MainActor @Sendable () -> Void) {

        self.onDisconnect = onDisconnect

    }

    deinit {

        guard let callback = onDisconnect else { return }
        onDisconnect = nil
        // Detach synchronously when already on the main thread so dropping a token inside a
        // `@MainActor` scope never lets one zombie emission sneak in on the next RunLoop turn;
        // hop via `Task` off-main to avoid tripping Swift 6's executor isolation trap.
        if Thread.isMainThread {

            MainActor.assumeIsolated { callback() }

        } else {

            Task { @MainActor in callback() }

        }

    }

    // MARK: - Public API

    func onFinish(_ finish: @escaping @MainActor @Sendable () -> Void) {

        guard let previous = onDisconnect else { finish(); return }
        onDisconnect = { previous(); finish() }

    }

    /// Cancels this subscription so no further callbacks begin for it.
    public func disconnect() {

        guard let callback = onDisconnect else { return }
        onDisconnect = nil
        callback()

    }

}

/// Delivers typed values to main-actor listeners in deterministic registration order.
///
/// Emissions snapshot active listeners for reentrancy safety, and each registration disconnects
/// automatically when its `MacHooSubscription` token is released.
@MainActor
public final class MacHooSignal<Value: Sendable> {

    // MARK: - Private Types

    private struct Listener {

        let id: UInt64
        let oneShot: Bool
        let handler: @MainActor (Value) -> Void

    }

    // MARK: - Properties

    fileprivate private(set) var nextID: UInt64 = 0
    private var listeners: [Listener] = []
    private var deliveryRevision: UInt64 = 0

    /// The number of currently connected listeners.
    public var listenerCount: Int { listeners.count }

    // MARK: - Lifecycle

    /// Creates an empty multicast signal with no connected listeners.
    public init() {}

    // MARK: - Public API

    /// Subscribes `handler` to all future values emitted by this signal.
    ///
    /// - Parameter handler: The main-actor callback invoked for each emitted value.
    ///
    /// - Returns: A `MacHooSubscription` token that retains the registration until disconnected or deallocated.
    @discardableResult
    public func connect(_ handler: @escaping @MainActor (Value) -> Void) -> MacHooSubscription {

        register(oneShot: false, handler: handler)

    }

    /// Subscribes `handler` to at most one future value, disconnecting atomically before invocation.
    ///
    /// - Parameter handler: The main-actor callback invoked once on the next emission.
    ///
    /// - Returns: A `MacHooSubscription` token that can cancel the registration before emission.
    @discardableResult
    public func connectOnce(_ handler: @escaping @MainActor (Value) -> Void) -> MacHooSubscription {

        register(oneShot: true, handler: handler)

    }

    /// Emits `value` to all listeners that were connected when emission started.
    ///
    /// Listeners registered during delivery do not receive the in-flight event, and listeners
    /// disconnected by earlier callbacks are skipped.
    ///
    /// - Parameter value: The payload delivered to each active listener.
    public func emit(_ value: Value) {

        deliver(value, whileCurrent: { true })

    }

    /// Preserve upstream invalidation while a shared service fans out to multiple consumers.
    func forward(to target: MacHooSignal<Value>) -> MacHooSubscription {

        connect { [weak self, weak target] value in

            guard let self else { return }
            let revision = deliveryRevision
            target?.deliver(value, whileCurrent: { self.deliveryRevision == revision })

        }

    }

    fileprivate func deliver(_ value: Value, after registration: UInt64? = nil, whileCurrent: () -> Bool) {

        // Snapshot first, then re-verify membership per entry: callbacks routinely mutate this
        // signal reentrantly (disconnecting peers, adding listeners, or firing nested emissions).
        let revision = deliveryRevision
        let snapshot = listeners
        for entry in snapshot {

            if let registration, entry.id <= registration { continue }
            guard revision == deliveryRevision, whileCurrent() else { return }
            guard let index = listeners.firstIndex(where: { $0.id == entry.id }) else {

                continue

            }

            // Remove one-shot listeners BEFORE invoking `handler` so a reentrant `emit(_:)`
            // inside the callback cannot double-fire them.
            if entry.oneShot {

                listeners.remove(at: index)

            }

            entry.handler(value)

        }

    }

    /// Stops a synchronous delivery that lost its authority without dropping future subscriptions.
    func invalidateDelivery() {

        deliveryRevision &+= 1

    }

    /// Only state snapshots supersede an interrupted value. Ordinary nested events retain their ordering.
    func replaceSnapshot(_ value: Value) {

        invalidateDelivery()
        emit(value)

    }

    /// Disconnects every currently registered listener.
    public func removeAll() {

        listeners.removeAll()

    }

    // MARK: - Private Helpers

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

/// Represents a state transition emitted when the host observes a Caps Lock toggle.
public struct CapsLockEvent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Indicates whether Caps Lock is currently engaged.
    public let isEnabled: Bool

    /// The timestamp when the host observed the transition.
    public let observedAt: Date

    // MARK: - Lifecycle

    /// Creates a Caps Lock state transition event.
    ///
    /// - Parameters:
    ///   - isEnabled: `true` if Caps Lock is engaged.
    ///   - observedAt: The observation timestamp; defaults to the current date.
    public init(isEnabled: Bool, observedAt: Date = Date()) {

        self.isEnabled  = isEnabled
        self.observedAt = observedAt

    }

}

/// Represents a power and battery snapshot exposed by the host.
public struct SystemBatterySnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The battery charge percentage clamped to `0...100`.
    public let percentage: Int

    /// Indicates active charging. A plugged-in battery can be full or temporarily paused.
    public let isCharging: Bool

    /// Indicates whether macOS Low Power Mode is currently active.
    public let isLowPowerMode: Bool

    /// The external power connection reported by the provider, or nil for older hosts.
    public let isPlugged: Bool?

    /// The provider's unrounded charge fraction, when consistent with the display percentage.
    public let chargeFraction: Double?

    /// Estimated seconds until empty while discharging, or nil when the estimate is unavailable.
    public let timeRemainingSeconds: TimeInterval?

    /// Uses the charging flag as the conservative fallback for hosts without adapter information.
    public var isOnExternalPower: Bool { isCharging || isPlugged == true }

    // MARK: - Lifecycle

    /// Creates a battery snapshot, clamping `percentage` to `0...100`.
    ///
    /// - Parameters:
    ///   - percentage: The charge percentage reported by the power source.
    ///   - isCharging: Whether the battery is actively charging.
    ///   - isLowPowerMode: `true` when Low Power Mode is enabled; defaults to `false`.
    public init(percentage: Int, isCharging: Bool, isLowPowerMode: Bool = false) {

        self.init(percentage: percentage, isCharging: isCharging, isLowPowerMode: isLowPowerMode, isPlugged: nil)

    }

    /// Creates a snapshot with explicit external power and optional measurements from a single reading.
    public init(
        percentage: Int, isCharging: Bool, isLowPowerMode: Bool = false, isPlugged: Bool?,
        chargeFraction: Double? = nil, timeRemainingSeconds: TimeInterval? = nil
    ) {

        let percent = max(0, min(100, percentage))
        self.percentage     = percent
        self.isCharging     = isCharging
        self.isLowPowerMode = isLowPowerMode
        self.isPlugged      = isPlugged
        self.chargeFraction = chargeFraction.flatMap {

            (0...1).contains($0) && ($0 * 100).rounded() == Double(percent) ? $0 : nil

        }
        self.timeRemainingSeconds = timeRemainingSeconds.flatMap {

            isPlugged != true && !isCharging && $0.isFinite && $0 > 0 ? $0 : nil

        }

    }

    /// Decodes legacy and extended power events through the same normalization as local samples.
    public init(from decoder: any Decoder) throws {

        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            percentage: values.decode(Int.self, forKey: .percentage),
            isCharging: values.decode(Bool.self, forKey: .isCharging),
            isLowPowerMode: values.decode(Bool.self, forKey: .isLowPowerMode),
            isPlugged: values.decodeIfPresent(Bool.self, forKey: .isPlugged),
            chargeFraction: values.decodeIfPresent(Double.self, forKey: .chargeFraction),
            timeRemainingSeconds: values.decodeIfPresent(TimeInterval.self, forKey: .timeRemainingSeconds)
        )

    }

}

/// Provides a host-multiplexed system event stream so plugins never install duplicate global OS monitors.
@MainActor
public protocol SystemEventsCapability: AnyObject {

    /// The latest known Caps Lock state, or `nil` if unobserved.
    var isCapsLockEnabled: Bool? { get }

    /// Indicates whether the macOS session is currently locked.
    var isScreenLocked: Bool { get }

    /// Indicates whether the system or displays are currently asleep.
    var isDisplayAsleep: Bool { get }

    /// The latest battery snapshot, or `nil` if unavailable.
    var battery: SystemBatterySnapshot? { get }

    /// Emits when Caps Lock transitions on or off.
    var onCapsLockChanged: MacHooSignal<CapsLockEvent> { get }

    /// Emits when the macOS lock state changes (`true` when locked, `false` when unlocked).
    var onScreenLockChanged: MacHooSignal<Bool> { get }

    /// Emits when display sleep state changes (`true` when asleep, `false` when awake).
    var onDisplaySleepChanged: MacHooSignal<Bool> { get }

    /// Emits when battery state changes significantly.
    var onBatteryChanged: MacHooSignal<SystemBatterySnapshot> { get }

    /// Requests that the host open a validated external URL (`https`, `http`, `mailto`, or `machoo`).
    ///
    /// - Parameter url: Safe URL to open via the host workspace.
    func openURL(_ url: URL) async throws

    /// Requests that the host launch or activate an installed application by reverse-DNS bundle identifier.
    ///
    /// - Parameter bundleID: Reverse-DNS macOS bundle identifier (for example `"com.apple.Calendar"`).
    func openApplication(bundleID: String) async throws

}

// MARK: - SystemEventsCapability Defaults

public extension SystemEventsCapability {

    /// Default no-op fallback preserving source compatibility for custom host conformers.
    func openURL(_ url: URL) async throws {}

    /// Default no-op fallback preserving source compatibility for custom host conformers.
    func openApplication(bundleID: String) async throws {}

}

// MARK: - Notification Bridge Capability

/// Represents an incoming interactive request forwarded by the host's notification bridge.
///
/// Typical sources include incoming peer share prompts, pairing dialogs, and consent alerts.
public struct NotificationRequestEvent: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// The host-assigned request identifier used when calling `respond(to:instanceToken:actionID:)`.
    public let id: String

    /// The optional immutable host-issued token binding a specific request instance end-to-end.
    public let instanceToken: String?

    /// The logical channel tag, such as `"airdrop"`, `"pairing"`, or `"call"`.
    public let channel: String

    /// The primary display title for the request.
    public let title: String

    /// The verbatim prompt or subtitle supplied by the request source.
    public let prompt: String

    /// The optional sender or peer display name.
    public let senderName: String?

    /// The optional verification or pairing code.
    public let code: String?

    /// The optional compressed avatar image bytes kept in memory only.
    public let avatarData: Data?

    /// The optional compressed preview thumbnail bytes kept in memory only.
    public let previewData: Data?

    /// The available action identifiers, such as `"accept"` and `"decline"`.
    public let actionIDs: [String]

    // MARK: - Lifecycle

    /// Creates a bridged notification request event.
    ///
    /// - Parameters:
    ///   - id: The host-assigned request identifier.
    ///   - instanceToken: An optional per-instance token binding responses to this exact prompt.
    ///   - channel: The logical notification channel tag.
    ///   - title: The primary display title.
    ///   - prompt: The prompt body or subtitle text.
    ///   - senderName: An optional sender or peer name.
    ///   - code: An optional verification or pairing code.
    ///   - avatarData: Optional compressed avatar image data.
    ///   - previewData: Optional compressed preview thumbnail data.
    ///   - actionIDs: The supported response action identifiers; defaults to `["accept", "decline"]`.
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

/// Represents a follow-up code update for an active bridged notification request.
public struct NotificationCodeEvent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The logical channel tag matching the active request.
    public let channel: String

    /// The short human-readable verification or pairing code.
    public let code: String

    // MARK: - Lifecycle

    /// Creates a follow-up notification code event.
    ///
    /// - Parameters:
    ///   - channel: The logical channel tag for the active request.
    ///   - code: The verification or pairing code.
    public init(channel: String, code: String) {

        self.channel = channel
        self.code    = code

    }

}

/// Mediates interactive system notification cards without granting raw OS accessibility to plugins.
@MainActor
public protocol NotificationBridgeCapability: AnyObject {

    /// Emits when the host intercepts a matching interactive request card.
    var onRequestReceived: MacHooSignal<NotificationRequestEvent> { get }

    /// Emits when an active request updates its confirmation or pairing code.
    var onCodeReceived: MacHooSignal<NotificationCodeEvent> { get }

    /// Requests that the host trigger a safe action on the originating notification instance.
    ///
    /// - Parameters:
    ///   - requestID: The identifier of the bridged request to answer.
    ///   - instanceToken: The per-instance token from `NotificationRequestEvent.instanceToken`, or `nil`
    ///     when the host does not enforce token binding.
    ///   - actionID: The action identifier to invoke, such as `"accept"` or `"decline"`.
    ///
    /// - Throws: Any host or IPC error if the action is rejected or fails to dispatch.
    func respond(to requestID: String, instanceToken: String?, actionID: String) async throws

    /// Requests that the host trigger an action without specifying an `instanceToken`.
    ///
    /// - Parameters:
    ///   - requestID: The identifier of the bridged request to answer.
    ///   - actionID: The action identifier to invoke.
    ///
    /// - Throws: Any host or IPC error if the action is rejected or fails to dispatch.
    func respond(to requestID: String, actionID: String) async throws

    /// Requests that the host post a local user notification on behalf of this plugin.
    ///
    /// - Parameter request: Validated local notification request payload.
    func postNotification(_ request: LocalNotificationRequest) async throws

}

// MARK: - NotificationBridgeCapability Defaults

public extension NotificationBridgeCapability {

    /// Forwards an untokenized notification response to `respond(to:instanceToken:actionID:)` with `nil`.
    ///
    /// - Parameters:
    ///   - requestID: The identifier of the bridged request to answer.
    ///   - actionID: The action identifier to invoke.
    ///
    /// - Throws: Any error thrown by `respond(to:instanceToken:actionID:)`.
    func respond(to requestID: String, actionID: String) async throws {

        try await respond(to: requestID, instanceToken: nil, actionID: actionID)

    }

    /// Default no-op fallback preserving source compatibility for custom host conformers.
    func postNotification(_ request: LocalNotificationRequest) async throws {}

}

// MARK: - Transfer Capability

/// Describes the lifecycle phase of an outbound file share or peer transfer.
public enum TransferEventPhase: String, CaseIterable, Sendable, Hashable, Codable {

    /// Waiting for peer discovery or recipient acceptance.
    case waiting

    /// Actively transmitting file payloads.
    case active

    /// Completed successfully.
    case finished

    /// Terminated with a transport or filesystem error.
    case failed

    /// Rejected by the remote recipient.
    case declined

    /// Aborted by the local user or host before completion.
    case cancelled

}

/// Represents an outbound transfer status update emitted by the host's file shelf or share picker.
public struct TransferEvent: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// The host-assigned transfer identifier.
    public let id: String

    /// The transfer channel identifier, such as `"airdrop"` or `"localsend"`.
    public let channel: String

    /// The current transfer lifecycle phase.
    public let phase: TransferEventPhase

    /// The target peer or device name, or `nil` when unknown.
    public let peerName: String?

    /// The file paths participating in the transfer.
    public let filePaths: [String]

    /// The normalized progress in `0.0...1.0`, or `nil` when indeterminate.
    public let progress: Double?

    /// The optional status prompt or failure explanation.
    public let detail: String?

    // MARK: - Lifecycle

    /// Creates an outbound transfer event.
    ///
    /// - Parameters:
    ///   - id: The host-assigned transfer identifier.
    ///   - channel: The transfer channel identifier.
    ///   - phase: The current lifecycle phase.
    ///   - peerName: The target peer name, or `nil` if unknown.
    ///   - filePaths: The file paths included in the transfer.
    ///   - progress: The normalized transfer progress, or `nil` if indeterminate.
    ///   - detail: An optional status message or failure reason.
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

/// Bridges outbound share sessions and safe file reveal actions through the host.
@MainActor
public protocol TransferCapability: AnyObject {

    /// Emits outbound transfer updates originated from the host's file shelf or picker.
    var onOutgoingTransfer: MacHooSignal<TransferEvent> { get }

    /// Reveals a completed file in Finder (a no-op in isolated test harnesses).
    ///
    /// - Parameter url: The file URL to select in Finder.
    ///
    /// - Throws: Any host or IPC error if the reveal request fails.
    func revealFile(at url: URL) async throws

}

// MARK: - Media Capability

/// Represents a read-only media playback snapshot exposed to plugins such as overlays and widgets.
public struct MediaPlaybackSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Optional stable host-assigned track identifier used to correlate commands and detect track changes.
    public let trackID: String?

    /// Indicates whether playback is actively progressing.
    public let isPlaying: Bool

    /// The track or media item title.
    public let title: String

    /// The primary artist or creator name.
    public let artist: String

    /// The optional album or collection name.
    public let album: String?

    /// The total item duration in seconds.
    public let duration: TimeInterval

    /// The current playback position in seconds at `clockAnchorEpoch` (when set).
    public let elapsed: TimeInterval

    /// Optional Unix epoch timestamp when `elapsed` was sampled, enabling zero-IPC local clock progression.
    public let clockAnchorEpoch: Double?

    /// Playback speed multiplier (`1.0` for normal speed, `0.0` when paused).
    public let playbackRate: Double?

    /// Monotonic counter incremented on seeks or timeline discontinuities so local clocks resync immediately.
    public let discontinuitySequence: UInt64?

    /// The optional compressed artwork image bytes kept in memory only (host-bounded size).
    public let artworkData: Data?

    /// Optional opaque host reference for animated/motion artwork (for example a stream or cache key).
    public let artworkMotionReference: String?

    /// Indicates whether the active track is playing in Lossless audio quality.
    public let isLossless: Bool?

    /// Indicates whether the active track is playing in Spatial Audio / Dolby Atmos.
    public let isDolbyAtmos: Bool?

    /// Optional active repeat mode reported by the media controller.
    public let repeatMode: MediaRepeatMode?

    /// Optional shuffle state reported by the media controller.
    public let isShuffled: Bool?

    /// Optional favorite/loved status for the current track.
    public let isFavorite: Bool?

    /// Optional player output volume (`0.0...1.0`).
    public let volume: Double?

    /// Optional active audio output device identifier.
    public let activeOutputDeviceID: String?

    /// Optional upcoming queue items exposed by the active player.
    public let queue: [MediaQueueItem]?

    /// Use with expectedSessionID. Optional flags describe the provider, never an authorization grant.
    public let sessionID: String?
    public let isHiResLossless: Bool?
    public let isExplicit: Bool?
    public let canSeek: Bool?
    public let canFavorite: Bool?
    public let canRepeat: Bool?
    public let canShuffle: Bool?

    /// Indicates whether the host is actively loading artwork for the current track so views can
    /// preserve the outgoing cover instead of flashing a placeholder.
    public let isArtworkLoading: Bool?

    /// Indicates whether the host's media provider is running a coordinated crossfade/mix transition.
    public let isArtworkTransitionActive: Bool?

    /// Indicates whether the active queue supports reordering items.
    public let canMoveQueue: Bool?

    // MARK: - Lifecycle

    /// Creates a media playback snapshot.
    ///
    /// - Parameters:
    ///   - isPlaying: `true` if media is actively playing.
    ///   - title: The media title.
    ///   - artist: The artist or creator name.
    ///   - album: An optional album name.
    ///   - duration: The total duration in seconds; defaults to `0`.
    ///   - elapsed: The elapsed playback time in seconds; defaults to `0`.
    ///   - artworkData: Optional compressed artwork image data.
    ///   - artworkMotionReference: Optional opaque host reference for animated/motion artwork.
    ///   - trackID: Optional stable track identifier for command correlation and change detection.
    ///   - clockAnchorEpoch: Optional Unix epoch timestamp anchoring `elapsed` for zero-IPC clock ticks.
    ///   - playbackRate: Optional playback rate multiplier.
    ///   - discontinuitySequence: Optional seek/discontinuity counter.
    ///   - isLossless: Optional Lossless badge flag.
    ///   - isDolbyAtmos: Optional Dolby Atmos badge flag.
    ///   - repeatMode: Optional active repeat mode.
    ///   - isShuffled: Optional shuffle toggle state.
    ///   - isFavorite: Optional track favorite state.
    ///   - volume: Optional normalized player volume (`0...1`).
    ///   - activeOutputDeviceID: Optional active audio output device identifier.
    ///   - queue: Optional upcoming queue items.
    ///   - sessionID: Optional provider session identifier.
    ///   - isHiResLossless: Optional Hi-Res Lossless badge flag.
    ///   - isExplicit: Optional explicit content flag.
    ///   - canSeek: Optional seek support flag.
    ///   - canFavorite: Optional favorite support flag.
    ///   - canRepeat: Optional repeat support flag.
    ///   - canShuffle: Optional shuffle support flag.
    ///   - isArtworkLoading: Optional flag indicating artwork is currently loading for this track.
    ///   - isArtworkTransitionActive: Optional flag indicating a coordinated media mix transition is active.
    ///   - canMoveQueue: Optional flag indicating queue reordering is supported.
    public init(
        isPlaying: Bool,
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval = 0,
        elapsed: TimeInterval = 0,
        artworkData: Data? = nil,
        artworkMotionReference: String? = nil,
        trackID: String? = nil,
        clockAnchorEpoch: Double? = nil,
        playbackRate: Double? = nil,
        discontinuitySequence: UInt64? = nil,
        isLossless: Bool? = nil,
        isDolbyAtmos: Bool? = nil,
        repeatMode: MediaRepeatMode? = nil,
        isShuffled: Bool? = nil,
        isFavorite: Bool? = nil,
        volume: Double? = nil,
        activeOutputDeviceID: String? = nil,
        queue: [MediaQueueItem]? = nil,
        sessionID: String? = nil,
        isHiResLossless: Bool? = nil,
        isExplicit: Bool? = nil,
        canSeek: Bool? = nil,
        canFavorite: Bool? = nil,
        canRepeat: Bool? = nil,
        canShuffle: Bool? = nil,
        isArtworkLoading: Bool? = nil,
        isArtworkTransitionActive: Bool? = nil,
        canMoveQueue: Bool? = nil
    ) {

        self.trackID                   = trackID
        self.isPlaying                 = isPlaying
        self.title                     = title
        self.artist                    = artist
        self.album                     = album
        self.duration                  = duration
        self.elapsed                   = elapsed
        self.clockAnchorEpoch          = clockAnchorEpoch
        self.playbackRate              = playbackRate
        self.discontinuitySequence     = discontinuitySequence
        self.artworkData               = artworkData
        self.artworkMotionReference    = artworkMotionReference
        self.isLossless                = isLossless
        self.isDolbyAtmos              = isDolbyAtmos
        self.repeatMode                = repeatMode
        self.isShuffled                = isShuffled
        self.isFavorite                = isFavorite
        self.volume                    = volume
        self.activeOutputDeviceID      = activeOutputDeviceID
        self.queue                     = queue
        self.sessionID                 = sessionID
        self.isHiResLossless           = isHiResLossless
        self.isExplicit                = isExplicit
        self.canSeek                   = canSeek
        self.canFavorite               = canFavorite
        self.canRepeat                 = canRepeat
        self.canShuffle                = canShuffle
        self.isArtworkLoading          = isArtworkLoading
        self.isArtworkTransitionActive = isArtworkTransitionActive
        self.canMoveQueue              = canMoveQueue

    }

}

/// Enumerates media transport actions a plugin can request from the host's media owner.
public enum MediaTransportCommand: String, CaseIterable, Sendable, Hashable, Codable {

    /// Toggles between playing and paused states.
    case playPause

    /// Advances to the next track or chapter.
    case nextTrack

    /// Returns to the previous track or restarts the current track.
    case previousTrack

}

/// Provides host-observed media playback state, word-timed lyrics, and confirmed transport control dispatch.
@MainActor
public protocol MediaCapability: AnyObject {

    /// The latest media playback snapshot, or `nil` when no media session is active.
    var currentPlayback: MediaPlaybackSnapshot? { get }

    /// Emits whenever the host's playback snapshot updates or clears.
    var onPlaybackChanged: MacHooSignal<MediaPlaybackSnapshot?> { get }

    /// The latest word-timed lyrics snapshot for the active track, or `nil` when unavailable.
    var currentLyrics: MediaLyricsSnapshot? { get }

    /// Emits whenever word-timed lyrics load, update, or clear on track change.
    var onLyricsChanged: MacHooSignal<MediaLyricsSnapshot?> { get }

    /// Emits confirmed readback results for correlated `MediaCommandRequest` invocations.
    var onCommandResult: MacHooSignal<MediaCommandResult> { get }

    /// Sends a legacy transport command to the host's active media controller.
    ///
    /// - Parameter command: The transport action to trigger.
    ///
    /// - Throws: Any host or IPC error if the command fails to dispatch.
    func sendTransportCommand(_ command: MediaTransportCommand) async throws

    /// Sends a correlated typed `MediaCommandRequest` and awaits confirmed readback without automatic retries.
    ///
    /// - Parameter request: Correlated command request carrying optional `expectedTrackID` guard.
    ///
    /// - Returns: The host's confirmed `MediaCommandResult`.
    func sendCommand(_ request: MediaCommandRequest) async throws -> MediaCommandResult

    /// Requests the host to load (or retry loading) lyrics for the active track on behalf of an open lyrics surface.
    ///
    /// - Parameter forceRetry: Pass `true` to bypass a previous unavailable/failed state and retry resolution.
    func requestLyrics(forceRetry: Bool) async

    /// Releases this surface's active foreground demand for host lyric loading.
    func withdrawLyricsDemand()

}

public extension MediaCapability {

    /// Default `nil` lyrics snapshot for v1.x conformers.
    var currentLyrics: MediaLyricsSnapshot? { nil }

    /// Default no-op lyrics signal for v1.x conformers.
    var onLyricsChanged: MacHooSignal<MediaLyricsSnapshot?> { DefaultHostCapabilities.noop.onLyricsChanged }

    /// Default no-op command readback signal for v1.x conformers.
    var onCommandResult: MacHooSignal<MediaCommandResult> { DefaultHostCapabilities.noop.onCommandResult }

    /// Default no-op lyric demand request for hosts that do not support on-demand lyric fetches.
    func requestLyrics(forceRetry: Bool) async { _ = forceRetry }

    /// Default no-op lyric demand release for hosts that do not track per-surface lyric demand.
    func withdrawLyricsDemand() {}

    /// Default adapter routing basic transport commands through `sendTransportCommand(_:)`.
    func sendCommand(_ request: MediaCommandRequest) async throws -> MediaCommandResult {

        switch request.action {
        case .playPause:
            try await sendTransportCommand(.playPause)
            return MediaCommandResult(
                requestID: request.requestID, status: .timedOut,
                reason: "Legacy transport did not provide confirmed readback."
            )
        case .nextTrack:
            try await sendTransportCommand(.nextTrack)
            return MediaCommandResult(
                requestID: request.requestID, status: .timedOut,
                reason: "Legacy transport did not provide confirmed readback."
            )
        case .previousTrack:
            try await sendTransportCommand(.previousTrack)
            return MediaCommandResult(
                requestID: request.requestID, status: .timedOut,
                reason: "Legacy transport did not provide confirmed readback."
            )
        default:
            return MediaCommandResult(
                requestID: request.requestID,
                status: .rejected,
                reason: "Host media bridge does not support extended command \(request.action)."
            )
        }

    }

}

// MARK: - Weather Capability

/// Represents a weather snapshot exposed to widgets and overlays.
public struct WeatherSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The localized display name of the observed location.
    public let locationName: String

    /// The ambient temperature in degrees Celsius.
    public let temperatureCelsius: Double

    /// The SF Symbol name illustrating the current weather condition.
    public let conditionSymbol: String

    /// The short localized condition summary, such as `"Clear"` or `"Light Rain"`.
    public let conditionSummary: String

    /// The timestamp when the weather reading was refreshed.
    public let updatedAt: Date

    /// Optional details from the same location and observation. Older hosts send current conditions only.
    public let forecast: WeatherForecast?

    // MARK: - Lifecycle

    /// Creates a weather snapshot.
    ///
    /// - Parameters:
    ///   - locationName: The display name of the weather location.
    ///   - temperatureCelsius: The temperature in degrees Celsius.
    ///   - conditionSymbol: The SF Symbol name for the weather condition.
    ///   - conditionSummary: A concise text summary of the condition.
    ///   - updatedAt: The observation timestamp; defaults to the current date.
    public init(
        locationName: String,
        temperatureCelsius: Double,
        conditionSymbol: String,
        conditionSummary: String,
        updatedAt: Date = Date()
    ) {

        self.init(
            locationName: locationName, temperatureCelsius: temperatureCelsius, conditionSymbol: conditionSymbol,
            conditionSummary: conditionSummary, updatedAt: updatedAt, forecast: nil
        )

    }

    /// Creates a snapshot with optional forecast details. Invalid details are omitted as a unit.
    /// Use `WeatherForecast.validate()` first when a diagnostic is required.
    public init(
        locationName: String,
        temperatureCelsius: Double,
        conditionSymbol: String,
        conditionSummary: String,
        updatedAt: Date = Date(),
        forecast: WeatherForecast?
    ) {

        self.locationName       = locationName
        self.temperatureCelsius = temperatureCelsius
        self.conditionSymbol    = conditionSymbol
        self.conditionSummary   = conditionSummary
        self.updatedAt          = updatedAt
        self.forecast           = forecast.flatMap { value in

            (try? value.validate()) == nil ? nil : value

        }

    }

    /// Accepts legacy snapshots. An incompatible optional section must not retain a previous location.
    public init(from decoder: any Decoder) throws {

        let fields = try decoder.container(keyedBy: CodingKeys.self)
        locationName       = try fields.decode(String.self, forKey: .locationName)
        temperatureCelsius = try fields.decode(Double.self, forKey: .temperatureCelsius)
        conditionSymbol    = try fields.decode(String.self, forKey: .conditionSymbol)
        conditionSummary   = try fields.decode(String.self, forKey: .conditionSummary)
        updatedAt          = try fields.decode(Date.self, forKey: .updatedAt)
        forecast           = try? fields.decodeIfPresent(WeatherForecast.self, forKey: .forecast)

    }

}

/// Provides host-observed weather snapshots and change notifications.
@MainActor
public protocol WeatherCapability: AnyObject {

    /// The most recent weather snapshot, or `nil` when unavailable.
    var currentWeather: WeatherSnapshot? { get }

    /// Emits whenever the host updates or clears its cached weather snapshot.
    var onWeatherChanged: MacHooSignal<WeatherSnapshot?> { get }

}

// MARK: - Haptics Capability

/// Enumerates tactile feedback patterns routed through the host's haptic performer.
public enum HapticFeedbackStyle: String, CaseIterable, Sendable, Hashable, Codable {

    /// A light alignment or selection tap.
    case subtle

    /// A confirmatory tactile pulse for completed actions.
    case success

    /// A cautionary tactile pulse signaling attention.
    case warning

    /// A distinct negative tactile pulse for rejected or failed actions.
    case error

}

/// Provides host-mediated trackpad haptic and semantic audio cue feedback for plugins.
@MainActor
public protocol HapticsCapability: AnyObject {

    /// Plays a tactile feedback pattern through the host.
    ///
    /// - Parameter style: The haptic feedback style to perform.
    func play(_ style: HapticFeedbackStyle)

    /// Plays a semantic system audio cue through the host without loading an audio engine inside the plugin.
    ///
    /// - Parameter cue: Semantic sound cue style to play.
    func playSoundCue(_ cue: AudioCueStyle)

}

// MARK: - HapticsCapability Defaults

public extension HapticsCapability {

    /// Default no-op fallback preserving source compatibility for custom host conformers.
    func playSoundCue(_ cue: AudioCueStyle) {}

}

// MARK: - Aggregated Host Capabilities

/// Aggregates all typed host capabilities injected through `MacHooHostContext.capabilities`.
@MainActor
public protocol HostCapabilities: AnyObject {

    /// The host's last permission report, when negotiated by this session.
    var permissionReport: MacHooPermissionReport? { get }

    /// The multiplexed system events capability.
    var system: any SystemEventsCapability { get }

    /// The interactive notification bridge capability.
    var notifications: any NotificationBridgeCapability { get }

    /// The outbound transfer and file reveal capability.
    var transfer: any TransferCapability { get }

    /// The media playback state and transport capability.
    var media: any MediaCapability { get }

    /// The weather snapshot capability.
    var weather: any WeatherCapability { get }

    /// The trackpad haptic feedback capability.
    var haptics: any HapticsCapability { get }

    /// The VPN status capability.
    var vpn: any VPNCapability { get }

    /// The network reachability and interface capability.
    var network: any NetworkCapability { get }

    /// The external drive monitoring and ejection capability.
    var drives: any DriveCapability { get }

    /// The stay-awake sleep assertion capability.
    var sleepAssertion: any SleepAssertionCapability { get }

    /// The standalone overlay surface capability.
    var overlay: any OverlayCapability { get }

    /// The concealed-filtered clipboard capability.
    var clipboard: any ClipboardCapability { get }

    /// The read-only frontmost application capability.
    var activeApp: any ActiveAppCapability { get }

    /// The host-multiplexed system statistics capability.
    var systemStats: any SystemStatsCapability { get }

    /// The read-only calendar summary capability.
    var calendar: any CalendarCapability { get }

    /// The Focus and Do Not Disturb capability.
    var focus: any FocusCapability { get }

    /// The audio output device capability.
    var audioDevice: any AudioDeviceCapability { get }

    /// The custom URL route delivery capability.
    var urlRoutes: any URLRouteCapability { get }

    /// The Apple Shortcuts invocation capability.
    var shortcuts: any ShortcutsCapability { get }

    /// The declarative surface, contribution, and MCP publishing capability.
    var surfaces: any SurfacePublishingCapability { get }

    /// The plugin-scoped macOS Keychain secrets capability.
    var secrets: any SecretsCapability { get }

    /// The host-mediated OAuth2 PKCE authentication capability.
    var oauth: any OAuthCapability { get }

    /// The centralized global hotkey registration capability.
    var hotkeys: any HotkeyCapability { get }

    /// The scoped active-window inspection and snap/tile capability.
    var windowControl: any WindowControlCapability { get }

    /// The host-mediated native file dialog capability.
    var fileDialog: any FileDialogCapability { get }

    /// The read-only connected Bluetooth/USB/Thunderbolt devices capability.
    var devices: any DevicesCapability { get }

    /// The opt-in on-device AI text assist capability.
    var aiAssist: any AIAssistCapability { get }

    /// The typed inter-extension intent broker capability.
    var extensionIntents: any ExtensionIntentsCapability { get }

    /// The host-mediated media catalog, search, artist, and playlist capability.
    var mediaCatalog: any MediaCatalogCapability { get }

    /// The host-owned equalizer, automix, and live spectrum capability.
    var mediaEqualizer: any MediaEqualizerCapability { get }

    /// The host-validated native artwork and animated cover asset capability.
    var mediaArtwork: any MediaArtworkCapability { get }

    /// The rich audio output route and multi-route volume capability.
    var audioRouting: any AudioRoutingCapability { get }

}

// MARK: - HostCapabilities Defaults

public extension HostCapabilities {

    var permissionReport: MacHooPermissionReport? { nil }

    // Default v1.1+ and v2.0 capabilities to the shared no-op instance so existing host conformers
    // stay source-compatible without writing empty stub implementations.

    /// Returns the shared no-op clipboard capability fallback.
    var clipboard: any ClipboardCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op active application capability fallback.
    var activeApp: any ActiveAppCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op system statistics capability fallback.
    var systemStats: any SystemStatsCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op calendar capability fallback.
    var calendar: any CalendarCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op Focus capability fallback.
    var focus: any FocusCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op audio device capability fallback.
    var audioDevice: any AudioDeviceCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op URL route capability fallback.
    var urlRoutes: any URLRouteCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op Shortcuts capability fallback.
    var shortcuts: any ShortcutsCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op declarative surface publishing capability fallback.
    var surfaces: any SurfacePublishingCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op Keychain secrets capability fallback.
    var secrets: any SecretsCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op OAuth2 PKCE capability fallback.
    var oauth: any OAuthCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op global hotkeys capability fallback.
    var hotkeys: any HotkeyCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op window control capability fallback.
    var windowControl: any WindowControlCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op file dialog capability fallback.
    var fileDialog: any FileDialogCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op connected devices capability fallback.
    var devices: any DevicesCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op on-device AI assist capability fallback.
    var aiAssist: any AIAssistCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op inter-extension intents capability fallback.
    var extensionIntents: any ExtensionIntentsCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op media catalog capability fallback.
    var mediaCatalog: any MediaCatalogCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op media equalizer capability fallback.
    var mediaEqualizer: any MediaEqualizerCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op native media artwork asset capability fallback.
    var mediaArtwork: any MediaArtworkCapability { DefaultHostCapabilities.noop }

    /// Returns the shared no-op rich audio routing capability fallback.
    var audioRouting: any AudioRoutingCapability { DefaultHostCapabilities.noop }

}

// MARK: - Default Host Capabilities

/// Implements every `HostCapabilities` contract with mutable snapshots, multicast signals, and
/// closure hooks usable by both production hosts and out-of-process IPC runners.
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
    SurfacePublishingCapability,
    SecretsCapability,
    OAuthCapability,
    HotkeyCapability,
    WindowControlCapability,
    FileDialogCapability,
    DevicesCapability,
    AIAssistCapability,
    ExtensionIntentsCapability,
    MediaCatalogCapability,
    MediaEqualizerCapability,
    MediaArtworkCapability,
    AudioRoutingCapability
{

    // MARK: - Shared Fallback

    /// The shared no-op fallback instance for minimal contexts that do not wire capabilities.
    public static let noop = DefaultHostCapabilities()

    // MARK: - HostCapabilities Accessors

    /// Returns `self` as `SystemEventsCapability`.
    public var system: any SystemEventsCapability { self }

    public let permissionReport: MacHooPermissionReport? = MacHooPermissionReport()

    /// Returns `self` as `NotificationBridgeCapability`.
    public var notifications: any NotificationBridgeCapability { self }

    /// Returns `self` as `TransferCapability`.
    public var transfer: any TransferCapability { self }

    /// Returns `self` as `MediaCapability`.
    public var media: any MediaCapability { self }

    /// Returns `self` as `WeatherCapability`.
    public var weather: any WeatherCapability { self }

    /// Returns `self` as `HapticsCapability`.
    public var haptics: any HapticsCapability { self }

    /// Returns `self` as `VPNCapability`.
    public var vpn: any VPNCapability { self }

    /// Returns `self` as `NetworkCapability`.
    public var network: any NetworkCapability { self }

    /// Returns `self` as `DriveCapability`.
    public var drives: any DriveCapability { self }

    /// Returns `self` as `SleepAssertionCapability`.
    public var sleepAssertion: any SleepAssertionCapability { self }

    /// Returns `self` as `OverlayCapability`.
    public var overlay: any OverlayCapability { self }

    /// Returns `self` as `ClipboardCapability`.
    public var clipboard: any ClipboardCapability { self }

    /// Returns `self` as `ActiveAppCapability`.
    public var activeApp: any ActiveAppCapability { self }

    /// Returns `self` as `SystemStatsCapability`.
    public var systemStats: any SystemStatsCapability { self }

    /// Returns `self` as `CalendarCapability`.
    public var calendar: any CalendarCapability { self }

    /// Returns `self` as `FocusCapability`.
    public var focus: any FocusCapability { self }

    /// Returns `self` as `AudioDeviceCapability`.
    public var audioDevice: any AudioDeviceCapability { self }

    /// Returns `self` as `URLRouteCapability`.
    public var urlRoutes: any URLRouteCapability { self }

    /// Returns `self` as `ShortcutsCapability`.
    public var shortcuts: any ShortcutsCapability { self }

    /// Returns `self` as `SurfacePublishingCapability`.
    public var surfaces: any SurfacePublishingCapability { self }

    /// Returns `self` as `SecretsCapability`.
    public var secrets: any SecretsCapability { self }

    /// Returns `self` as `OAuthCapability`.
    public var oauth: any OAuthCapability { self }

    /// Returns `self` as `HotkeyCapability`.
    public var hotkeys: any HotkeyCapability { self }

    /// Returns `self` as `WindowControlCapability`.
    public var windowControl: any WindowControlCapability { self }

    /// Returns `self` as `FileDialogCapability`.
    public var fileDialog: any FileDialogCapability { self }

    /// Returns `self` as `DevicesCapability`.
    public var devices: any DevicesCapability { self }

    /// Returns `self` as `AIAssistCapability`.
    public var aiAssist: any AIAssistCapability { self }

    /// Returns `self` as `ExtensionIntentsCapability`.
    public var extensionIntents: any ExtensionIntentsCapability { self }

    /// Returns `self` as `MediaCatalogCapability`.
    public var mediaCatalog: any MediaCatalogCapability { self }

    /// Returns `self` as `MediaEqualizerCapability`.
    public var mediaEqualizer: any MediaEqualizerCapability { self }

    /// Returns `self` as `MediaArtworkCapability`.
    public var mediaArtwork: any MediaArtworkCapability { self }

    /// Returns `self` as `AudioRoutingCapability`.
    public var audioRouting: any AudioRoutingCapability { self }

    // MARK: - System Events State & Signals

    /// The latest observed Caps Lock state, or `nil` if unobserved.
    public private(set) var isCapsLockEnabled: Bool?

    /// Applies an authoritative decision before the next snapshot or action is delivered.
    public func pushPermissions(_ granted: Set<PluginPermission>, playerHandoff: Bool = false) {

        let clearPlayback       = currentPlayback != nil && !granted.contains(.mediaRead)
        let clearLyrics         = currentLyrics != nil && !granted.contains(.mediaLyrics)
        let clearDevices        = !connectedDevices.isEmpty && !granted.contains(.devices)
        let clearWeather        = currentWeather != nil && !granted.contains(.weather)
        let clearVPN            = currentVPN != nil && !granted.contains(.vpn)
        let clearSleepAssertion = activeAssertion != nil && !granted.contains(.sleepAssertion)
        let clearCalendar       = !upcomingEvents.isEmpty && !granted.contains(.calendar)
        let clearEqualizer      = currentEqualizer != nil && !granted.contains(.mediaRead) && !granted.contains(.mediaControl)
        let clearRoutes         = !currentRoutes.isEmpty && !granted.contains(.audioDevice)

        if !granted.contains(.systemEvents) {

            onCapsLockChanged.invalidateDelivery()
            onScreenLockChanged.invalidateDelivery()
            onDisplaySleepChanged.invalidateDelivery()
            onBatteryChanged.invalidateDelivery()
            isCapsLockEnabled = nil
            isScreenLocked = false
            isDisplayAsleep = false
            battery = nil

        }
        if !granted.contains(.mediaRead) { currentPlayback = nil }
        if !granted.contains(.mediaRead) && !granted.contains(.mediaControl) {

            if clearEqualizer { onEqualizerChanged.invalidateDelivery() }
            currentEqualizer = nil

        }
        if !granted.contains(.mediaLyrics) { currentLyrics = nil }
        if !granted.contains(.devices) { connectedDevices = [] }
        if !granted.contains(.weather) {

            currentWeather = nil
            // A denial also invalidates a predecessor's snapshot when this session has no cached value yet.
            if case .waiting = weather_activation { weather_activation = .cleared(after: nil) }

        }
        if !granted.contains(.vpn) { currentVPN = nil }
        if !granted.contains(.network) {

            onNetworkChanged.invalidateDelivery()
            currentNetwork = nil

        }
        if !granted.contains(.sleepAssertion) {

            assertionRevision &+= 1
            assertionSession &+= 1
            assertionOwner = nil
            pendingAssertion = nil
            if clearSleepAssertion { onAssertionChanged.invalidateDelivery() }
            activeAssertion = nil
            if lastAuthoritativeSleepAssertion != nil { lastAuthoritativeSleepAssertion = .some(nil) }

        }
        if !granted.contains(.overlay) {

            invalidateOverlays()

        }
        if !granted.contains(.clipboard) {

            onClipboardChanged.invalidateDelivery()
            latestEntry = nil

        }
        if !granted.contains(.activeApp) {

            onActiveAppChanged.invalidateDelivery()
            currentApp = nil

        }
        if !granted.contains(.systemStats) {

            onStatsChanged.invalidateDelivery()
            currentStats = nil

        }
        if !granted.contains(.calendar) { upcomingEvents = [] }
        if !granted.contains(.focus) {

            onFocusChanged.invalidateDelivery()
            currentFocus = nil

        }
        if !granted.contains(.audioDevice) {

            onAudioDeviceChanged.invalidateDelivery()
            if clearRoutes { onRoutesChanged.invalidateDelivery() }
            currentOutput = nil
            currentRoutes = []

        }
        permissionReport?.replace(granted, playerHandoff: playerHandoff && granted.contains(.mediaRead))

        // Disconnect scoped services first. A callback can regrant access and install fresher data
        // synchronously, so only clear legacy observers whose value is still absent.
        if clearPlayback && currentPlayback == nil { onPlaybackChanged.replaceSnapshot(nil) }
        if clearLyrics && currentLyrics == nil { onLyricsChanged.replaceSnapshot(nil) }
        if clearEqualizer && currentEqualizer == nil { onEqualizerChanged.replaceSnapshot(nil) }
        if clearDevices && connectedDevices.isEmpty { onDevicesChanged.replaceSnapshot([]) }
        if clearWeather && currentWeather == nil { pushWeather(nil) }
        if clearVPN && currentVPN == nil { onVPNChanged.replaceSnapshot(nil) }
        if clearSleepAssertion && activeAssertion == nil { onAssertionChanged.replaceSnapshot(nil) }
        if clearCalendar && upcomingEvents.isEmpty { onEventsChanged.replaceSnapshot([]) }
        if clearRoutes && currentRoutes.isEmpty { onRoutesChanged.replaceSnapshot([]) }

    }

    /// Never transfer a previous connection's observations to a new authorization context.
    func invalidateSession() {

        permissionReport?.reset()
        capabilitySessionGeneration &+= 1
        assertionRevision &+= 1
        assertionSession &+= 1
        assertionOwner = nil
        pendingAssertion = nil

        isCapsLockEnabled = nil
        isScreenLocked = false
        isDisplayAsleep = false
        battery = nil
        currentPlayback = nil
        currentLyrics = nil
        connectedDevices = []
        currentWeather = nil
        weather_activation = nil
        onWeatherChanged.invalidateDelivery()
        currentVPN = nil
        currentNetwork = nil
        onAssertionChanged.invalidateDelivery()
        activeAssertion = nil
        lastAuthoritativeSleepAssertion = nil
        invalidateOverlays()
        latestEntry = nil
        currentApp = nil
        currentStats = nil
        upcomingEvents = []
        currentFocus = nil
        currentOutput = nil
        onEqualizerChanged.invalidateDelivery()
        currentEqualizer = nil
        onRoutesChanged.invalidateDelivery()
        currentRoutes = []

    }

    /// Indicates whether the host session is currently locked.
    public private(set) var isScreenLocked = false

    /// Indicates whether the host display is currently asleep.
    public private(set) var isDisplayAsleep = false

    /// The latest battery snapshot, or `nil` if unavailable.
    public private(set) var battery: SystemBatterySnapshot?

    /// Emits when `pushCapsLock(_:)` delivers a Caps Lock transition.
    public let onCapsLockChanged = MacHooSignal<CapsLockEvent>()

    /// Emits when `pushScreenLock(_:)` updates the screen lock state.
    public let onScreenLockChanged = MacHooSignal<Bool>()

    /// Emits when `pushDisplaySleep(_:)` updates the display sleep state.
    public let onDisplaySleepChanged = MacHooSignal<Bool>()

    /// Emits when `pushBattery(_:)` delivers a battery snapshot.
    public let onBatteryChanged = MacHooSignal<SystemBatterySnapshot>()

    /// The hook invoked by `openURL(_:)`.
    public var onOpenURL: (@MainActor (URL) async throws -> Void)?

    /// The hook invoked by `openApplication(bundleID:)`.
    public var onOpenApplication: (@MainActor (String) async throws -> Void)?

    // MARK: - Notification Bridge Signals & Hooks

    /// Emits when `pushNotificationRequest(_:)` forwards an interactive request.
    public let onRequestReceived = MacHooSignal<NotificationRequestEvent>()

    /// Emits when `pushNotificationCode(_:)` forwards a follow-up code.
    public let onCodeReceived = MacHooSignal<NotificationCodeEvent>()

    /// The legacy untokenized notification response hook invoked when `onRespondToRequestWithToken` is `nil`.
    public var onRespondToRequest: (@MainActor (String, String) async throws -> Void)?

    /// The preferred notification response hook receiving `(requestID, instanceToken, actionID)`.
    public var onRespondToRequestWithToken: (@MainActor (String, String?, String) async throws -> Void)?

    /// The hook invoked by `postNotification(_:)`.
    public var onPostNotification: (@MainActor (LocalNotificationRequest) async throws -> Void)?

    // MARK: - Transfer Signals & Hooks

    /// Emits when `pushOutgoingTransfer(_:)` delivers an outbound transfer update.
    public let onOutgoingTransfer = MacHooSignal<TransferEvent>()

    /// The hook invoked by `revealFile(at:)`.
    public var onRevealFile: (@MainActor (URL) async throws -> Void)?

    // MARK: - Media State, Signals & Hooks

    /// The latest media playback snapshot, or `nil` when idle.
    public private(set) var currentPlayback: MediaPlaybackSnapshot?

    /// Emits when `pushMediaPlayback(_:)` updates `currentPlayback`.
    public let onPlaybackChanged = MacHooSignal<MediaPlaybackSnapshot?>()

    /// The hook invoked by `sendTransportCommand(_:)`.
    public var onMediaCommand: (@MainActor (MediaTransportCommand) async throws -> Void)?

    /// The latest word-timed lyrics snapshot, or `nil` when unavailable.
    public private(set) var currentLyrics: MediaLyricsSnapshot?

    /// Emits when `pushMediaLyrics(_:)` updates `currentLyrics`.
    public let onLyricsChanged = MacHooSignal<MediaLyricsSnapshot?>()

    /// Emits when `pushMediaCommandResult(_:)` delivers confirmed readback for a media write.
    public let onCommandResult = MacHooSignal<MediaCommandResult>()

    /// The hook invoked by `sendCommand(_:)`.
    public var onMediaCommandRequest: (@MainActor (MediaCommandRequest) async throws -> MediaCommandResult)?

    /// The hook invoked by `requestLyrics(forceRetry:)`.
    public var onRequestLyrics: (@MainActor (Bool) async -> Void)?

    /// The hook invoked by `withdrawLyricsDemand()`.
    public var onWithdrawLyricsDemand: (@MainActor () -> Void)?

    /// The hooks invoked by `MediaCatalogCapability`.
    public var onSearchCatalog: (@MainActor (String, Int) async throws -> MediaSearchResults)?
    public var onLoadArtist: (@MainActor (String) async throws -> MediaArtistDetail?)?
    public var onLoadMostPlayed: (@MainActor (Int) async throws -> [MediaCatalogItem])?
    public var onLoadPlaylists: (@MainActor () async throws -> [MediaPlaylistSummary])?
    public var onPlayCatalogItem: (@MainActor (String, MediaCatalogItemKind) async throws -> Void)?
    public var onAddTrackToPlaylist: (@MainActor (String, String) async throws -> Void)?

    /// The latest host equalizer snapshot, or `nil` if unobserved.
    public private(set) var currentEqualizer: MediaEqualizerSnapshot?

    /// Emits when `pushEqualizer(_:)` updates `currentEqualizer` or revocation clears it.
    public let onEqualizerChanged = MacHooSignal<MediaEqualizerSnapshot?>()

    /// The hooks invoked by `MediaEqualizerCapability`.
    public var onLiveSpectrumLevels: (@MainActor () -> [Double])?
    public var onSetEqualizerEnabled: (@MainActor (Bool) async throws -> Void)?
    public var onSelectEqualizerPreset: (@MainActor (String) async throws -> Void)?
    public var onSetEqualizerBands: (@MainActor ([Double]) async throws -> Void)?
    public var onSetEqualizerPreamp: (@MainActor (Double) async throws -> Void)?
    public var onSetAutomixEnabled: (@MainActor (Bool) async throws -> Void)?

    /// The hooks invoked by `MediaArtworkCapability`.
    public var onResolveArtworkData: (@MainActor (String) -> Data?)?
    public var onResolveMotionArtworkURL: (@MainActor (String) -> URL?)?

    /// The latest rich audio output route list.
    public private(set) var currentRoutes: [AudioOutputRoute] = []

    /// Emits when `pushAudioRoutes(_:)` updates `currentRoutes`.
    public let onRoutesChanged = MacHooSignal<[AudioOutputRoute]>()

    /// The hooks invoked by `AudioRoutingCapability`.
    public var onSelectAudioRoute: (@MainActor (String) async throws -> Void)?
    public var onSetAudioRouteSelected: (@MainActor (String, Bool) async throws -> Void)?
    public var onSetAudioRouteVolume: (@MainActor (String, Double) async throws -> Void)?

    // MARK: - Power Capabilities v2 State, Signals & Hooks

    /// Emits when `pushLauncherQuery(_:)` delivers a debounced live Launcher search query.
    public let onLauncherQuery = MacHooSignal<LauncherQueryEvent>()

    /// The hook invoked by `submitLauncherResults(_:)`.
    public var onSubmitLauncherResults: (@MainActor (LauncherQueryResultPayload) async throws -> Void)?

    /// The hooks invoked by `SecretsCapability`.
    public var onReadSecret: (@MainActor (String) async throws -> String?)?
    public var onWriteSecret: (@MainActor (String, String) async throws -> Void)?
    public var onDeleteSecret: (@MainActor (String) async throws -> Void)?

    /// The hooks invoked by `OAuthCapability`.
    public var onAuthorizeOAuth: (@MainActor (OAuthTokenRequest) async throws -> OAuthTokenStatus)?
    public var onOAuthStatus: (@MainActor (String) async throws -> OAuthTokenStatus)?
    public var onRevokeOAuth: (@MainActor (String) async throws -> Void)?

    /// Emits when `pushHotkeyTriggered(_:)` fires a registered global hotkey.
    public let onHotkeyTriggered = MacHooSignal<HotkeyTriggeredEvent>()

    /// The hooks invoked by `HotkeyCapability`.
    public var onRegisterHotkey: (@MainActor (HotkeyBinding) async throws -> Void)?
    public var onUnregisterHotkey: (@MainActor (String) async throws -> Void)?

    /// The hooks invoked by `WindowControlCapability`.
    public var onQueryActiveWindow: (@MainActor () async throws -> WindowFrameSnapshot?)?
    public var onPerformWindowSnap: (@MainActor (WindowSnapAction) async throws -> Void)?

    /// The hook invoked by `FileDialogCapability`.
    public var onPresentFileDialog: (@MainActor (FileDialogRequest) async throws -> FileDialogResult)?

    /// Currently connected accessories reported by `pushConnectedDevices(_:)`.
    public private(set) var connectedDevices: [ConnectedDeviceSnapshot] = []

    /// Emits when `pushConnectedDevices(_:)` updates `connectedDevices`.
    public let onDevicesChanged = MacHooSignal<[ConnectedDeviceSnapshot]>()

    /// Indicates whether on-device AI assist is available in this host environment.
    public var isAvailable: Bool = false

    /// The hook invoked by `AIAssistCapability.run(_:)`.
    public var onRunAIAssist: (@MainActor (AIAssistRequest) async throws -> AIAssistResponse)?

    /// Emits when `pushExtensionIntent(_:)` routes an incoming inter-extension intent.
    public let onIntentInvoked = MacHooSignal<ExtensionIntentInvocation>()

    /// The hooks invoked by `ExtensionIntentsCapability`.
    public var onInvokeExtensionIntent: (@MainActor (ExtensionIntentInvocation) async throws -> ExtensionIntentResult)?
    public var onSubmitExtensionIntentResult: (@MainActor (ExtensionIntentResult) async throws -> Void)?

    // MARK: - Weather & Haptics State, Signals & Hooks

    /// The latest weather snapshot, or `nil` when unavailable.
    public private(set) var currentWeather: WeatherSnapshot?

    /// Emits when `pushWeather(_:)` updates `currentWeather`.
    public let onWeatherChanged = MacHooSignal<WeatherSnapshot?>()

    private enum WeatherActivation {

        case waiting
        case cleared(after: UInt64?)

    }

    private var weather_activation: WeatherActivation?

    /// Tracks explicit invalidation separately from an empty cache until activation completes.
    func begin_weather_activation() {

        weather_activation = .waiting

    }

    /// Delivers a missed clear once to registrations that joined after the last live delivery.
    func finish_weather_activation() {

        let activation = weather_activation
        weather_activation = nil
        guard case .cleared(let registration) = activation else { return }
        onWeatherChanged.deliver(nil, after: registration) {

            self.permissionReport?.granted?.contains(.weather) != false

        }

    }

    /// The hook invoked by `play(_:)`.
    public var onHaptic: (@MainActor (HapticFeedbackStyle) -> Void)?

    /// The hook invoked by `playSoundCue(_:)`.
    public var onPlaySoundCue: (@MainActor (AudioCueStyle) -> Void)?

    // MARK: - VPN & Network State, Signals & Hooks

    /// The latest VPN snapshot, or `nil` when no VPN is observed.
    public private(set) var currentVPN: VPNSnapshot?

    /// Emits when `pushVPN(_:)` updates `currentVPN`.
    public let onVPNChanged = MacHooSignal<VPNSnapshot?>()

    /// The hook invoked by `refreshVPNStatus()`.
    public var onRefreshVPN: (@MainActor () async throws -> Void)?

    /// The latest network status snapshot, or `nil` when unobserved.
    public private(set) var currentNetwork: NetworkStatusSnapshot?

    /// Emits when `pushNetwork(_:)` updates `currentNetwork`.
    public let onNetworkChanged = MacHooSignal<NetworkStatusSnapshot>()

    // MARK: - External Drives & Sleep Assertions State, Signals & Hooks

    /// Emits when `pushDriveEvent(_:)` delivers a volume lifecycle event.
    public let onDriveEvent = MacHooSignal<MountedDriveEvent>()

    /// The legacy untokenized drive ejection hook invoked when `onEjectDriveWithToken` is `nil`.
    public var onEjectDrive: (@MainActor (String) async throws -> Void)?

    /// The preferred drive ejection hook receiving `(volumeUUID, connectionToken)`.
    public var onEjectDriveWithToken: (@MainActor (String, String?) async throws -> Void)?

    /// The currently active stay-awake sleep assertion, or `nil` when none is held.
    public private(set) var activeAssertion: SleepAssertionState?
    private var assertionRevision: UInt64 = 0
    private var assertionChangeRevision: UInt64 = 0
    // A provider may grant two indistinguishable leases in succession, even with the same expiry.
    private var assertionOwner: UUID?
    private var assertionSession: UInt64 = 0
    private var pendingAssertion: (owner: UUID, task: Task<Void, Error>)?
    private var lastAuthoritativeSleepAssertion: SleepAssertionState??

    /// Emits when `pushSleepAssertion(_:)` delivers an authoritative host sleep assertion update.
    public let onAssertionChanged = MacHooSignal<SleepAssertionState?>()

    /// The hook invoked by `acquireAssertion(_:)`.
    public var onAcquireSleepAssertion: (@MainActor (SleepAssertionState) async throws -> Void)?

    /// The hook invoked by `releaseAssertion(id:)`.
    public var onReleaseSleepAssertion: (@MainActor (String) async throws -> Void)?

    // MARK: - Overlays State, Signals & Hooks

    /// The currently active standalone overlay descriptors.
    public private(set) var activeOverlays: [OverlaySurfaceDescriptor] = []
    private var overlaySequence: UInt64 = 0
    private var pendingOverlays: [String: UInt64] = [:]
    var overlayPluginID: String?

    /// Emits when an overlay is presented, updated, or dismissed.
    public let onOverlayChanged = MacHooSignal<OverlaySurfaceUpdate>()

    /// The hook invoked by `presentOverlay(_:metadata:)`.
    public var onPresentOverlay: (@MainActor (OverlaySurfaceDescriptor, [String: String]) async throws -> Void)?

    /// The hook invoked by `presentOverlay(_:content:)`.
    ///
    /// Unlike `onPresentOverlay`, leaving this hook `nil` fails closed with `MacHooServiceError.unavailable`
    /// without falling back to metadata presentation or mutating `activeOverlays`.
    public var onPresentOverlayContent: (@MainActor (OverlaySurfaceDescriptor, MacHooViewNode) async throws -> Void)?

    /// The hook invoked by `dismissOverlay(id:)`.
    public var onDismissOverlay: (@MainActor (String) async throws -> Void)?

    /// Only the most recent request for each surface may commit. Never reset the sequence on regrant.
    private func beginOverlayOperation(for surfaceID: String) -> UInt64 {

        overlaySequence &+= 1
        pendingOverlays[surfaceID] = overlaySequence
        return overlaySequence

    }

    private func finishOverlayOperation(_ operation: UInt64, for surfaceID: String) {

        // A late completion must not remove its successor's pending token.
        if pendingOverlays[surfaceID] == operation { pendingOverlays.removeValue(forKey: surfaceID) }

    }

    private func invalidateOverlays() {

        pendingOverlays.removeAll()
        onOverlayChanged.invalidateDelivery()
        activeOverlays = []

    }

    // MARK: - Extended Desktop & Automation State, Signals & Hooks

    /// The latest non-concealed clipboard snapshot, or `nil` if unobserved.
    public private(set) var latestEntry: ClipboardEntrySnapshot?

    /// Emits when `pushClipboard(_:)` updates `latestEntry`.
    public let onClipboardChanged = MacHooSignal<ClipboardEntrySnapshot>()

    /// The hook invoked by `writeText(_:)`.
    public var onWriteClipboard: (@MainActor (String) async throws -> Void)?

    /// The latest frontmost application snapshot, or `nil` if unobserved.
    public private(set) var currentApp: ActiveAppSnapshot?

    /// Emits when `pushActiveApp(_:)` updates `currentApp`.
    public let onActiveAppChanged = MacHooSignal<ActiveAppSnapshot>()

    /// The latest system statistics sample, or `nil` if unobserved.
    public private(set) var currentStats: SystemStatsSnapshot?

    /// Emits when `pushSystemStats(_:)` updates `currentStats`.
    public let onStatsChanged = MacHooSignal<SystemStatsSnapshot>()

    /// The latest list of upcoming calendar event summaries.
    public private(set) var upcomingEvents: [CalendarEventSummary] = []

    /// Emits when `pushCalendarEvents(_:)` refreshes `upcomingEvents`.
    public let onEventsChanged = MacHooSignal<[CalendarEventSummary]>()

    /// The latest Focus mode snapshot, or `nil` if unobserved.
    public private(set) var currentFocus: FocusStateSnapshot?

    /// Emits when `pushFocus(_:)` updates `currentFocus`.
    public let onFocusChanged = MacHooSignal<FocusStateSnapshot>()

    /// The latest audio output device snapshot, or `nil` if unobserved.
    public private(set) var currentOutput: AudioDeviceSnapshot?

    /// Emits when `pushAudioDevice(_:)` updates `currentOutput`.
    public let onAudioDeviceChanged = MacHooSignal<AudioDeviceSnapshot>()

    /// Emits when `pushURLRoute(_:)` delivers an incoming URL route event.
    public let onURLRoute = MacHooSignal<URLRouteEvent>()

    /// The hook invoked by `runShortcut(named:input:)`.
    public var onRunShortcut: (@MainActor (String, String?) async throws -> Void)?

    /// Emits when `pushFileDrop(_:)` delivers a shelf file drop event.
    public let onFileDropped = MacHooSignal<ShelfFileDropEvent>()

    /// Emits when `pushMCPInvocation(_:)` delivers an incoming MCP tool invocation.
    public let onMCPToolInvoked = MacHooSignal<MCPToolInvocationEvent>()

    /// The hook invoked by `publishSurface(_:)`.
    public var onPublishSurface: (@MainActor (SurfaceUpsertPayload) async throws -> Void)?

    /// The hook invoked by `patchSurface(_:)`.
    public var onPatchSurface: (@MainActor (SurfacePatchPayload) async throws -> Void)?

    /// The hook invoked by `dismissSurface(id:kind:)`.
    public var onDismissSurface: (@MainActor (String?, MacHooSurfaceKind?) async throws -> Void)?

    /// The hook invoked by `syncContributions(_:)`.
    public var onSyncContributions: (@MainActor (ContributionSyncPayload) async throws -> Void)?

    /// The hook invoked by `submitMCPResult(_:)`.
    public var onSubmitMCPResult: (@MainActor (MCPToolResultPayload) async throws -> Void)?

    // MARK: - Lifecycle

    /// Creates a blank capability container with empty snapshots and unwired action hooks.
    public init() {}

    // MARK: - Host Push Helpers

    /// Stores the latest Caps Lock state and emits `event` on `onCapsLockChanged`.
    ///
    /// - Parameter event: The Caps Lock state transition observed by the host.
    public func pushCapsLock(_ event: CapsLockEvent) {

        isCapsLockEnabled = event.isEnabled
        onCapsLockChanged.emit(event)

    }

    /// Stores the latest screen lock state and emits `locked` on `onScreenLockChanged`.
    ///
    /// - Parameter locked: `true` when the macOS session locks; `false` when unlocked.
    public func pushScreenLock(_ locked: Bool) {

        isScreenLocked = locked
        onScreenLockChanged.emit(locked)

    }

    /// Stores the latest display sleep state and emits `asleep` on `onDisplaySleepChanged`.
    ///
    /// - Parameter asleep: `true` when the display enters sleep; `false` when it wakes.
    public func pushDisplaySleep(_ asleep: Bool) {

        isDisplayAsleep = asleep
        onDisplaySleepChanged.emit(asleep)

    }

    /// Stores `snapshot` in `battery` and emits it on `onBatteryChanged`.
    ///
    /// - Parameter snapshot: The latest battery reading from the host.
    public func pushBattery(_ snapshot: SystemBatterySnapshot) {

        battery = snapshot
        onBatteryChanged.emit(snapshot)

    }

    /// Emits an incoming interactive notification request on `onRequestReceived`.
    ///
    /// - Parameter event: The bridged notification request event.
    public func pushNotificationRequest(_ event: NotificationRequestEvent) {

        onRequestReceived.emit(event)

    }

    /// Emits a follow-up verification or pairing code on `onCodeReceived`.
    ///
    /// - Parameter event: The follow-up code event.
    public func pushNotificationCode(_ event: NotificationCodeEvent) {

        onCodeReceived.emit(event)

    }

    /// Emits an outbound file transfer status update on `onOutgoingTransfer`.
    ///
    /// - Parameter event: The outbound transfer lifecycle update.
    public func pushOutgoingTransfer(_ event: TransferEvent) {

        onOutgoingTransfer.emit(event)

    }

    /// Stores `snapshot` in `currentPlayback` and emits it on `onPlaybackChanged`.
    ///
    /// - Parameter snapshot: The latest media playback state, or `nil` when playback clears.
    public func pushMediaPlayback(_ snapshot: MediaPlaybackSnapshot?) {

        currentPlayback = snapshot
        onPlaybackChanged.replaceSnapshot(snapshot)

    }

    /// Stores `snapshot` in `currentWeather` and emits it on `onWeatherChanged`.
    ///
    /// - Parameter snapshot: The latest weather snapshot, or `nil` when unavailable.
    public func pushWeather(_ snapshot: WeatherSnapshot?) {

        currentWeather = snapshot
        if weather_activation != nil {

            weather_activation = snapshot == nil ? .cleared(after: onWeatherChanged.nextID) : .waiting

        }
        onWeatherChanged.replaceSnapshot(snapshot)

    }

    /// Stores `snapshot` in `currentVPN` and emits it on `onVPNChanged`.
    ///
    /// - Parameter snapshot: The latest VPN snapshot, or `nil` when no VPN is active.
    public func pushVPN(_ snapshot: VPNSnapshot?) {

        currentVPN = snapshot
        onVPNChanged.replaceSnapshot(snapshot)

    }

    /// Stores `snapshot` in `currentNetwork` and emits it on `onNetworkChanged`.
    ///
    /// - Parameter snapshot: The latest network reachability snapshot.
    public func pushNetwork(_ snapshot: NetworkStatusSnapshot) {

        currentNetwork = snapshot
        onNetworkChanged.emit(snapshot)

    }

    /// Emits an external volume lifecycle event on `onDriveEvent`.
    ///
    /// - Parameter event: The drive mount or ejection event.
    public func pushDriveEvent(_ event: MountedDriveEvent) {

        onDriveEvent.emit(event)

    }

    /// Reconciles `activeOverlays` against `update` and emits it on `onOverlayChanged`.
    ///
    /// - Parameter update: The overlay presentation, update, or dismissal event.
    public func pushOverlayUpdate(_ update: OverlaySurfaceUpdate) {

        pendingOverlays.removeValue(forKey: update.descriptor.id)
        switch update.action {
        case .present, .update:
            activeOverlays.removeAll { $0.id == update.descriptor.id }
            activeOverlays.append(update.descriptor)
        case .dismiss:
            activeOverlays.removeAll { $0.id == update.descriptor.id }
        }
        onOverlayChanged.emit(update)

    }

    /// Stores `entry` in `latestEntry` and emits it on `onClipboardChanged`.
    ///
    /// - Parameter entry: The non-concealed clipboard snapshot.
    public func pushClipboard(_ entry: ClipboardEntrySnapshot) {

        latestEntry = entry
        onClipboardChanged.emit(entry)

    }

    /// Stores `app` in `currentApp` and emits it on `onActiveAppChanged`.
    ///
    /// - Parameter app: The frontmost application metadata snapshot.
    public func pushActiveApp(_ app: ActiveAppSnapshot) {

        currentApp = app
        onActiveAppChanged.emit(app)

    }

    /// Stores `stats` in `currentStats` and emits it on `onStatsChanged`.
    ///
    /// - Parameter stats: The latest system utilization sample.
    public func pushSystemStats(_ stats: SystemStatsSnapshot) {

        currentStats = stats
        onStatsChanged.emit(stats)

    }

    /// Replaces `upcomingEvents` and emits `events` on `onEventsChanged`.
    ///
    /// - Parameter events: The refreshed upcoming calendar event summaries.
    public func pushCalendarEvents(_ events: [CalendarEventSummary]) {

        upcomingEvents = events
        onEventsChanged.replaceSnapshot(events)

    }

    /// Stores `focus` in `currentFocus` and emits it on `onFocusChanged`.
    ///
    /// - Parameter focus: The latest Focus mode snapshot.
    public func pushFocus(_ focus: FocusStateSnapshot) {

        currentFocus = focus
        onFocusChanged.emit(focus)

    }

    /// Emits the route list even when it has no default. Legacy events keep their single output.
    ///
    /// - Parameter audio: The latest default audio output snapshot.
    public func pushAudioDevice(_ audio: AudioDeviceSnapshot) {

        currentOutput = audio.outputDevices?.contains(where: \.isCurrent) == false ? nil : audio
        onAudioDeviceChanged.emit(audio)

    }

    /// Emits an incoming URL route invocation on `onURLRoute`.
    ///
    /// - Parameter route: The parsed URL route event.
    public func pushURLRoute(_ route: URLRouteEvent) {

        onURLRoute.emit(route)

    }

    /// Emits a shelf file drop event on `onFileDropped`.
    ///
    /// - Parameter event: The file drop payload.
    public func pushFileDrop(_ event: ShelfFileDropEvent) {

        onFileDropped.emit(event)

    }

    /// Emits an incoming MCP tool invocation on `onMCPToolInvoked`.
    ///
    /// - Parameter event: The MCP tool invocation payload.
    public func pushMCPInvocation(_ event: MCPToolInvocationEvent) {

        onMCPToolInvoked.emit(event)

    }

    // MARK: - Capability Actions

    /// Dispatches a notification action through `onRespondToRequestWithToken`, falling back to `onRespondToRequest`.
    ///
    /// - Parameters:
    ///   - requestID: The bridged request identifier.
    ///   - instanceToken: The optional per-instance token binding the request.
    ///   - actionID: The action identifier to perform.
    ///
    /// - Throws: Any error thrown by the wired response hook.
    public func respond(to requestID: String, instanceToken: String?, actionID: String) async throws {

        // Prefer the token-aware hook so strict hosts can verify request lineage; drop down to
        // the legacy 2-arg closure only when a host/test harness has not adopted instance tokens.
        if let onRespondToRequestWithToken {

            try await onRespondToRequestWithToken(requestID, instanceToken, actionID)

        } else if let onRespondToRequest {

            try await onRespondToRequest(requestID, actionID)

        }

    }

    /// Dispatches an untokenized notification action by forwarding `nil` for `instanceToken`.
    ///
    /// - Parameters:
    ///   - requestID: The bridged request identifier.
    ///   - actionID: The action identifier to perform.
    ///
    /// - Throws: Any error thrown by the wired response hook.
    public func respond(to requestID: String, actionID: String) async throws {

        try await respond(to: requestID, instanceToken: nil, actionID: actionID)

    }

    /// Invokes `onRevealFile` to reveal `url` in Finder.
    ///
    /// - Parameter url: The file URL to reveal.
    ///
    /// - Throws: Any error thrown by `onRevealFile`.
    public func revealFile(at url: URL) async throws {

        if let onRevealFile {

            try await onRevealFile(url)

        }

    }

    /// Invokes `onMediaCommand` with `command`.
    ///
    /// - Parameter command: The media transport action to perform.
    ///
    /// - Throws: Any error thrown by `onMediaCommand`.
    public func sendTransportCommand(_ command: MediaTransportCommand) async throws {

        if let onMediaCommand {

            try await onMediaCommand(command)

        }

    }

    /// Invokes `onHaptic` with `style`.
    ///
    /// - Parameter style: The haptic feedback pattern to perform.
    public func play(_ style: HapticFeedbackStyle) {

        onHaptic?(style)

    }

    /// Invokes `onPlaySoundCue` with `cue`.
    ///
    /// - Parameter cue: Semantic sound cue to play.
    public func playSoundCue(_ cue: AudioCueStyle) {

        onPlaySoundCue?(cue)

    }

    /// Validates `url` and forwards to `onOpenURL`.
    ///
    /// - Parameter url: Safe external URL (`https`, `http`, `mailto`, or `machoo`).
    public func openURL(_ url: URL) async throws {

        try MacHooViewNode.validateSafeExternalURL(url.absoluteString)
        if let onOpenURL { try await onOpenURL(url) }

    }

    /// Validates `bundleID` and forwards to `onOpenApplication`.
    ///
    /// - Parameter bundleID: Reverse-DNS application bundle identifier.
    public func openApplication(bundleID: String) async throws {

        try MacHooViewNode.validateBundleIdentifier(bundleID)
        if let onOpenApplication { try await onOpenApplication(bundleID) }

    }

    /// Validates `request` and forwards to `onPostNotification`.
    ///
    /// - Parameter request: Local notification request descriptor.
    public func postNotification(_ request: LocalNotificationRequest) async throws {

        try request.validate()
        if let onPostNotification { try await onPostNotification(request) }

    }

    /// Invokes `onRefreshVPN` to trigger a fresh VPN state query.
    ///
    /// - Throws: Any error thrown by `onRefreshVPN`.
    public func refreshVPNStatus() async throws {

        if let onRefreshVPN {

            try await onRefreshVPN()

        }

    }

    /// Dispatches a volume ejection request through `onEjectDriveWithToken`, falling back to `onEjectDrive`.
    ///
    /// - Parameters:
    ///   - volumeUUID: The UUID of the volume to eject.
    ///   - connectionToken: The optional mount-epoch token binding the ejection request.
    ///
    /// - Throws: Any error thrown by the wired ejection hook.
    public func ejectDrive(volumeUUID: String, connectionToken: String?) async throws {

        if let onEjectDriveWithToken {

            try await onEjectDriveWithToken(volumeUUID, connectionToken)

        } else if let onEjectDrive {

            try await onEjectDrive(volumeUUID)

        }

    }

    /// Dispatches an untokenized volume ejection request by forwarding `nil` for `connectionToken`.
    ///
    /// - Parameter volumeUUID: The UUID of the volume to eject.
    ///
    /// - Throws: Any error thrown by the wired ejection hook.
    public func ejectDrive(volumeUUID: String) async throws {

        try await ejectDrive(volumeUUID: volumeUUID, connectionToken: nil)

    }

    /// Replaces `activeAssertion` with an authoritative host-pushed state and emits on `onAssertionChanged`
    /// without duplicating unchanged snapshots or synthesizing local provider signals.
    ///
    /// - Parameter state: The active sleep assertion reported by the host, or `nil` when none is held.
    public func pushSleepAssertion(_ state: SleepAssertionState?) {

        assertionRevision &+= 1
        let previousAuthoritative = lastAuthoritativeSleepAssertion
        let previousActive        = activeAssertion
        if state == nil, previousActive != nil { assertionOwner = nil }
        if previousActive != state { assertionChangeRevision &+= 1 }
        lastAuthoritativeSleepAssertion = .some(state)
        activeAssertion = state

        if let previousAuthoritative {

            guard previousAuthoritative != state else { return }

        } else if state == nil && previousActive == nil {

            return

        }
        onAssertionChanged.replaceSnapshot(state)

    }

    /// Invokes `onAcquireSleepAssertion` and records `state` locally only on legacy hosts that do not push
    /// authoritative `sleepAssertionChanged` updates.
    ///
    /// - Parameter state: The sleep assertion parameters to acquire.
    ///
    /// - Throws: Any error thrown by `onAcquireSleepAssertion`.
    public func acquireAssertion(_ state: SleepAssertionState) async throws {

        let owner = UUID()
        try await acquireAssertion(state, owner: owner)
        if Task.isCancelled {

            try? await Task { @MainActor in

                try await releaseOwnedAssertion(id: state.assertionID, owner: owner)

            }.value
            throw CancellationError()

        }

    }

    func acquireAssertion(_ state: SleepAssertionState, owner: UUID) async throws {

        try Task.checkCancellation()
        // Only one assertion can be active. Expiry of its predecessor must not invalidate a pending grant.
        let session = assertionSession
        while let pending = pendingAssertion {

            _ = await pending.task.result
            try Task.checkCancellation()
            guard assertionSession == session else { throw MacHooServiceError.inactive }

        }
        assertionRevision &+= 1
        let revision = assertionRevision
        let changeRevision = assertionChangeRevision
        // Once the request is sent, keep the bounded reply alive so a cancelled caller can release a grant.
        let task = Task { @MainActor in

            guard pendingAssertion?.owner == owner else { throw MacHooServiceError.inactive }
            defer {

                if pendingAssertion?.owner == owner { pendingAssertion = nil }

            }
            do {

                try await onAcquireSleepAssertion?(state)

            } catch {

                // The provider may have committed before its reply was lost. A replay of the previous
                // snapshot alone is not evidence that this request acquired the lease.
                if pendingAssertion?.owner == owner, assertionChangeRevision != changeRevision,
                   let granted = activeAssertion,
                   granted.assertionID == state.assertionID, granted.mode == state.mode, granted.reason == state.reason {

                    try? await releaseAssertion(id: state.assertionID)

                }
                throw error

            }
            guard pendingAssertion?.owner == owner else { return }
            assertionOwner = owner
            if lastAuthoritativeSleepAssertion == nil, assertionRevision == revision {

                activeAssertion = state

            }

        }
        pendingAssertion = (owner, task)
        do {

            try await task.value

        } catch {

            try Task.checkCancellation()
            throw error

        }

    }

    func releaseOwnedAssertion(id: String, owner: UUID) async throws {

        while assertionOwner == owner, let pending = pendingAssertion {

            _ = await pending.task.result

        }
        guard assertionOwner == owner else { return }
        try await releaseAssertion(id: id)

    }

    /// Invokes `onReleaseSleepAssertion` and clears `activeAssertion` locally only on legacy hosts that do not
    /// push authoritative `sleepAssertionChanged` updates.
    ///
    /// - Parameter assertionID: The identifier of the assertion to release.
    ///
    /// - Throws: Any error thrown by `onReleaseSleepAssertion`.
    public func releaseAssertion(id assertionID: String) async throws {

        let matches = activeAssertion?.assertionID == assertionID
        if matches { assertionRevision &+= 1 }
        let revision = assertionRevision
        let owner = assertionOwner
        try await onReleaseSleepAssertion?(assertionID)
        if matches, assertionOwner == owner { assertionOwner = nil }
        if lastAuthoritativeSleepAssertion == nil, matches, assertionRevision == revision {

            activeAssertion = nil

        }

    }

    /// Invokes `onPresentOverlay` when wired, then updates `activeOverlays` and emits an overlay presentation update
    /// if the operation has not been superseded, cancelled, revoked, or torn down.
    ///
    /// - Parameters:
    ///   - descriptor: The overlay surface descriptor to present.
    ///   - metadata: Key-value metadata forwarded to the host renderer.
    ///
    /// - Throws: `CancellationError` or any error thrown by `onPresentOverlay`.
    public func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, metadata: [String: String]) async throws {

        try Task.checkCancellation()
        if let overlayPluginID, descriptor.pluginID != overlayPluginID {

            throw MacHooError.invalidWirePayload(reason: "An overlay must belong to the active plugin.")

        }
        if let onPresentOverlay {

            let operation = beginOverlayOperation(for: descriptor.id)
            defer { finishOverlayOperation(operation, for: descriptor.id) }
            try await onPresentOverlay(descriptor, metadata)
            try Task.checkCancellation()
            guard pendingOverlays[descriptor.id] == operation else { return }

        } else {

            pendingOverlays.removeValue(forKey: descriptor.id)

        }

        activeOverlays.removeAll { $0.id == descriptor.id }
        activeOverlays.append(descriptor)
        onOverlayChanged.emit(OverlaySurfaceUpdate(descriptor: descriptor, action: .present, metadata: metadata))

    }

    /// Validates `descriptor` and `content`, invokes `onPresentOverlayContent`, then updates `activeOverlays`
    /// and emits an overlay presentation update if the operation has not been superseded, cancelled, revoked,
    /// or torn down.
    ///
    /// Fails closed with `MacHooServiceError.unavailable` when `onPresentOverlayContent` is `nil`, without
    /// falling back to `onPresentOverlay` or mutating overlay state.
    ///
    /// - Parameters:
    ///   - descriptor: The overlay surface descriptor to present.
    ///   - content: The validated declarative `MacHooViewNode` tree rendered inside the overlay surface.
    ///
    /// - Throws: `CancellationError`, `MacHooServiceError.unavailable`, `MacHooError`, or any error thrown
    ///   by `onPresentOverlayContent`.
    public func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, content: MacHooViewNode) async throws {

        try Task.checkCancellation()
        guard let onPresentOverlayContent else { throw MacHooServiceError.unavailable }
        if let overlayPluginID, descriptor.pluginID != overlayPluginID {

            throw MacHooError.invalidWirePayload(reason: "An overlay must belong to the active plugin.")

        }
        _ = try OverlayContentCodec.validateAndEncode(descriptor: descriptor, content: content)

        let operation = beginOverlayOperation(for: descriptor.id)
        defer { finishOverlayOperation(operation, for: descriptor.id) }
        try await onPresentOverlayContent(descriptor, content)
        try Task.checkCancellation()
        guard pendingOverlays[descriptor.id] == operation else { return }

        activeOverlays.removeAll { $0.id == descriptor.id }
        activeOverlays.append(descriptor)
        onOverlayChanged.emit(OverlaySurfaceUpdate(descriptor: descriptor, action: .present))

    }

    /// Invokes `onDismissOverlay` when wired, then removes `surfaceID` from `activeOverlays` and emits a dismissal
    /// update if present and the operation has not been superseded, cancelled, revoked, or torn down.
    ///
    /// - Parameter surfaceID: The identifier of the overlay surface to dismiss.
    ///
    /// - Throws: `CancellationError` or any error thrown by `onDismissOverlay`.
    public func dismissOverlay(id surfaceID: String) async throws {

        try Task.checkCancellation()
        if let onDismissOverlay {

            let operation = beginOverlayOperation(for: surfaceID)
            defer { finishOverlayOperation(operation, for: surfaceID) }
            try await onDismissOverlay(surfaceID)
            try Task.checkCancellation()
            guard pendingOverlays[surfaceID] == operation else { return }

        } else {

            pendingOverlays.removeValue(forKey: surfaceID)

        }

        let removed = activeOverlays.first { $0.id == surfaceID }
        activeOverlays.removeAll { $0.id == surfaceID }

        if let removed {

            onOverlayChanged.emit(OverlaySurfaceUpdate(descriptor: removed, action: .dismiss))

        }

    }

    /// Invokes `onWriteClipboard` to copy `text` onto the host pasteboard.
    ///
    /// - Parameter text: The plain text to write.
    ///
    /// - Throws: Any error thrown by `onWriteClipboard`.
    public func writeText(_ text: String) async throws {

        if let onWriteClipboard { try await onWriteClipboard(text) }

    }

    /// Invokes `onRunShortcut` to run a named Apple Shortcut.
    ///
    /// - Parameters:
    ///   - name: The exact name of the Shortcut to execute.
    ///   - input: An optional text input passed to the Shortcut.
    ///
    /// - Throws: Any error thrown by `onRunShortcut`.
    public func runShortcut(named name: String, input: String?) async throws {

        if let onRunShortcut { try await onRunShortcut(name, input) }

    }

    /// Validates `surface` and invokes `onPublishSurface`.
    ///
    /// - Parameter surface: The declarative surface payload to publish.
    ///
    /// - Throws: `MacHooError` if `surface` fails validation, or any error thrown by `onPublishSurface`.
    public func publishSurface(_ surface: SurfaceUpsertPayload) async throws {

        try surface.validate()
        if let onPublishSurface { try await onPublishSurface(surface) }

    }

    /// Validates `patch` and invokes `onPatchSurface`.
    ///
    /// - Parameter patch: The incremental surface patch payload to apply.
    ///
    /// - Throws: `MacHooError` if `patch` fails validation, or any error thrown by `onPatchSurface`.
    public func patchSurface(_ patch: SurfacePatchPayload) async throws {

        try patch.validate()
        if let onPatchSurface { try await onPatchSurface(patch) }

    }

    /// Invokes `onDismissSurface` to dismiss matching plugin surfaces.
    ///
    /// - Parameters:
    ///   - surfaceID: A specific surface identifier, or `nil` to match all identifiers.
    ///   - kind: A specific surface kind, or `nil` to match all kinds.
    ///
    /// - Throws: Any error thrown by `onDismissSurface`.
    public func dismissSurface(id surfaceID: String?, kind: MacHooSurfaceKind?) async throws {

        if let onDismissSurface { try await onDismissSurface(surfaceID, kind) }

    }

    /// Validates `payload` and invokes `onSyncContributions`.
    ///
    /// - Parameter payload: The contribution synchronization snapshot.
    ///
    /// - Throws: `MacHooError` if `payload` fails validation, or any error thrown by `onSyncContributions`.
    public func syncContributions(_ payload: ContributionSyncPayload) async throws {

        try payload.validate()
        if let onSyncContributions { try await onSyncContributions(payload) }

    }

    /// Validates `result` and invokes `onSubmitMCPResult`.
    ///
    /// - Parameter result: The MCP tool execution result payload.
    ///
    /// - Throws: `MacHooError` if `result` fails validation, or any error thrown by `onSubmitMCPResult`.
    public func submitMCPResult(_ result: MCPToolResultPayload) async throws {

        try result.validate()
        if let onSubmitMCPResult { try await onSubmitMCPResult(result) }

    }

    /// Validates `payload` and invokes `onSubmitLauncherResults`.
    ///
    /// - Parameter payload: Dynamic Launcher query results payload.
    public func submitLauncherResults(_ payload: LauncherQueryResultPayload) async throws {

        try payload.validate()
        if let onSubmitLauncherResults { try await onSubmitLauncherResults(payload) }

    }

    /// Dispatches a correlated `MediaCommandRequest` through `onMediaCommandRequest` or legacy transport fallback.
    ///
    /// - Parameter request: Typed media command request.
    ///
    /// - Returns: Confirmed `MediaCommandResult`.
    public func sendCommand(_ request: MediaCommandRequest) async throws -> MediaCommandResult {

        if let onMediaCommandRequest {

            let result = try await onMediaCommandRequest(request)
            onCommandResult.emit(result)
            return result

        }
        switch request.action {
        case .playPause:
            try await sendTransportCommand(.playPause)
            return MediaCommandResult(
                requestID: request.requestID, status: .timedOut,
                reason: "Legacy transport did not provide confirmed readback."
            )
        case .nextTrack:
            try await sendTransportCommand(.nextTrack)
            return MediaCommandResult(
                requestID: request.requestID, status: .timedOut,
                reason: "Legacy transport did not provide confirmed readback."
            )
        case .previousTrack:
            try await sendTransportCommand(.previousTrack)
            return MediaCommandResult(
                requestID: request.requestID, status: .timedOut,
                reason: "Legacy transport did not provide confirmed readback."
            )
        default:
            return MediaCommandResult(
                requestID: request.requestID,
                status: .rejected,
                reason: "Host media bridge has no extended command handler."
            )
        }

    }

    /// Stores `lyrics` in `currentLyrics` and emits it on `onLyricsChanged`.
    public func pushMediaLyrics(_ lyrics: MediaLyricsSnapshot?) {

        if lyrics != nil && !permitsAny(.mediaLyrics) { return }
        currentLyrics = lyrics
        onLyricsChanged.replaceSnapshot(lyrics)

    }

    /// Dispatches an on-demand lyric load/retry request to the host when `.mediaLyrics` is permitted.
    public func requestLyrics(forceRetry: Bool) async {

        guard permitsAny(.mediaLyrics), let onRequestLyrics else { return }
        await onRequestLyrics(forceRetry)

    }

    /// Releases foreground lyric pane demand when `.mediaLyrics` is permitted.
    public func withdrawLyricsDemand() {

        guard permitsAny(.mediaLyrics), let onWithdrawLyricsDemand else { return }
        onWithdrawLyricsDemand()

    }

    /// Emits a confirmed `MediaCommandResult` on `onCommandResult`.
    public func pushMediaCommandResult(_ result: MediaCommandResult) {

        onCommandResult.emit(result)

    }

    /// Emits a live Launcher search query on `onLauncherQuery`.
    public func pushLauncherQuery(_ event: LauncherQueryEvent) {

        onLauncherQuery.emit(event)

    }

    /// Emits a global hotkey event on `onHotkeyTriggered`.
    public func pushHotkeyTriggered(_ event: HotkeyTriggeredEvent) {

        onHotkeyTriggered.emit(event)

    }

    /// Replaces `connectedDevices` and emits on `onDevicesChanged`.
    public func pushConnectedDevices(_ devices: [ConnectedDeviceSnapshot]) {

        connectedDevices = devices
        onDevicesChanged.replaceSnapshot(devices)

    }

    /// Emits an incoming inter-extension intent invocation on `onIntentInvoked`.
    public func pushExtensionIntent(_ invocation: ExtensionIntentInvocation) {

        onIntentInvoked.emit(invocation)

    }

    /// Reads a scoped secret via `onReadSecret`.
    public func readSecret(forKey key: String) async throws -> String? {

        try await onReadSecret?(key)

    }

    /// Writes a scoped secret via `onWriteSecret`.
    public func writeSecret(_ value: String, forKey key: String) async throws {

        try await onWriteSecret?(value, key)

    }

    /// Deletes a scoped secret via `onDeleteSecret`.
    public func deleteSecret(forKey key: String) async throws {

        try await onDeleteSecret?(key)

    }

    /// Initiates OAuth2 PKCE authorization via `onAuthorizeOAuth`.
    public func authorize(_ request: OAuthTokenRequest) async throws -> OAuthTokenStatus {

        try request.validate()
        if let onAuthorizeOAuth { return try await onAuthorizeOAuth(request) }
        return OAuthTokenStatus(providerID: request.providerID, isAuthorized: false)

    }

    /// Queries OAuth token status via `onOAuthStatus`.
    public func tokenStatus(for providerID: String) async throws -> OAuthTokenStatus {

        if let onOAuthStatus { return try await onOAuthStatus(providerID) }
        return OAuthTokenStatus(providerID: providerID, isAuthorized: false)

    }

    /// Revokes OAuth tokens via `onRevokeOAuth`.
    public func revoke(providerID: String) async throws {

        try await onRevokeOAuth?(providerID)

    }

    /// Validates and registers a global hotkey via `onRegisterHotkey`.
    public func registerHotkey(_ binding: HotkeyBinding) async throws {

        try binding.validate()
        try await onRegisterHotkey?(binding)

    }

    /// Unregisters a global hotkey via `onUnregisterHotkey`.
    public func unregisterHotkey(id: String) async throws {

        try await onUnregisterHotkey?(id)

    }

    /// Queries active window geometry via `onQueryActiveWindow`.
    public func activeWindowFrame() async throws -> WindowFrameSnapshot? {

        try await onQueryActiveWindow?()

    }

    /// Applies a window snap command via `onPerformWindowSnap`.
    public func performSnap(_ action: WindowSnapAction) async throws {

        try await onPerformWindowSnap?(action)

    }

    /// Presents a scoped file dialog via `onPresentFileDialog`.
    public func presentFileDialog(_ request: FileDialogRequest) async throws -> FileDialogResult {

        if let onPresentFileDialog { return try await onPresentFileDialog(request) }
        return FileDialogResult(cancelled: true)

    }

    /// Validates and runs an on-device AI assist task via `onRunAIAssist`.
    public func run(_ request: AIAssistRequest) async throws -> AIAssistResponse {

        try request.validate()
        if let onRunAIAssist { return try await onRunAIAssist(request) }
        return AIAssistResponse(outputText: "", isOnDevice: false)

    }

    /// Invokes a peer extension intent via `onInvokeExtensionIntent`.
    public func invokeIntent(_ invocation: ExtensionIntentInvocation) async throws -> ExtensionIntentResult {

        if let onInvokeExtensionIntent { return try await onInvokeExtensionIntent(invocation) }
        return ExtensionIntentResult(
            invocationID: invocation.invocationID,
            pluginID: invocation.targetPluginID,
            isError: true,
            errorMessage: "No inter-extension intent router is attached to this host."
        )

    }

    /// Submits an inter-extension intent result via `onSubmitExtensionIntentResult`.
    public func submitIntentResult(_ result: ExtensionIntentResult) async throws {

        try await onSubmitExtensionIntentResult?(result)

    }

    /// Monotonic generation incremented on `invalidateSession()` so suspended async reads from a torn-down session fail closed.
    private var capabilitySessionGeneration: UInt64 = 0

    // MARK: - Extended Native Media Capabilities

    private func permitsAny(_ permissions: PluginPermission...) -> Bool {

        // Legacy hosts without a permission report preserve backwards compatibility; once a report is
        // pushed, denied/revoked capabilities must fail closed before and after provider dispatch.
        guard let granted = permissionReport?.granted else { return true }
        return permissions.contains { granted.contains($0) }

    }

    /// Stores `snapshot` in `currentEqualizer` and delivers it with snapshot-replacement semantics.
    public func pushEqualizer(_ snapshot: MediaEqualizerSnapshot?) {

        if snapshot != nil && !permitsAny(.mediaRead, .mediaControl) { return }
        currentEqualizer = snapshot
        onEqualizerChanged.replaceSnapshot(snapshot)

    }

    /// Stores `routes` in `currentRoutes` and delivers them with snapshot-replacement semantics.
    public func pushAudioRoutes(_ routes: [AudioOutputRoute]) {

        if !routes.isEmpty && !permitsAny(.audioDevice) { return }
        currentRoutes = routes
        onRoutesChanged.replaceSnapshot(routes)

    }

    public func search(query: String, limit: Int) async throws -> MediaSearchResults {

        let sessionGen = capabilitySessionGeneration
        guard permitsAny(.mediaRead, .mediaControl), let onSearchCatalog else { return .empty }
        let results = try await onSearchCatalog(query, max(1, min(limit, 100)))
        guard capabilitySessionGeneration == sessionGen, permitsAny(.mediaRead, .mediaControl) else { return .empty }
        return results

    }

    public func loadArtist(id: String) async throws -> MediaArtistDetail? {

        let sessionGen = capabilitySessionGeneration
        guard permitsAny(.mediaRead, .mediaControl), let onLoadArtist else { return nil }
        let detail = try await onLoadArtist(id)
        guard capabilitySessionGeneration == sessionGen, permitsAny(.mediaRead, .mediaControl) else { return nil }
        return detail

    }

    public func loadMostPlayed(limit: Int) async throws -> [MediaCatalogItem] {

        let sessionGen = capabilitySessionGeneration
        guard permitsAny(.mediaRead, .mediaControl), let onLoadMostPlayed else { return [] }
        let items = try await onLoadMostPlayed(max(1, min(limit, 100)))
        guard capabilitySessionGeneration == sessionGen, permitsAny(.mediaRead, .mediaControl) else { return [] }
        return items

    }

    public func loadPlaylists() async throws -> [MediaPlaylistSummary] {

        let sessionGen = capabilitySessionGeneration
        guard permitsAny(.mediaRead, .mediaControl), let onLoadPlaylists else { return [] }
        let playlists = try await onLoadPlaylists()
        guard capabilitySessionGeneration == sessionGen, permitsAny(.mediaRead, .mediaControl) else { return [] }
        return playlists

    }

    public func playCatalogItem(id: String, kind: MediaCatalogItemKind) async throws {

        guard permitsAny(.mediaControl) else { throw MacHooServiceError.denied(.mediaControl) }
        try await onPlayCatalogItem?(id, kind)

    }

    public func addTrackToPlaylist(trackID: String, playlistID: String) async throws {

        guard permitsAny(.mediaControl) else { throw MacHooServiceError.denied(.mediaControl) }
        try await onAddTrackToPlaylist?(trackID, playlistID)

    }

    public func liveSpectrumLevels() -> [Double] {

        guard permitsAny(.mediaRead, .mediaControl) else { return [] }
        return (onLiveSpectrumLevels?() ?? []).map { $0.isFinite ? min(max($0, 0), 1) : 0 }

    }

    public func setEnabled(_ enabled: Bool) async throws {

        guard permitsAny(.mediaControl) else { throw MacHooServiceError.denied(.mediaControl) }
        try await onSetEqualizerEnabled?(enabled)

    }

    public func selectPreset(_ name: String) async throws {

        guard permitsAny(.mediaControl) else { throw MacHooServiceError.denied(.mediaControl) }
        try await onSelectEqualizerPreset?(name)

    }

    public func setBandGains(_ gainsDB: [Double]) async throws {

        guard permitsAny(.mediaControl) else { throw MacHooServiceError.denied(.mediaControl) }
        try await onSetEqualizerBands?(gainsDB.map { $0.isFinite ? min(max($0, -12), 12) : 0 })

    }

    public func setPreamp(_ preampDB: Double) async throws {

        guard permitsAny(.mediaControl) else { throw MacHooServiceError.denied(.mediaControl) }
        let clamped = preampDB.isFinite ? min(max(preampDB, -12), 12) : 0
        try await onSetEqualizerPreamp?(clamped)

    }

    public func setAutomixEnabled(_ enabled: Bool) async throws {

        guard permitsAny(.mediaControl) else { throw MacHooServiceError.denied(.mediaControl) }
        try await onSetAutomixEnabled?(enabled)

    }

    public func artworkData(forTrackID trackID: String) -> Data? {

        guard permitsAny(.mediaRead, .mediaControl) else { return nil }
        if let onResolveArtworkData { return onResolveArtworkData(trackID) }
        return currentPlayback?.trackID == trackID ? currentPlayback?.artworkData : nil

    }

    public func motionArtworkURL(forReference reference: String) -> URL? {

        guard permitsAny(.mediaRead, .mediaControl) else { return nil }
        return onResolveMotionArtworkURL?(reference)

    }

    public func selectRoute(id: String) async throws {

        guard permitsAny(.audioDevice) else { throw MacHooServiceError.denied(.audioDevice) }
        try await onSelectAudioRoute?(id)

    }

    public func setRouteSelected(id: String, selected: Bool) async throws {

        guard permitsAny(.audioDevice) else { throw MacHooServiceError.denied(.audioDevice) }
        try await onSetAudioRouteSelected?(id, selected)

    }

    public func setRouteVolume(id: String, volume: Double) async throws {

        guard permitsAny(.audioDevice) else { throw MacHooServiceError.denied(.audioDevice) }
        let clamped = volume.isFinite ? min(max(volume, 0), 1) : 0
        try await onSetAudioRouteVolume?(id, clamped)

    }

}
