import Foundation
import MacHooUI

// MARK: - Media Control v2 (Confirmed Readback & Rich Playback State)

/// Enumerates repeat modes supported by media players.
public enum MediaRepeatMode: String, CaseIterable, Sendable, Hashable, Codable {

    /// Repeat disabled.
    case off

    /// Repeat the active queue or album.
    case all

    /// Repeat the currently playing track.
    case one

}

/// Represents a single upcoming or historical item in the active media playback queue.
public struct MediaQueueItem: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Stable host-assigned queue item identifier.
    public let id: String

    /// Track or item title.
    public let title: String

    /// Artist or creator display name.
    public let artist: String

    /// Optional album name.
    public let album: String?

    /// Total duration in seconds.
    public let duration: TimeInterval

    /// Optional hint indicating whether the active player permits jumping directly to this queue row.
    public let canPlay: Bool?

    /// Optional hint indicating whether the active player permits removing this queue row.
    public let canRemove: Bool?

    // MARK: - Lifecycle

    /// Creates a media queue item descriptor.
    ///
    /// - Parameters:
    ///   - id: Stable queue item identifier.
    ///   - title: Track title.
    ///   - artist: Artist name.
    ///   - album: Optional album title; defaults to `nil`.
    ///   - duration: Track duration in seconds; defaults to `0`.
    ///   - canPlay: Optional flag indicating whether this row can be played directly; defaults to `nil`.
    ///   - canRemove: Optional flag indicating whether this row can be removed; defaults to `nil`.
    public init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval = 0,
        canPlay: Bool? = nil,
        canRemove: Bool? = nil
    ) {

        self.id        = id
        self.title     = title
        self.artist    = artist
        self.album     = album
        self.duration  = max(0, duration)
        self.canPlay   = canPlay
        self.canRemove = canRemove

    }

}

/// Represents a typed media write action with explicit target parameters for confirmed host readback.
public enum MediaControlAction: Sendable, Hashable, Codable {

    /// Toggles play/pause on the active media controller.
    case playPause

    /// Advances to the next track.
    case nextTrack

    /// Returns to the previous track or restarts the current track.
    case previousTrack

    /// Seeks to `positionSeconds` within the active track.
    case seek(positionSeconds: Double)

    /// Sets player output volume within `0.0...1.0`.
    case setVolume(Double)

    /// Changes the active repeat mode.
    case setRepeatMode(MediaRepeatMode)

    /// Enables or disables shuffle playback.
    case setShuffle(Bool)

    /// Marks or unmarks the active track as favorite/loved.
    case setFavorite(Bool)

    /// Jumps directly to `queueItemID` in the active queue.
    case playQueueItem(id: String)

    /// Reorders `id` within the active queue ahead of `beforeID` (or to the end when `beforeID == nil`).
    case moveQueueItem(id: String, beforeID: String?)

    /// Removes `id` from the active queue.
    case removeQueueItem(id: String)

    /// Requests a fresh read of the active player's playback queue.
    case refreshQueue

    /// Routes audio output to `deviceID`.
    case selectOutputDevice(id: String)

}

/// Correlates a typed `MediaControlAction` with caller expectations so hosts reject stale clicks across track swaps.
///
/// Hosts execute each request at most once and never auto-retry writes silently on transient failures.
public struct MediaCommandRequest: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Unique correlation identifier echoed verbatim in `MediaCommandResult`.
    public let requestID: String

    /// Optional expected `trackID`; host rejects the command with `.staleTrack` if playback moved on.
    public let expectedTrackID: String?

    /// Optional expected host media session identifier.
    public let expectedSessionID: String?

    /// Typed media control action to perform.
    public let action: MediaControlAction

    // MARK: - Lifecycle

    /// Creates a correlated media control request.
    ///
    /// - Parameters:
    ///   - requestID: Unique request identifier; defaults to a fresh UUID string.
    ///   - expectedTrackID: Optional track guard preventing stale clicks from mutating a newer track.
    ///   - expectedSessionID: Optional media session guard.
    ///   - action: Typed media control action.
    public init(
        requestID: String = UUID().uuidString,
        expectedTrackID: String? = nil,
        expectedSessionID: String? = nil,
        action: MediaControlAction
    ) {

        self.requestID         = requestID
        self.expectedTrackID   = expectedTrackID
        self.expectedSessionID = expectedSessionID
        self.action            = action

    }

}

/// Classifies the host's confirmed readback status for a `MediaCommandRequest`.
public enum MediaCommandStatus: String, Sendable, Hashable, Codable {

    /// The command executed and readback confirmed the resulting playback state.
    case confirmed

    /// The active track changed before the command could apply; no write was performed.
    case staleTrack

    /// The command was denied by permissions or rejected by the media player.
    case rejected

    /// The media player did not confirm readback within the host's bounded deadline (no automatic retry).
    case timedOut

}

/// Carries confirmed readback for a `MediaCommandRequest` so plugins never show premature failure toasts.
public struct MediaCommandResult: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Request identifier echoed from `MediaCommandRequest.requestID`.
    public let requestID: String

    /// Confirmed execution outcome.
    public let status: MediaCommandStatus

    /// Optional active track identifier observed by the host during readback.
    public let activeTrackID: String?

    /// Latest readback playback snapshot when available.
    public let confirmedSnapshot: MediaPlaybackSnapshot?

    /// Optional human-readable diagnostic explaining rejection or timeout.
    public let reason: String?

    // MARK: - Lifecycle

    /// Creates a confirmed media command readback result.
    ///
    /// - Parameters:
    ///   - requestID: Correlated request identifier.
    ///   - status: Confirmed execution outcome.
    ///   - activeTrackID: Optional active track identifier observed during readback.
    ///   - confirmedSnapshot: Confirmed snapshot observed after command execution, or `nil`.
    ///   - reason: Optional diagnostic explanation.
    public init(
        requestID: String,
        status: MediaCommandStatus,
        activeTrackID: String? = nil,
        confirmedSnapshot: MediaPlaybackSnapshot? = nil,
        reason: String? = nil
    ) {

        self.requestID         = requestID
        self.status            = status
        self.activeTrackID     = activeTrackID ?? confirmedSnapshot?.trackID
        self.confirmedSnapshot = confirmedSnapshot
        self.reason            = reason

    }

}

/// Describes the host's current lyric resolution phase for the active track.
public enum MediaLyricsLoadState: String, Sendable, Hashable, Codable {

    /// No lyrics load has started yet.
    case idle

    /// Host is actively fetching word-timed lyrics.
    case loading

    /// Host is waiting for the media app to populate native lyric data.
    case waiting

    /// Word-timed or synchronized lyrics are ready for display.
    case ready

    /// Track is confirmed instrumental with no vocal lyrics.
    case instrumental

    /// No lyrics are available for this track.
    case unavailable

    /// Lyric lookup failed due to a transient error.
    case failed

}

/// Carries word-timed lyrics and optional romanization for a specific track without per-frame IPC streaming.
public struct MediaLyricsSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Stable track identifier matching `MediaPlaybackSnapshot.trackID`.
    public let trackID: String

    /// Ordered word-timed lyric lines rendered locally by the host timeline engine.
    public let lines: [MacHooTimedLyricLine]

    /// Indicates whether at least one line includes romanization/transliteration text.
    public let hasRomanization: Bool

    /// Host's current resolution state for this track's lyrics.
    public let loadState: MediaLyricsLoadState

    // MARK: - Lifecycle

    /// Creates a word-timed lyrics snapshot.
    ///
    /// - Parameters:
    ///   - trackID: Stable track identifier.
    ///   - lines: Ordered word-timed lyric lines.
    ///   - hasRomanization: Pass `true` when romanization text is present.
    ///   - loadState: Optional explicit host load state; defaults to `.ready` when `lines` is non-empty and `.unavailable` otherwise.
    public init(
        trackID: String,
        lines: [MacHooTimedLyricLine],
        hasRomanization: Bool = false,
        loadState: MediaLyricsLoadState? = nil
    ) {

        self.trackID         = trackID
        self.lines           = lines
        self.hasRomanization = hasRomanization
        self.loadState       = loadState ?? (lines.isEmpty ? .unavailable : .ready)

    }

    private enum CodingKeys: String, CodingKey {

        case trackID
        case lines
        case hasRomanization
        case loadState

    }

    public init(from decoder: any Decoder) throws {

        let container       = try decoder.container(keyedBy: CodingKeys.self)
        let trackID         = try container.decode(String.self, forKey: .trackID)
        let lines           = try container.decode([MacHooTimedLyricLine].self, forKey: .lines)
        let hasRomanization = try container.decodeIfPresent(Bool.self, forKey: .hasRomanization) ?? false
        let loadState       = try container.decodeIfPresent(MediaLyricsLoadState.self, forKey: .loadState)
        self.init(trackID: trackID, lines: lines, hasRomanization: hasRomanization, loadState: loadState)

    }

}

// MARK: - Scoped Keychain Secrets Capability

/// Provides host-mediated, plugin-scoped macOS Keychain storage so API keys and tokens never land in plaintext JSON.
@MainActor
public protocol SecretsCapability: AnyObject {

    /// Reads a UTF-8 secret scoped exclusively to the calling plugin's Keychain namespace.
    ///
    /// - Parameter key: Secret identifier within the plugin's Keychain scope.
    ///
    /// - Returns: The stored secret string, or `nil` when absent.
    func readSecret(forKey key: String) async throws -> String?

    /// Stores or replaces a UTF-8 secret in the calling plugin's Keychain namespace.
    ///
    /// - Parameters:
    ///   - value: Secret text to persist (redacted from host Dev Inspector logs).
    ///   - key: Secret identifier within the plugin's Keychain scope.
    func writeSecret(_ value: String, forKey key: String) async throws

    /// Deletes a stored secret from the calling plugin's Keychain namespace.
    ///
    /// - Parameter key: Secret identifier to delete.
    func deleteSecret(forKey key: String) async throws

}

// MARK: - OAuth2 PKCE Capability

/// Describes a host-mediated OAuth2 PKCE authorization request executed via `ASWebAuthenticationSession`.
public struct OAuthTokenRequest: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Logical provider tag (for example `"github"`, `"linear"`, or `"spotify"`).
    public let providerID: String

    /// HTTPS authorization endpoint URL.
    public let authorizationURL: String

    /// HTTPS token exchange endpoint URL.
    public let tokenURL: String

    /// OAuth public client identifier.
    public let clientID: String

    /// Requested OAuth scopes.
    public let scopes: [String]

    /// Custom callback URL scheme handled by the host authentication session.
    public let callbackScheme: String

    // MARK: - Lifecycle

    /// Creates an OAuth2 PKCE authorization request.
    ///
    /// - Parameters:
    ///   - providerID: Logical provider identifier.
    ///   - authorizationURL: HTTPS authorization URL.
    ///   - tokenURL: HTTPS token exchange URL.
    ///   - clientID: Public OAuth client identifier.
    ///   - scopes: Requested OAuth scope strings.
    ///   - callbackScheme: Callback scheme registered by the host.
    public init(
        providerID: String,
        authorizationURL: String,
        tokenURL: String,
        clientID: String,
        scopes: [String] = [],
        callbackScheme: String
    ) {

        self.providerID       = providerID
        self.authorizationURL = authorizationURL
        self.tokenURL         = tokenURL
        self.clientID         = clientID
        self.scopes           = scopes
        self.callbackScheme   = callbackScheme

    }

    /// Validates HTTPS endpoints and non-empty OAuth fields.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` if any endpoint is non-HTTPS or empty.
    public func validate() throws(MacHooError) {

        guard !providerID.isEmpty, !clientID.isEmpty, !callbackScheme.isEmpty else {

            throw .invalidWirePayload(reason: "OAuth request requires non-empty providerID, clientID, and callbackScheme.")

        }
        for raw in [authorizationURL, tokenURL] {

            guard let url = URL(string: raw), url.scheme?.lowercased() == "https", url.host != nil else {

                throw .invalidWirePayload(reason: "OAuth endpoints must use HTTPS with a valid host.")

            }

        }

    }

}

/// Summarizes an OAuth2 PKCE grant managed by the host Keychain without exposing refresh tokens to disk.
public struct OAuthTokenStatus: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Logical provider identifier.
    public let providerID: String

    /// Indicates whether the host currently holds a valid token for this provider.
    public let isAuthorized: Bool

    /// Optional expiration timestamp of the active access token.
    public let expiresAt: Date?

    /// Granted scope strings.
    public let grantedScopes: [String]

    // MARK: - Lifecycle

    /// Creates an OAuth token status summary.
    ///
    /// - Parameters:
    ///   - providerID: Logical provider identifier.
    ///   - isAuthorized: `true` when an active grant exists.
    ///   - expiresAt: Optional token expiry date.
    ///   - grantedScopes: Granted scope identifiers.
    public init(
        providerID: String,
        isAuthorized: Bool,
        expiresAt: Date? = nil,
        grantedScopes: [String] = []
    ) {

        self.providerID    = providerID
        self.isAuthorized  = isAuthorized
        self.expiresAt     = expiresAt
        self.grantedScopes = grantedScopes

    }

}

/// Provides host-mediated OAuth2 PKCE sign-in and Keychain-backed token status without per-plugin HTTP servers.
@MainActor
public protocol OAuthCapability: AnyObject {

    /// Starts an interactive OAuth2 PKCE sign-in flow mediated by the host.
    ///
    /// - Parameter request: Validated OAuth2 PKCE request descriptor.
    ///
    /// - Returns: Resulting `OAuthTokenStatus` after user consent and token exchange.
    func authorize(_ request: OAuthTokenRequest) async throws -> OAuthTokenStatus

    /// Reads the current authorization status for `providerID`.
    ///
    /// - Parameter providerID: Logical provider identifier.
    ///
    /// - Returns: Current `OAuthTokenStatus`.
    func tokenStatus(for providerID: String) async throws -> OAuthTokenStatus

    /// Revokes and removes stored OAuth tokens for `providerID`.
    ///
    /// - Parameter providerID: Logical provider identifier.
    func revoke(providerID: String) async throws

}

// MARK: - Centralized Global Hotkeys Capability

/// Describes a modifier-key shortcut registered through the host's single global event tap (zero extra wakeups).
public struct HotkeyBinding: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Plugin-scoped hotkey identifier.
    public let id: String

    /// Human-readable title displayed in host hotkey Settings and conflict dialogs.
    public let title: String

    /// Lowercase ASCII key equivalent (for example `"k"`, `"space"`, `"return"`).
    public let key: String

    /// Modifier flags (subset of `"command"`, `"option"`, `"control"`, `"shift"`).
    public let modifiers: [String]

    // MARK: - Lifecycle

    /// Creates a global hotkey binding descriptor.
    ///
    /// - Parameters:
    ///   - id: Plugin-scoped hotkey identifier.
    ///   - title: Human-readable shortcut description.
    ///   - key: Key equivalent string.
    ///   - modifiers: Required modifier key names (at least one modifier required).
    public init(id: String, title: String, key: String, modifiers: [String]) {

        self.id        = id
        self.title     = title
        self.key       = key.lowercased()
        self.modifiers = modifiers.map { $0.lowercased() }

    }

    /// Validates that the binding declares a non-empty identifier, key, and at least one valid modifier.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` if the shortcut lacks modifiers or uses unknown flags.
    public func validate() throws(MacHooError) {

        let allowed = Set(["command", "option", "control", "shift"])
        guard !id.isEmpty, !title.isEmpty, !key.isEmpty, !modifiers.isEmpty,
              modifiers.allSatisfy({ allowed.contains($0) })
        else {

            throw .invalidWirePayload(reason: "HotkeyBinding requires id, title, key, and valid modifiers.")

        }

    }

}

/// Represents an invocation delivered when the user presses a registered global hotkey.
public struct HotkeyTriggeredEvent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Identifier matching `HotkeyBinding.id`.
    public let hotkeyID: String

    /// Timestamp when the key chord was observed by the host.
    public let triggeredAt: Date

    // MARK: - Lifecycle

    /// Creates a hotkey triggered event.
    ///
    /// - Parameters:
    ///   - hotkeyID: Registered hotkey identifier.
    ///   - triggeredAt: Event timestamp; defaults to the current date.
    public init(hotkeyID: String, triggeredAt: Date = Date()) {

        self.hotkeyID    = hotkeyID
        self.triggeredAt = triggeredAt

    }

}

/// Registers and observes global keyboard shortcuts through the host's centralized hotkey owner.
@MainActor
public protocol HotkeyCapability: AnyObject {

    /// Emits whenever one of this plugin's registered hotkeys is triggered.
    var onHotkeyTriggered: MacHooSignal<HotkeyTriggeredEvent> { get }

    /// Registers or updates a global hotkey binding with host conflict detection.
    ///
    /// - Parameter binding: Validated shortcut binding descriptor.
    func registerHotkey(_ binding: HotkeyBinding) async throws

    /// Removes a previously registered hotkey binding.
    ///
    /// - Parameter id: Hotkey identifier to unregister.
    func unregisterHotkey(id: String) async throws

}

// MARK: - Scoped Window Control Capability

/// Enumerates safe window placement actions delegated through the host's single Accessibility owner.
public enum WindowSnapAction: String, CaseIterable, Sendable, Hashable, Codable {

    /// Tiles the frontmost window to the left half of its display.
    case leftHalf

    /// Tiles the frontmost window to the right half of its display.
    case rightHalf

    /// Tiles the frontmost window to the top half of its display.
    case topHalf

    /// Tiles the frontmost window to the bottom half of its display.
    case bottomHalf

    /// Centers the frontmost window without resizing it.
    case center

    /// Maximizes the frontmost window within the visible display frame.
    case maximize

}

/// Captures coarse geometry of the frontmost desktop window without exposing raw Accessibility trees.
public struct WindowFrameSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Bundle identifier of the owning application.
    public let ownerBundleID: String

    /// Window origin X coordinate in global display points.
    public let x: Double

    /// Window origin Y coordinate in global display points.
    public let y: Double

    /// Window width in points.
    public let width: Double

    /// Window height in points.
    public let height: Double

    /// Identifier of the display currently containing the window's center.
    public let displayID: String

    // MARK: - Lifecycle

    /// Creates a window frame snapshot.
    ///
    /// - Parameters:
    ///   - ownerBundleID: Owning application's bundle identifier.
    ///   - x: Origin X in points.
    ///   - y: Origin Y in points.
    ///   - width: Width in points.
    ///   - height: Height in points.
    ///   - displayID: Containing display identifier.
    public init(
        ownerBundleID: String,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        displayID: String
    ) {

        self.ownerBundleID = ownerBundleID
        self.x             = x
        self.y             = y
        self.width         = width
        self.height        = height
        self.displayID     = displayID

    }

}

/// Provides scoped window geometry inspection and placement commands via the host's single Accessibility owner.
@MainActor
public protocol WindowControlCapability: AnyObject {

    /// Queries the current frontmost window geometry snapshot, or `nil` if unavailable.
    func activeWindowFrame() async throws -> WindowFrameSnapshot?

    /// Applies a declarative placement action to the frontmost desktop window.
    ///
    /// - Parameter action: Snap or center command to execute.
    func performSnap(_ action: WindowSnapAction) async throws

}

// MARK: - Scoped File Dialog Capability

/// Describes a host-presented native file picker request (`NSOpenPanel` or `NSSavePanel`).
public struct FileDialogRequest: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Mode selecting open vs save dialog (`"open"` or `"save"`).
    public let mode: String

    /// Prompt button title shown in the panel.
    public let prompt: String

    /// Allowed Uniform Type Identifiers (empty allows any regular file).
    public let allowedContentTypes: [String]

    /// Allows selecting multiple files when `mode == "open"`.
    public let allowsMultipleSelection: Bool

    /// Allows selecting directories when `mode == "open"`.
    public let canChooseDirectories: Bool

    /// Suggested default filename when `mode == "save"`.
    public let suggestedFileName: String?

    // MARK: - Lifecycle

    /// Creates a scoped file dialog request.
    ///
    /// - Parameters:
    ///   - mode: `"open"` or `"save"`; defaults to `"open"`.
    ///   - prompt: Primary button label; defaults to `"Select"`.
    ///   - allowedContentTypes: Permitted UTIs; defaults to `[]`.
    ///   - allowsMultipleSelection: Pass `true` to permit multi-select.
    ///   - canChooseDirectories: Pass `true` to permit directory selection.
    ///   - suggestedFileName: Suggested filename for save dialogs.
    public init(
        mode: String = "open",
        prompt: String = "Select",
        allowedContentTypes: [String] = [],
        allowsMultipleSelection: Bool = false,
        canChooseDirectories: Bool = false,
        suggestedFileName: String? = nil
    ) {

        self.mode                    = mode
        self.prompt                  = prompt
        self.allowedContentTypes     = allowedContentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
        self.canChooseDirectories    = canChooseDirectories
        self.suggestedFileName       = suggestedFileName

    }

}

/// Returns user-selected paths paired with a host-scoped `dropToken` lease authorizing preview or read access.
public struct FileDialogResult: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Indicates whether the user cancelled the dialog without choosing a path.
    public let cancelled: Bool

    /// Host-issued scoped file lease token covering `selectedPaths`, or `nil` when cancelled.
    public let leaseToken: String?

    /// Absolute paths explicitly chosen by the user.
    public let selectedPaths: [String]

    // MARK: - Lifecycle

    /// Creates a file dialog result.
    ///
    /// - Parameters:
    ///   - cancelled: `true` if the user dismissed the picker without selecting.
    ///   - leaseToken: Scoped host lease token, or `nil` when cancelled.
    ///   - selectedPaths: Chosen absolute paths.
    public init(cancelled: Bool, leaseToken: String? = nil, selectedPaths: [String] = []) {

        self.cancelled     = cancelled
        self.leaseToken    = leaseToken
        self.selectedPaths = selectedPaths

    }

}

/// Presents native file pickers via the host and returns host-scoped file leases for selected URLs.
@MainActor
public protocol FileDialogCapability: AnyObject {

    /// Presents an open or save dialog mediated by the host.
    ///
    /// - Parameter request: Dialog presentation options.
    ///
    /// - Returns: A `FileDialogResult` containing user-selected paths and a scoped lease token.
    func presentFileDialog(_ request: FileDialogRequest) async throws -> FileDialogResult

}

// MARK: - Connected Devices & Power Capability

/// Represents a read-only connected Bluetooth, USB, or Thunderbolt accessory snapshot.
public struct ConnectedDeviceSnapshot: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Stable host-assigned device identifier.
    public let id: String

    /// Human-readable accessory name.
    public let name: String

    /// Coarse category (for example `"headphones"`, `"keyboard"`, `"mouse"`, `"trackpad"`, `"usb"`, `"thunderbolt"`).
    public let kind: String

    /// Optional battery charge percentage (`0...100`).
    public let batteryPercentage: Int?

    /// Indicates whether the accessory is currently charging.
    public let isCharging: Bool

    /// Indicates whether the accessory is currently connected.
    public let isConnected: Bool

    // MARK: - Lifecycle

    /// Creates a connected accessory snapshot.
    ///
    /// - Parameters:
    ///   - id: Stable device identifier.
    ///   - name: Accessory display name.
    ///   - kind: Coarse device kind label.
    ///   - batteryPercentage: Optional battery percentage clamped to `0...100`.
    ///   - isCharging: `true` when charging; defaults to `false`.
    ///   - isConnected: `true` when connected; defaults to `true`.
    public init(
        id: String,
        name: String,
        kind: String,
        batteryPercentage: Int? = nil,
        isCharging: Bool = false,
        isConnected: Bool = true
    ) {

        self.id                = id
        self.name              = name
        self.kind              = kind
        self.batteryPercentage = batteryPercentage.map { max(0, min(100, $0)) }
        self.isCharging        = isCharging
        self.isConnected       = isConnected

    }

}

/// Provides host-multiplexed read-only Bluetooth battery and USB/Thunderbolt device connection state.
@MainActor
public protocol DevicesCapability: AnyObject {

    /// Currently connected accessories reported by the host.
    var connectedDevices: [ConnectedDeviceSnapshot] { get }

    /// Emits whenever the connected accessory list or battery readings change.
    var onDevicesChanged: MacHooSignal<[ConnectedDeviceSnapshot]> { get }

}

// MARK: - Local On-Device AI Assist Capability

/// Enumerates bounded on-device text transformation tasks exposed by opt-in host FoundationModels bridges.
public enum AIAssistTask: String, CaseIterable, Sendable, Hashable, Codable {

    /// Produces a concise summary of `inputText`.
    case summarize

    /// Classifies `inputText` into one of the caller-supplied labels.
    case classify

    /// Extracts structured key facts from `inputText`.
    case extract

}

/// Encapsulates a bounded on-device text assist request routed through the host.
public struct AIAssistRequest: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Requested text transformation task.
    public let task: AIAssistTask

    /// Source text capped at `8,192` characters.
    public let inputText: String

    /// Optional candidate classification labels or extraction instruction.
    public let labels: [String]

    // MARK: - Lifecycle

    /// Creates an on-device AI assist request.
    ///
    /// - Parameters:
    ///   - task: Requested task (`summarize`, `classify`, or `extract`).
    ///   - inputText: Bounded plain-text input.
    ///   - labels: Optional candidate labels for `.classify`; defaults to `[]`.
    public init(task: AIAssistTask, inputText: String, labels: [String] = []) {

        self.task      = task
        self.inputText = inputText
        self.labels    = labels

    }

    /// Validates that `inputText` is non-empty and within `8,192` characters.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` if the payload is blank or oversized.
    public func validate() throws(MacHooError) {

        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, inputText.count <= 8_192 else {

            throw .invalidWirePayload(reason: "AIAssistRequest inputText must be 1...8192 characters.")

        }

    }

}

/// Returns the result of an on-device host AI assist operation.
public struct AIAssistResponse: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Generated text output from the host's on-device model.
    public let outputText: String

    /// Indicates whether the host executed the task purely on-device (`true`) or declined availability.
    public let isOnDevice: Bool

    // MARK: - Lifecycle

    /// Creates an AI assist response.
    ///
    /// - Parameters:
    ///   - outputText: Generated summary, label, or extraction output.
    ///   - isOnDevice: `true` when executed locally on-device.
    public init(outputText: String, isOnDevice: Bool = true) {

        self.outputText = outputText
        self.isOnDevice = isOnDevice

    }

}

/// Exposes opt-in on-device text summarization, classification, and extraction mediated by the host.
@MainActor
public protocol AIAssistCapability: AnyObject {

    /// Indicates whether the host supports on-device AI assistance on the current macOS hardware/OS.
    var isAvailable: Bool { get }

    /// Runs a bounded on-device text task through the host.
    ///
    /// - Parameter request: Validated assist request.
    ///
    /// - Returns: Resulting `AIAssistResponse`.
    func run(_ request: AIAssistRequest) async throws -> AIAssistResponse

}

// MARK: - Inter-Extension Intents Capability

/// Invokes a typed intent exposed by another installed extension through the host's capability broker.
public struct ExtensionIntentInvocation: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Correlation identifier echoed in `ExtensionIntentResult`.
    public let invocationID: String

    /// Target plugin reverse-DNS identifier.
    public let targetPluginID: String

    /// Optional reverse-DNS identifier of the calling plugin populated by the host broker.
    public let callerPluginID: String?

    /// Target intent identifier declared in `ExtensionIntentContribution.id`.
    public let intentID: String

    /// JSON object payload conforming to the target intent's schema.
    public let payloadJSON: String

    /// Optional scoped file lease token forwarded alongside file-processing pipelines.
    public let leaseToken: String?

    // MARK: - Lifecycle

    /// Creates an inter-extension intent invocation.
    ///
    /// - Parameters:
    ///   - invocationID: Correlation identifier; defaults to a fresh UUID string.
    ///   - targetPluginID: Destination plugin identifier.
    ///   - callerPluginID: Optional caller plugin identifier populated by the host.
    ///   - intentID: Destination intent identifier.
    ///   - payloadJSON: JSON object string; defaults to `"{}"`.
    ///   - leaseToken: Optional scoped host file lease token.
    public init(
        invocationID: String = UUID().uuidString,
        targetPluginID: String,
        callerPluginID: String? = nil,
        intentID: String,
        payloadJSON: String = "{}",
        leaseToken: String? = nil
    ) {

        self.invocationID   = invocationID
        self.targetPluginID = targetPluginID
        self.callerPluginID = callerPluginID
        self.intentID       = intentID
        self.payloadJSON    = payloadJSON
        self.leaseToken     = leaseToken

    }

}

/// Carries the typed output returned by an extension handling an `ExtensionIntentInvocation`.
public struct ExtensionIntentResult: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Correlation identifier echoed from `ExtensionIntentInvocation.invocationID`.
    public let invocationID: String

    /// Owning plugin identifier that handled the intent.
    public let pluginID: String

    /// Optional intent identifier echoed back to the host broker.
    public let intentID: String?

    /// Indicates whether execution failed.
    public let isError: Bool

    /// JSON or plain-text output payload returned to the caller.
    public let outputJSON: String

    /// Optional human-readable error message when `isError` is `true`.
    public let errorMessage: String?

    // MARK: - Lifecycle

    /// Creates an inter-extension intent result.
    ///
    /// - Parameters:
    ///   - invocationID: Correlated invocation identifier.
    ///   - pluginID: Responding plugin identifier.
    ///   - intentID: Optional intent identifier echoed to the broker.
    ///   - isError: `true` if execution failed.
    ///   - outputJSON: Output JSON string; defaults to `"{}"`.
    ///   - errorMessage: Optional diagnostic message on failure.
    public init(
        invocationID: String,
        pluginID: String,
        intentID: String? = nil,
        isError: Bool = false,
        outputJSON: String = "{}",
        errorMessage: String? = nil
    ) {

        self.invocationID = invocationID
        self.pluginID     = pluginID
        self.intentID     = intentID
        self.isError      = isError
        self.outputJSON   = outputJSON
        self.errorMessage = errorMessage

    }

}

/// Bridges typed inter-extension pipelines (and host-projected App Intents) through the host capability broker.
@MainActor
public protocol ExtensionIntentsCapability: AnyObject {

    /// Emits whenever another extension or host App Intent invokes one of this plugin's declared intents.
    var onIntentInvoked: MacHooSignal<ExtensionIntentInvocation> { get }

    /// Invokes a typed intent on another installed extension mediated by the host.
    ///
    /// - Parameter invocation: Target plugin, intent identifier, and JSON payload.
    ///
    /// - Returns: The correlated `ExtensionIntentResult` returned by the target extension.
    func invokeIntent(_ invocation: ExtensionIntentInvocation) async throws -> ExtensionIntentResult

    /// Submits the result for an incoming `onIntentInvoked` request.
    ///
    /// - Parameter result: Correlated `ExtensionIntentResult`.
    func submitIntentResult(_ result: ExtensionIntentResult) async throws

}

// MARK: - Local Notifications & Semantic Audio Cues (v2.1)

/// Enumerates host-mediated semantic sound cues so sandboxed extensions never spin up an `AVAudioEngine`.
public enum AudioCueStyle: String, CaseIterable, Sendable, Hashable, Codable {

    /// Soft confirmation tick.
    case subtle

    /// Positive completion chime.
    case success

    /// Gentle cautionary tone.
    case warning

    /// Crisp rejection or error tone.
    case error

    /// Distinct timer or alarm completion chime.
    case timerComplete

    /// Soft transfer or drop completion cue.
    case dropComplete

}

/// Describes a host-posted local notification emitted on behalf of an authorized plugin.
public struct LocalNotificationRequest: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Stable notification identifier allowing updates or deduplication.
    public let id: String

    /// Primary notification headline (`1...128` chars).
    public let title: String

    /// Optional secondary subtitle (`<= 128` chars).
    public let subtitle: String?

    /// Notification body text (`<= 512` chars).
    public let body: String

    /// Optional semantic sound cue played alongside the banner.
    public let soundCue: AudioCueStyle?

    /// Optional action identifiers routed back via `PluginAction` when tapped (up to `4`).
    public let actionIDs: [String]

    // MARK: - Lifecycle

    /// Creates a host-mediated local notification request.
    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String? = nil,
        body: String = "",
        soundCue: AudioCueStyle? = nil,
        actionIDs: [String] = []
    ) {

        self.id        = id
        self.title     = title
        self.subtitle  = subtitle
        self.body      = body
        self.soundCue  = soundCue
        self.actionIDs = Array(actionIDs.prefix(4))

    }

    /// Validates non-empty title and bounded field lengths.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` if any field is empty or oversized.
    public func validate() throws(MacHooError) {

        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              id.count <= 128,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.count <= 128,
              (subtitle?.count ?? 0) <= 128,
              body.count <= 512
        else {

            throw .invalidWirePayload(reason: "LocalNotificationRequest has invalid id, title, subtitle, or body bounds.")

        }

    }

}
