import Foundation

// MARK: - Handshake & Activity Payloads

/// Represents the initial handshake payload sent by an external process or CLI when connecting to a host.
public struct HandshakePayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The reverse-DNS identifier of the external plugin.
    public let pluginID: String

    /// The display name of the external client.
    public let clientName: String

    /// The semantic version of the external client.
    public let clientVersion: String

    /// The capability permissions requested by the external client.
    public let requestedPermissions: [PluginPermission]

    /// Additional event channels understood by this client. The host separately checks live grants.
    public let additionalEvents: [HostEventKind]?

    /// Separate opt-in because older servers decode `additionalEvents` as a closed enum.
    public let sleepAssertionEvents: Bool?

    /// Identifies this launch. Omission keeps legacy clients on the original handshake contract.
    public let reloadGeneration: UInt64?

    /// The last successfully activated launch, which can precede a failed candidate.
    public let predecessorGeneration: UInt64?

    /// Correlates launches of one development command. This identifier never grants a permission.
    public let developmentSession: UUID?

    // MARK: - Lifecycle

    /// Creates a wire handshake payload.
    ///
    /// - Parameters:
    ///   - pluginID: The reverse-DNS identifier of the connecting plugin.
    ///   - clientName: The human-readable name of the plugin client.
    ///   - clientVersion: The semantic version of the plugin client.
    ///   - requestedPermissions: The permissions requested from the host; defaults to `[.ipc]`.
    public init(
        pluginID: String,
        clientName: String,
        clientVersion: String,
        requestedPermissions: [PluginPermission] = [.ipc],
        additionalEvents: [HostEventKind]? = nil,
        reloadGeneration: UInt64? = nil,
        predecessorGeneration: UInt64? = nil,
        developmentSession: UUID? = nil
    ) {

        self.pluginID             = pluginID
        self.clientName           = clientName
        self.clientVersion        = clientVersion
        self.requestedPermissions = requestedPermissions
        self.additionalEvents     = additionalEvents?.filter { $0 != .sleepAssertionChanged }
        self.sleepAssertionEvents = additionalEvents?.contains(.sleepAssertionChanged) == true ? true : nil
        self.reloadGeneration     = reloadGeneration
        self.predecessorGeneration = predecessorGeneration
        self.developmentSession   = developmentSession

    }

}

/// Represents a wire payload instructing the host to publish or update a declarative notch activity.
public struct ActivityUpsertPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The plugin-local activity identifier.
    public let activityID: String

    /// The reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// The display priority relative to competing activities.
    public let priority: NotchActivityPriority

    /// The visual chrome style hint for the activity.
    public let style: NotchActivityStyle

    /// The activity lifecycle state.
    public let state: NotchActivityState

    /// The camera cutout layout preference for Dynamic Island surfaces.
    public let cameraCutoutLayout: CameraCutoutLayout

    /// The declarative content rendered natively by the host.
    public let content: NotchContent

    /// The presentation tiers requested for this activity.
    public let supportedTiers: [NotchPresentationTier]

    /// The lightweight string metadata attached to the activity.
    public let metadata: [String: String]

    // MARK: - Lifecycle

    /// Creates an activity upsert wire payload directly from individual fields.
    ///
    /// - Parameters:
    ///   - activityID: The plugin-local activity identifier.
    ///   - pluginID: The reverse-DNS identifier of the owning plugin.
    ///   - priority: The relative display priority; defaults to `.normal`.
    ///   - style: The visual presentation style; defaults to `.standard`.
    ///   - state: The lifecycle state; defaults to `.active`.
    ///   - cameraCutoutLayout: The camera cutout placement strategy; defaults to `.automatic`.
    ///   - content: The declarative notch content tree.
    ///   - supportedTiers: The supported presentation tiers; defaults to `[.compact, .banner, .expanded]`.
    ///   - metadata: Optional key-value metadata.
    public init(
        activityID: String,
        pluginID: String,
        priority: NotchActivityPriority = .normal,
        style: NotchActivityStyle = .standard,
        state: NotchActivityState = .active,
        cameraCutoutLayout: CameraCutoutLayout = .automatic,
        content: NotchContent,
        supportedTiers: [NotchPresentationTier] = [.compact, .banner, .expanded],
        metadata: [String: String] = [:]
    ) {

        self.activityID         = activityID
        self.pluginID           = pluginID
        self.priority           = priority
        self.style              = style
        self.state              = state
        self.cameraCutoutLayout = cameraCutoutLayout
        self.content            = content
        self.supportedTiers     = supportedTiers
        self.metadata           = metadata

    }

    /// Creates an upsert payload from a declarative `NotchActivity`.
    ///
    /// - Parameter activity: The validated activity descriptor to serialize over IPC.
    ///
    /// - Throws: `MacHooError.invalidWirePayload` if `activity.content` is `nil`, or any validation
    ///   error thrown by `NotchActivity.validate()`.
    public init(activity: NotchActivity) throws(MacHooError) {

        try activity.validate()

        guard let content = activity.content else {

            throw .invalidWirePayload(
                reason: "Activity '\(activity.id)' must provide declarative NotchContent for IPC transport."
            )

        }

        self.activityID         = activity.id
        self.pluginID           = activity.pluginID
        self.priority           = activity.priority
        self.style              = activity.style
        self.state              = activity.state
        self.cameraCutoutLayout = activity.cameraCutoutLayout
        self.content            = content
        // Sort tiers canonically so serialized JSON is deterministic across Set hash seeds.
        self.supportedTiers     = activity.supportedTiers.sorted { $0.rawValue < $1.rawValue }
        self.metadata           = activity.metadata

    }

    // MARK: - Conversion

    /// Converts this wire payload into a validated `NotchActivity` descriptor.
    ///
    /// - Parameter updatedAt: The timestamp assigned to the reconstructed activity; defaults to the current date.
    ///
    /// - Returns: A validated `NotchActivity`.
    ///
    /// - Throws: `MacHooError` if the reconstructed activity fails semantic validation.
    public func makeActivity(updatedAt: Date = Date()) throws(MacHooError) -> NotchActivity {

        let activity = NotchActivity(
            id: activityID,
            pluginID: pluginID,
            priority: priority,
            style: style,
            state: state,
            cameraCutoutLayout: cameraCutoutLayout,
            content: content,
            supportedTiers: Set(supportedTiers),
            metadata: metadata,
            updatedAt: updatedAt
        )
        try activity.validate()

        return activity

    }

}

/// Represents a wire payload instructing the host to dismiss one or all activities for a plugin.
public struct ActivityDismissPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// The specific plugin-local activity identifier to dismiss, or `nil` to dismiss all activities for `pluginID`.
    public let activityID: String?

    // MARK: - Lifecycle

    /// Creates an activity dismissal wire payload.
    ///
    /// - Parameters:
    ///   - pluginID: The reverse-DNS identifier of the owning plugin.
    ///   - activityID: The specific activity to dismiss, or `nil` to dismiss every activity owned by `pluginID`.
    public init(pluginID: String, activityID: String? = nil) {

        self.pluginID   = pluginID
        self.activityID = activityID

    }

}

// MARK: - Actions, Acknowledgements & Errors

/// Represents a wire payload carrying an action invoked from the host or an external client.
public struct PluginActionPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The target or originating plugin identifier.
    public let pluginID: String

    /// The command or action identifier.
    public let actionID: String

    /// The optional activity identifier associated with the action.
    public let activityID: String?

    /// The string key-value arguments accompanying the action.
    public let parameters: [String: String]

    // MARK: - Lifecycle

    /// Creates a plugin action wire payload from raw fields.
    ///
    /// - Parameters:
    ///   - pluginID: The target or originating reverse-DNS plugin identifier.
    ///   - actionID: The action identifier to invoke.
    ///   - activityID: An optional associated activity identifier.
    ///   - parameters: Optional key-value arguments.
    public init(
        pluginID: String,
        actionID: String,
        activityID: String? = nil,
        parameters: [String: String] = [:]
    ) {

        self.pluginID   = pluginID
        self.actionID   = actionID
        self.activityID = activityID
        self.parameters = parameters

    }

    /// Creates a wire payload from an in-process `PluginAction`.
    ///
    /// - Parameter action: The action descriptor to wrap for IPC transport.
    public init(action: PluginAction) {

        self.pluginID   = action.pluginID
        self.actionID   = action.actionID
        self.activityID = action.activityID
        self.parameters = action.parameters

    }

    // MARK: - Conversion

    /// Converts this wire payload into a `PluginAction`.
    ///
    /// - Returns: The equivalent `PluginAction` value.
    public func makeAction() -> PluginAction {

        PluginAction(
            pluginID: pluginID,
            actionID: actionID,
            activityID: activityID,
            parameters: parameters
        )

    }

}

/// Represents an acknowledgement sent in response to a processed `MacHooWireMessage`.
public struct WireAckPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The request identifier of the acknowledged message.
    public let inReplyTo: String

    /// Indicates whether the request was accepted and applied.
    public let accepted: Bool

    /// The optional status detail returned with the acknowledgement.
    public let message: String?

    // MARK: - Lifecycle

    /// Creates a wire acknowledgement payload.
    ///
    /// - Parameters:
    ///   - inReplyTo: The correlation identifier of the request being acknowledged.
    ///   - accepted: `true` if the request succeeded; defaults to `true`.
    ///   - message: An optional human-readable status note.
    public init(inReplyTo: String, accepted: Bool = true, message: String? = nil) {

        self.inReplyTo = inReplyTo
        self.accepted  = accepted
        self.message   = message

    }

}

/// Enumerates machine-readable error codes emitted over the IPC wire protocol.
public enum WireErrorCode: String, CaseIterable, Sendable, Hashable, Codable {

    /// The client protocol version is incompatible with the host.
    case unsupportedVersion

    /// The wire payload failed schema or semantic validation.
    case invalidPayload

    /// The client is not authorized for the requested plugin identifier.
    case unauthorizedPlugin

    /// The client lacks the explicit host capability grant required for the requested action or surface.
    case unauthorizedCapability

    /// The client exceeded host render-upsert or request rate limits.
    case rateLimited

    /// The requested host capability or peer extension timed out before responding.
    case timeout

    /// The target plugin or activity was not found.
    case notFound

    /// An unexpected host-side failure occurred while handling the message.
    case internalError

    /// Forward-compatible fallback for unrecognized error codes sent by a newer host.
    case unknown

    /// Decodes known wire error codes and maps unknown strings to `.unknown` so newer hosts never break decoding.
    public init(from decoder: any Decoder) throws {

        let raw = try decoder.singleValueContainer().decode(String.self)
        self = WireErrorCode(rawValue: raw) ?? .unknown

    }

}

/// Represents an error payload returned when a wire message cannot be processed.
public struct WireErrorPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The optional request identifier of the message that failed.
    public let inReplyTo: String?

    /// The machine-readable error category.
    public let code: WireErrorCode

    /// The human-readable error explanation.
    public let message: String

    // MARK: - Lifecycle

    /// Creates a wire error payload.
    ///
    /// - Parameters:
    ///   - inReplyTo: The correlation identifier of the failed request, or `nil` if framing failed early.
    ///   - code: The machine-readable error classification.
    ///   - message: A non-empty diagnostic description of the failure.
    public init(inReplyTo: String? = nil, code: WireErrorCode, message: String) {

        self.inReplyTo = inReplyTo
        self.code      = code
        self.message   = message

    }

}

// MARK: - Host Events & Capability Requests

/// Discriminates host capability events pushed over IPC to connected out-of-process plugins.
public enum HostEventKind: String, CaseIterable, Sendable, Hashable, Codable {

    /// Accept the historical host spelling while preserving the public wire value on encode.
    public init(from decoder: any Decoder) throws {

        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        guard let kind = Self(rawValue: name == "weatherChanged" ? "weather" : name) else {

            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown host event kind.")

        }
        self = kind

    }

    /// Carries the current effective grants when the client opted into live permission reporting.
    case permissionsChanged

    /// Carries a `CapsLockEvent` payload.
    case capsLockChanged

    /// Carries a `Bool` indicating whether the macOS session locked (`true`) or unlocked (`false`).
    case screenLockChanged

    /// Carries a `Bool` indicating whether the display entered sleep (`true`) or woke (`false`).
    case displaySleepChanged

    /// Carries a `SystemBatterySnapshot` payload.
    case batteryChanged

    /// Carries a `NotificationRequestEvent` payload.
    case notificationRequest

    /// Carries a `NotificationCodeEvent` payload.
    case notificationCode

    /// Carries a `TransferEvent` payload.
    case outgoingTransfer

    /// Carries an optional `MediaPlaybackSnapshot` payload.
    case mediaPlayback

    /// Carries an optional `WeatherSnapshot` payload.
    case weather

    /// Carries an optional `VPNSnapshot` payload.
    case vpnChanged

    /// Carries a `NetworkStatusSnapshot` payload.
    case networkChanged

    /// Carries a `MountedDriveEvent` payload.
    case driveEvent

    /// Carries an optional `SleepAssertionState` payload for the active session (`null` when released).
    case sleepAssertionChanged

    /// Carries an `OverlaySurfaceUpdate` payload.
    case overlayChanged

    /// Carries a `HostEnvironmentInfo` payload.
    case environmentChanged

    /// Carries a `ClipboardEntrySnapshot` payload.
    case clipboardChanged

    /// Carries an `ActiveAppSnapshot` payload.
    case activeAppChanged

    /// Carries a `SystemStatsSnapshot` payload.
    case systemStatsChanged

    /// Carries an array of `CalendarEventSummary` payloads.
    case calendarChanged

    /// Carries a `FocusStateSnapshot` payload.
    case focusChanged

    /// Carries an `AudioDeviceSnapshot` payload.
    case audioDeviceChanged

    /// Carries a `ShelfFileDropEvent` payload.
    case shelfFileDropped

    /// Carries a `URLRouteEvent` payload.
    case urlRoute

    /// Carries an `MCPToolInvocationEvent` payload.
    case mcpToolInvoked

    /// Carries an optional `MediaLyricsSnapshot` payload (word-timed lyrics + romanization).
    case mediaLyrics

    /// Carries a `MediaCommandResult` confirmed readback payload.
    case mediaCommandResult

    /// Carries a debounced `LauncherQueryEvent` live search query.
    case launcherQuery

    /// Carries a `HotkeyTriggeredEvent` global hotkey press.
    case hotkeyTriggered

    /// Carries an array of `ConnectedDeviceSnapshot` accessories.
    case devicesChanged

    /// Carries an incoming `ExtensionIntentInvocation` from a peer extension or host App Intent.
    case extensionIntentInvoked

    /// Carries a correlated `ExtensionIntentResult` delivered back to the calling extension.
    case extensionIntentResult

    /// Carries an asynchronous `CapabilityResponsePayload` pushed back to a requesting plugin.
    case capabilityResponse

    /// Authorization for unsolicited provider updates. Correlated results must still settle pending requests.
    func isAllowed(by grants: Set<PluginPermission>) -> Bool {

        if self == .hotkeyTriggered { return grants.contains(.runShortcuts) || grants.contains(.shortcuts) }
        guard let permission = requiredPermission else { return true }
        return grants.contains(permission)

    }

    private var requiredPermission: PluginPermission? {

        switch self {

        case .batteryChanged, .capsLockChanged, .screenLockChanged, .displaySleepChanged: .systemEvents
        case .notificationRequest, .notificationCode: .notifications
        case .outgoingTransfer: .transfer
        case .mediaPlayback: .mediaRead
        case .mediaLyrics: .mediaLyrics
        case .weather: .weather
        case .vpnChanged: .vpn
        case .networkChanged: .network
        case .driveEvent: .drives
        case .sleepAssertionChanged: .sleepAssertion
        case .overlayChanged: .overlay
        case .clipboardChanged: .clipboard
        case .activeAppChanged: .activeApp
        case .systemStatsChanged: .systemStats
        case .calendarChanged: .calendar
        case .focusChanged: .focus
        case .audioDeviceChanged: .audioDevice
        case .urlRoute: .urlRoutes
        case .mcpToolInvoked: .mcpTools
        case .launcherQuery: .launcher
        case .devicesChanged: .devices
        case .extensionIntentInvoked: .extensionIntents
        case .hotkeyTriggered: .runShortcuts
        // A drop belongs to its original surface kind, session, incarnation and file lease on the host.
        case .permissionsChanged, .environmentChanged, .mediaCommandResult, .capabilityResponse,
             .extensionIntentResult, .shelfFileDropped: nil

        }

    }

}

/// Represents a wire payload carrying a JSON-encoded host capability event.
public struct HostEventPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The event category discriminator identifying the schema inside `data`.
    public let kind: HostEventKind

    /// The optional target plugin identifier, or `nil` to broadcast to all connected clients.
    public let targetPluginID: String?

    /// The UTF-8 JSON bytes encoding the strongly typed capability event value.
    public let data: Data

    // MARK: - Lifecycle

    /// Creates a host event payload from pre-encoded JSON bytes.
    ///
    /// - Parameters:
    ///   - kind: The event category discriminator.
    ///   - targetPluginID: A specific recipient plugin identifier, or `nil` for broadcast delivery.
    ///   - data: The UTF-8 JSON payload bytes.
    public init(kind: HostEventKind, targetPluginID: String? = nil, data: Data) {

        self.kind           = kind
        self.targetPluginID = targetPluginID
        self.data           = data

    }

    // MARK: - Serialization

    /// Encodes a strongly typed capability event value as ISO 8601 JSON inside a `HostEventPayload`.
    ///
    /// - Parameters:
    ///   - kind: The discriminator matching the encoded value type.
    ///   - value: The `Encodable` event payload to serialize.
    ///   - targetPluginID: An optional target plugin identifier, or `nil` for broadcast delivery.
    ///
    /// - Returns: A `HostEventPayload` containing the encoded JSON bytes.
    ///
    /// - Throws: Any encoding error thrown by `JSONEncoder`.
    public static func encode<T: Encodable>(
        kind: HostEventKind,
        value: T,
        targetPluginID: String? = nil
    ) throws -> HostEventPayload {

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(value)

        return HostEventPayload(kind: kind, targetPluginID: targetPluginID, data: encoded)

    }

    /// Decodes `data` into the expected capability event type using ISO 8601 date decoding.
    ///
    /// - Parameter type: The `Decodable` type corresponding to `kind`.
    ///
    /// - Returns: The decoded capability event value.
    ///
    /// - Throws: Any decoding error thrown by `JSONDecoder`.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        return try decoder.decode(type, from: data)

    }

}

/// Represents an out-of-process request asking the host to perform a mediated capability action.
public struct CapabilityRequestPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The originating plugin's reverse-DNS identifier.
    public let pluginID: String

    /// The capability action identifier, such as `"notification.respond"`, `"transfer.reveal"`, or `"haptic.play"`.
    public let capabilityAction: String

    /// The string arguments forwarded to the host capability owner.
    public let arguments: [String: String]

    // MARK: - Lifecycle

    /// Creates a capability request wire payload.
    ///
    /// - Parameters:
    ///   - pluginID: The reverse-DNS identifier of the requesting plugin.
    ///   - capabilityAction: The dot-delimited capability action name.
    ///   - arguments: Optional key-value arguments for the capability handler.
    public init(pluginID: String, capabilityAction: String, arguments: [String: String] = [:]) {

        self.pluginID         = pluginID
        self.capabilityAction = capabilityAction
        self.arguments        = arguments

    }

}

/// Carries a correlated structured JSON response to a `CapabilityRequestPayload` (`"capability.response"`).
public struct CapabilityResponsePayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Correlation identifier echoing `MacHooWireMessage.requestID` of the original `capability.request`.
    public let inReplyTo: String

    /// Reverse-DNS identifier of the requesting plugin.
    public let pluginID: String

    /// Indicates whether the host authorized and fulfilled the capability request.
    public let accepted: Bool

    /// Optional UTF-8 JSON object/value string carrying the typed capability response body.
    public let payloadJSON: String?

    /// Optional machine-readable error classification when `accepted` is `false`.
    public let errorCode: WireErrorCode?

    /// Optional human-readable diagnostic explaining why the request failed or was denied.
    public let errorMessage: String?

    // MARK: - Lifecycle

    /// Creates a correlated capability response payload.
    ///
    /// - Parameters:
    ///   - inReplyTo: Original request correlation identifier.
    ///   - pluginID: Requesting plugin reverse-DNS identifier.
    ///   - accepted: `true` if authorized and completed successfully.
    ///   - payloadJSON: Optional JSON-encoded typed result string.
    ///   - errorCode: Optional wire error code when `accepted` is `false`.
    ///   - errorMessage: Optional diagnostic error message.
    public init(
        inReplyTo: String,
        pluginID: String,
        accepted: Bool = true,
        payloadJSON: String? = nil,
        errorCode: WireErrorCode? = nil,
        errorMessage: String? = nil
    ) {

        self.inReplyTo    = inReplyTo
        self.pluginID     = pluginID
        self.accepted     = accepted
        self.payloadJSON  = payloadJSON
        self.errorCode    = errorCode
        self.errorMessage = errorMessage

    }

    /// Encodes a strongly typed response value into a `CapabilityResponsePayload`.
    public static func encode<T: Encodable>(
        inReplyTo: String,
        pluginID: String,
        value: T
    ) throws -> CapabilityResponsePayload {

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        return CapabilityResponsePayload(
            inReplyTo: inReplyTo,
            pluginID: pluginID,
            accepted: true,
            payloadJSON: String(decoding: data, as: UTF8.self)
        )

    }

    /// Decodes `payloadJSON` into the expected response type using ISO-8601 date decoding.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {

        guard let payloadJSON, let data = payloadJSON.data(using: .utf8) else {

            throw MacHooError.invalidWirePayload(reason: "Capability response is missing payloadJSON.")

        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)

    }

}

// MARK: - Hot-Reload Coordination

/// Describes the handshake phase announced around a live out-of-process hot-reload swap.
public enum ReloadNoticePhase: String, CaseIterable, Sendable, Hashable, Codable {

    /// Sent right before the old plugin process exits so the host holds existing visuals without flicker.
    case prepare

    /// Sent by the replacement plugin process once state is restored and live visuals are published.
    case ready

}

/// Coordinates flicker-free live hot-reload transitions between an out-of-process runner and the host.
public struct ReloadNoticePayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The reverse-DNS identifier of the plugin being hot-swapped.
    public let pluginID: String

    /// The phase of the hot-reload handshake.
    public let phase: ReloadNoticePhase

    /// The monotonic generation counter of the hot-reload swap.
    public let generation: UInt64

    /// The clamped grace period in milliseconds (`0...10_000`) for holding previous visuals during `.prepare`.
    public let gracePeriodMilliseconds: Int

    // MARK: - Lifecycle

    /// Creates a reload notice payload, clamping `gracePeriodMilliseconds` to `0...10_000`.
    ///
    /// - Parameters:
    ///   - pluginID: The reverse-DNS identifier of the reloading plugin.
    ///   - phase: The hot-reload handshake phase.
    ///   - generation: The monotonic swap generation number.
    ///   - gracePeriodMilliseconds: The requested hold window in milliseconds; defaults to `2_000`.
    public init(
        pluginID: String,
        phase: ReloadNoticePhase,
        generation: UInt64,
        gracePeriodMilliseconds: Int = 2_000
    ) {

        self.pluginID                = pluginID
        self.phase                   = phase
        self.generation              = generation
        // Hard-cap at 10 seconds so a wedged reload script cannot pin ghost pills on screen indefinitely.
        self.gracePeriodMilliseconds = max(0, min(10_000, gracePeriodMilliseconds))

    }

}

/// Carries an opaque plugin reload snapshot (capped at `64 KiB` raw bytes) held in host RAM across hot-reload.
public struct ReloadStatePayload: Sendable, Hashable, Codable {

    // MARK: - Constants

    /// Maximum decoded byte size permitted for stateful hot-reload snapshots (`64 KiB`).
    public static let maxStateBytes = 65_536

    // MARK: - Properties

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Monotonic hot-reload generation number.
    public let generation: UInt64

    /// Base64-encoded opaque state snapshot captured via `MacHooPlugin.captureReloadState()`.
    public let stateBase64: String

    // MARK: - Lifecycle

    /// Creates a wire reload-state snapshot payload.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS plugin identifier.
    ///   - generation: Monotonic reload generation counter.
    ///   - stateData: Raw state bytes (must not exceed `maxStateBytes`).
    public init(pluginID: String, generation: UInt64, stateData: Data) {

        self.pluginID    = pluginID
        self.generation  = generation
        self.stateBase64 = stateData.base64EncodedString()

    }

    /// Decodes and validates `stateBase64`, enforcing the `64 KiB` ceiling.
    ///
    /// - Returns: Decoded state bytes.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` if base64 decoding fails or exceeds `64 KiB`.
    public func decodedStateData() throws(MacHooError) -> Data {

        // Check encoded length before allocating decoded buffer (~88 KiB ceiling for 64 KiB raw).
        guard stateBase64.count <= 90_000,
              let data = Data(base64Encoded: stateBase64),
              data.count <= Self.maxStateBytes
        else {

            throw .invalidWirePayload(reason: "ReloadStatePayload exceeded 64 KiB or contained invalid base64.")

        }
        return data

    }

}

/// Notifies an on-demand plugin that the host is entering idle hibernation so it can flush reload state and exit to 0 MB RAM.
public struct HibernateNoticePayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the plugin being hibernated.
    public let pluginID: String

    /// Human-readable reason (for example `"idleTimeout"` or `"resourceBudget"`).
    public let reason: String

    /// Grace window in milliseconds before the host terminates the child process.
    public let gracePeriodMilliseconds: Int

    // MARK: - Lifecycle

    /// Creates a hibernation notice payload.
    ///
    /// - Parameters:
    ///   - pluginID: Target plugin identifier.
    ///   - reason: Short machine-readable reason tag.
    ///   - gracePeriodMilliseconds: Grace period clamped to `100...10_000` ms; defaults to `1_500`.
    public init(pluginID: String, reason: String = "idleTimeout", gracePeriodMilliseconds: Int = 1_500) {

        self.pluginID                = pluginID
        self.reason                  = reason
        self.gracePeriodMilliseconds = max(100, min(10_000, gracePeriodMilliseconds))

    }

}

// MARK: - Wire Message Envelope

/// Wraps every out-of-process plugin IPC frame in a versioned, language-agnostic JSON envelope.
///
/// Designed for newline-delimited JSON (NDJSON) over local Unix domain sockets or stdio pipes,
/// using an explicit `"type"` discriminator and `"payload"` object so Swift, Rust, TypeScript,
/// and Python clients interoperate cleanly without `dlopen`.
public struct MacHooWireMessage: Sendable, Hashable {

    // MARK: - Payload Cases

    /// Enumerates all typed payloads carried inside a `MacHooWireMessage`.
    public enum Payload: Sendable, Hashable {

        /// Authenticates an external plugin process and declares its requested permissions.
        case handshake(HandshakePayload)

        /// Publishes or updates a declarative notch activity.
        case activityUpsert(ActivityUpsertPayload)

        /// Dismisses one or all activities owned by a plugin.
        case activityDismiss(ActivityDismissPayload)

        /// Routes an action between the host UI and a plugin.
        case pluginAction(PluginActionPayload)

        /// Pushes a host capability event to connected plugin clients.
        case hostEvent(HostEventPayload)

        /// Requests a host-mediated capability action from an out-of-process plugin.
        case capabilityRequest(CapabilityRequestPayload)

        /// Returns a correlated structured JSON response to a `capabilityRequest`.
        case capabilityResponse(CapabilityResponsePayload)

        /// Coordinates a flicker-free live hot-reload swap.
        case reloadNotice(ReloadNoticePayload)

        /// Publishes or replaces a declarative `MacHooUI` surface.
        case surfaceUpsert(SurfaceUpsertPayload)

        /// Applies an incremental patch list to an active declarative surface.
        case surfacePatch(SurfacePatchPayload)

        /// Dismisses one or more declarative surfaces owned by a plugin.
        case surfaceDismiss(SurfaceDismissPayload)

        /// Synchronizes Launcher, Action Ring, and MCP tool contributions for a plugin.
        case contributionSync(ContributionSyncPayload)

        /// Returns the execution result of a host-invoked MCP tool.
        case mcpResult(MCPToolResultPayload)

        /// Deposits bounded ephemeral state (`<= 64 KiB`) with the host prior to a hot-reload or hibernation exit.
        case reloadSaveState(ReloadStatePayload)

        /// Delivers previously saved ephemeral state back to a reconnected plugin after hot-reload or wake.
        case reloadRestoreState(ReloadStatePayload)

        /// Instructs an on-demand plugin to flush ephemeral state and exit cleanly to 0 MB idle RAM.
        case hibernateNotice(HibernateNoticePayload)

        /// Returns dynamic search rows for a live `LauncherQueryEvent`.
        case launcherResult(LauncherQueryResultPayload)

        /// Returns the execution result of an incoming `ExtensionIntentInvocation`.
        case extensionIntentResult(ExtensionIntentResult)

        /// Acknowledges successful receipt and handling of a prior wire message.
        case ack(WireAckPayload)

        /// Reports a framing, version, authorization, or validation failure.
        case error(WireErrorPayload)

    }

    // MARK: - Properties

    /// The wire protocol version spoken by the sender.
    public let protocolVersion: MacHooProtocolVersion

    /// The correlation identifier for matching replies and acknowledgements.
    public let requestID: String

    /// The timestamp when the message was created.
    public let sentAt: Date

    /// The typed message payload.
    public let payload: Payload

    // MARK: - Lifecycle

    /// Creates a versioned wire message envelope.
    ///
    /// - Parameters:
    ///   - protocolVersion: The wire protocol version spoken by the sender; defaults to `.current`.
    ///   - requestID: A unique correlation identifier; defaults to a fresh UUID string.
    ///   - sentAt: The creation timestamp; defaults to the current date.
    ///   - payload: The typed payload carried by this envelope.
    public init(
        protocolVersion: MacHooProtocolVersion = .current,
        requestID: String = UUID().uuidString,
        sentAt: Date = Date(),
        payload: Payload
    ) {

        self.protocolVersion = protocolVersion
        self.requestID       = requestID
        self.sentAt          = sentAt
        self.payload         = payload

    }

    // MARK: - Validation

    /// Validates the envelope correlation identifier and the semantic invariants of `payload`.
    ///
    /// - Throws: `MacHooError` if `requestID` is blank or any payload-specific invariant fails.
    public func validate() throws(MacHooError) {

        if requestID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

            throw .invalidWirePayload(reason: "Wire message requestID must not be empty.")

        }

        switch payload {
        case .handshake(let handshake):
            try PluginManifest.validatePluginID(handshake.pluginID)

            if let generation = handshake.reloadGeneration {

                guard generation > 0,
                    handshake.predecessorGeneration.map({ $0 > 0 && $0 < generation }) ?? true
                else { throw .invalidWirePayload(reason: "Invalid reload generation or predecessor.") }

            } else if handshake.predecessorGeneration != nil || handshake.developmentSession != nil {

                throw .invalidWirePayload(reason: "Reload metadata requires a launch generation.")

            }

            if handshake.clientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "Handshake clientName must not be empty.")

            }

            if !PluginManifest.isValidSemanticVersion(handshake.clientVersion) {

                throw .invalidWirePayload(
                    reason: "Handshake clientVersion '\(handshake.clientVersion)' must follow semantic versioning."
                )

            }

        case .activityUpsert(let upsert):
            _ = try upsert.makeActivity(updatedAt: sentAt)

        case .activityDismiss(let dismiss):
            try PluginManifest.validatePluginID(dismiss.pluginID)

            if let activityID = dismiss.activityID,
               activityID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "Dismiss activityID must not be empty when provided.")

            }

        case .pluginAction(let action):
            try PluginManifest.validatePluginID(action.pluginID)

            if action.actionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "PluginAction actionID must not be empty.")

            }

        case .hostEvent(let event):
            if let target = event.targetPluginID {

                try PluginManifest.validatePluginID(target)

            }

        case .capabilityRequest(let request):
            try PluginManifest.validatePluginID(request.pluginID)

            if request.capabilityAction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "CapabilityRequest capabilityAction must not be empty.")

            }

        case .capabilityResponse(let response):
            try PluginManifest.validatePluginID(response.pluginID)
            if response.inReplyTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "CapabilityResponse inReplyTo must not be empty.")

            }

        case .reloadNotice(let notice):
            try PluginManifest.validatePluginID(notice.pluginID)

        case .surfaceUpsert(let surface):
            try surface.validate()
            if !protocolVersion.supportsBindings {

                if try !surface.node.bindingPermissions().isEmpty {

                    throw .invalidWirePayload(reason: "Host-resolved surfaces require wire 1.8 or later.")

                }
                if surface.focusedKeys != nil {

                    throw .invalidWirePayload(reason: "Focused panel shortcuts require wire 1.8 or later.")

                }

            }

        case .surfacePatch(let patch):
            try patch.validate()
            if !protocolVersion.supportsBindings {

                for change in patch.patches where try !change.replacement.bindingPermissions().isEmpty {

                    throw .invalidWirePayload(reason: "Host-resolved patches require wire 1.8 or later.")

                }

            }

        case .surfaceDismiss(let dismiss):
            try PluginManifest.validatePluginID(dismiss.pluginID)

        case .contributionSync(let sync):
            try sync.validate()

        case .mcpResult(let result):
            try result.validate()

        case .reloadSaveState(let state), .reloadRestoreState(let state):
            try PluginManifest.validatePluginID(state.pluginID)
            _ = try state.decodedStateData()

        case .hibernateNotice(let notice):
            try PluginManifest.validatePluginID(notice.pluginID)
            if notice.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "HibernateNotice reason must not be empty.")

            }

        case .launcherResult(let result):
            try result.validate()

        case .extensionIntentResult(let result):
            try PluginManifest.validatePluginID(result.pluginID)
            if result.invocationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "ExtensionIntentResult invocationID must not be empty.")

            }

        case .ack(let ack):
            if ack.inReplyTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "Ack inReplyTo must not be empty.")

            }

        case .error(let error):
            if error.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

                throw .invalidWirePayload(reason: "Error message must not be empty.")

            }
        }

    }

}

// MARK: - MacHooWireMessage Codable

extension MacHooWireMessage: Codable {

    // Manual flat discriminator avoids Swift's auto-synthesized `{"caseName":{"_0":...}}` enum
    // encoding, which makes non-Swift IPC clients (Rust, TypeScript, Python, jq) miserable.
    private enum MessageType: String, Codable {

        case handshake
        case activityUpsert    = "activity.upsert"
        case activityDismiss   = "activity.dismiss"
        case pluginAction      = "plugin.action"
        case hostEvent         = "host.event"
        case capabilityRequest = "capability.request"
        case capabilityResponse = "capability.response"
        case reloadNotice      = "reload.notice"
        case surfaceUpsert     = "surface.upsert"
        case surfacePatch      = "surface.patch"
        case surfaceDismiss    = "surface.dismiss"
        case contributionSync  = "contribution.sync"
        case mcpResult         = "mcp.result"
        case reloadSaveState   = "reload.saveState"
        case reloadRestoreState = "reload.restoreState"
        case hibernateNotice   = "lifecycle.hibernateNotice"
        case launcherResult    = "launcher.result"
        case extensionIntentResult = "extensionIntent.result"
        case ack
        case error

    }

    private enum CodingKeys: String, CodingKey {

        case protocolVersion
        case requestID
        case sentAt
        case type
        case payload

    }

    /// Decodes a wire message envelope using its explicit `"type"` discriminator to resolve `payload`.
    ///
    /// - Parameter decoder: The decoder to read from.
    ///
    /// - Throws: `DecodingError` if any required envelope field is missing or malformed.
    public init(from decoder: any Decoder) throws {

        let container        = try decoder.container(keyedBy: CodingKeys.self)
        self.protocolVersion = try container.decode(MacHooProtocolVersion.self, forKey: .protocolVersion)
        self.requestID       = try container.decode(String.self, forKey: .requestID)
        self.sentAt          = try container.decode(Date.self, forKey: .sentAt)

        let type = try container.decode(MessageType.self, forKey: .type)
        switch type {
        case .handshake:
            self.payload = .handshake(try container.decode(HandshakePayload.self, forKey: .payload))
        case .activityUpsert:
            self.payload = .activityUpsert(try container.decode(ActivityUpsertPayload.self, forKey: .payload))
        case .activityDismiss:
            self.payload = .activityDismiss(try container.decode(ActivityDismissPayload.self, forKey: .payload))
        case .pluginAction:
            self.payload = .pluginAction(try container.decode(PluginActionPayload.self, forKey: .payload))
        case .hostEvent:
            self.payload = .hostEvent(try container.decode(HostEventPayload.self, forKey: .payload))
        case .capabilityRequest:
            self.payload = .capabilityRequest(
                try container.decode(CapabilityRequestPayload.self, forKey: .payload)
            )
        case .capabilityResponse:
            self.payload = .capabilityResponse(
                try container.decode(CapabilityResponsePayload.self, forKey: .payload)
            )
        case .reloadNotice:
            self.payload = .reloadNotice(try container.decode(ReloadNoticePayload.self, forKey: .payload))
        case .surfaceUpsert:
            self.payload = .surfaceUpsert(try container.decode(SurfaceUpsertPayload.self, forKey: .payload))
        case .surfacePatch:
            self.payload = .surfacePatch(try container.decode(SurfacePatchPayload.self, forKey: .payload))
        case .surfaceDismiss:
            self.payload = .surfaceDismiss(try container.decode(SurfaceDismissPayload.self, forKey: .payload))
        case .contributionSync:
            self.payload = .contributionSync(try container.decode(ContributionSyncPayload.self, forKey: .payload))
        case .mcpResult:
            self.payload = .mcpResult(try container.decode(MCPToolResultPayload.self, forKey: .payload))
        case .reloadSaveState:
            self.payload = .reloadSaveState(try container.decode(ReloadStatePayload.self, forKey: .payload))
        case .reloadRestoreState:
            self.payload = .reloadRestoreState(try container.decode(ReloadStatePayload.self, forKey: .payload))
        case .hibernateNotice:
            self.payload = .hibernateNotice(try container.decode(HibernateNoticePayload.self, forKey: .payload))
        case .launcherResult:
            self.payload = .launcherResult(try container.decode(LauncherQueryResultPayload.self, forKey: .payload))
        case .extensionIntentResult:
            self.payload = .extensionIntentResult(try container.decode(ExtensionIntentResult.self, forKey: .payload))
        case .ack:
            self.payload = .ack(try container.decode(WireAckPayload.self, forKey: .payload))
        case .error:
            self.payload = .error(try container.decode(WireErrorPayload.self, forKey: .payload))
        }

    }

    /// Encodes this wire message envelope with its flat `"type"` discriminator and `"payload"` object.
    ///
    /// - Parameter encoder: The encoder to write to.
    ///
    /// - Throws: Any encoding error thrown by the keyed container or nested payload.
    public func encode(to encoder: any Encoder) throws {

        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(protocolVersion, forKey: .protocolVersion)
        try container.encode(requestID, forKey: .requestID)
        try container.encode(sentAt, forKey: .sentAt)

        switch payload {
        case .handshake(let value):
            try container.encode(MessageType.handshake, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .activityUpsert(let value):
            try container.encode(MessageType.activityUpsert, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .activityDismiss(let value):
            try container.encode(MessageType.activityDismiss, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .pluginAction(let value):
            try container.encode(MessageType.pluginAction, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .hostEvent(let value):
            try container.encode(MessageType.hostEvent, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .capabilityRequest(let value):
            try container.encode(MessageType.capabilityRequest, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .capabilityResponse(let value):
            try container.encode(MessageType.capabilityResponse, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .reloadNotice(let value):
            try container.encode(MessageType.reloadNotice, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .surfaceUpsert(let value):
            try container.encode(MessageType.surfaceUpsert, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .surfacePatch(let value):
            try container.encode(MessageType.surfacePatch, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .surfaceDismiss(let value):
            try container.encode(MessageType.surfaceDismiss, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .contributionSync(let value):
            try container.encode(MessageType.contributionSync, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .mcpResult(let value):
            try container.encode(MessageType.mcpResult, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .reloadSaveState(let value):
            try container.encode(MessageType.reloadSaveState, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .reloadRestoreState(let value):
            try container.encode(MessageType.reloadRestoreState, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .hibernateNotice(let value):
            try container.encode(MessageType.hibernateNotice, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .launcherResult(let value):
            try container.encode(MessageType.launcherResult, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .extensionIntentResult(let value):
            try container.encode(MessageType.extensionIntentResult, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .ack(let value):
            try container.encode(MessageType.ack, forKey: .type)
            try container.encode(value, forKey: .payload)
        case .error(let value):
            try container.encode(MessageType.error, forKey: .type)
            try container.encode(value, forKey: .payload)
        }

    }

}

// MARK: - Wire Codec

/// Encodes and decodes `MacHooWireMessage` values as JSON or NDJSON with protocol version enforcement.
public struct MacHooWireCodec: Sendable {

    // MARK: - Properties

    /// The host protocol version enforced when decoding incoming messages.
    public let hostVersion: MacHooProtocolVersion

    // MARK: - Lifecycle

    /// Creates a wire codec enforcing compatibility against `hostVersion`.
    ///
    /// - Parameter hostVersion: The protocol version supported by this endpoint; defaults to `.current`.
    public init(hostVersion: MacHooProtocolVersion = .current) {

        self.hostVersion = hostVersion

    }

    // MARK: - Public API

    /// Encodes `message` as UTF-8 JSON with ISO 8601 dates and sorted keys.
    ///
    /// - Parameters:
    ///   - message: The wire message envelope to serialize.
    ///   - prettyPrinted: Pass `true` for indented human-readable output; defaults to `false`.
    ///
    /// - Returns: The serialized UTF-8 JSON bytes.
    ///
    /// - Throws: Any encoding error thrown by `JSONEncoder`.
    public func encode(
        _ message: MacHooWireMessage,
        prettyPrinted: Bool = false
    ) throws -> Data {

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // Always sort keys so wire frames stay deterministic for golden tests and protocol diffs.
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]

        return try encoder.encode(message)

    }

    /// Encodes `message` as a single newline-terminated JSON line (NDJSON) for stream transports.
    ///
    /// - Parameter message: The wire message envelope to frame.
    ///
    /// - Returns: Compact UTF-8 JSON terminated by a trailing LF (`0x0A`) byte.
    ///
    /// - Throws: Any encoding error thrown by `encode(_:prettyPrinted:)`.
    public func encodeLine(_ message: MacHooWireMessage) throws -> Data {

        // Never pretty-print an NDJSON frame: embedded newlines slice one message into invalid chunks.
        var data = try encode(message, prettyPrinted: false)
        data.append(0x0A)

        return data

    }

    /// Decodes a UTF-8 JSON or NDJSON wire message and optionally enforces protocol compatibility.
    ///
    /// - Parameters:
    ///   - data: The raw UTF-8 JSON bytes to decode.
    ///   - validateVersion: Pass `true` to reject messages incompatible with `hostVersion`; defaults to `true`.
    ///
    /// - Returns: The decoded `MacHooWireMessage`.
    ///
    /// - Throws: `MacHooError.invalidWirePayload` if JSON decoding fails, or
    ///   `MacHooError.unsupportedProtocolVersion` when `validateVersion` is `true` and versions are incompatible.
    public func decode(
        _ data: Data,
        validateVersion: Bool = true
    ) throws -> MacHooWireMessage {

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let message: MacHooWireMessage
        do {

            message = try decoder.decode(MacHooWireMessage.self, from: data)

        } catch {

            throw MacHooError.invalidWirePayload(reason: error.localizedDescription)

        }

        if validateVersion && !message.protocolVersion.isCompatible(with: hostVersion) {

            throw MacHooError.unsupportedProtocolVersion(
                received: message.protocolVersion,
                supported: hostVersion
            )

        }

        return message

    }

}

// MARK: - URL Routing

/// Builds and parses deep-link URL routes for lightweight plugin actions and activity dismissal.
///
/// Supported route shapes:
/// - Action: `<scheme>://plugin/<pluginID>/action/<actionID>?activity=<id>&param=value`
/// - Dismiss: `<scheme>://plugin/<pluginID>/dismiss?activity=<id>`
public enum MacHooURLRoute: Sendable, Hashable {

    // MARK: - Cases

    /// Triggers a plugin action via URL routing.
    case action(PluginAction)

    /// Dismisses one or all activities owned by a plugin.
    case dismiss(ActivityDismissPayload)

    // MARK: - Encoding & Parsing

    /// Assembles a URL representing this route under `scheme`.
    ///
    /// - Parameter scheme: The URL scheme to emit; defaults to `MacHooSDK.defaultURLScheme`.
    ///
    /// - Returns: The constructed deep-link `URL`.
    ///
    /// - Throws: `MacHooError.invalidWirePayload` if the plugin identifier, action identifier,
    ///   reserved `"activity"` query parameter, or URL assembly fails validation.
    public func makeURL(scheme: String = MacHooSDK.defaultURLScheme) throws(MacHooError) -> URL {

        var components    = URLComponents()
        components.scheme = scheme
        components.host   = "plugin"

        switch self {
        case .action(let action):
            try PluginManifest.validatePluginID(action.pluginID)

            guard !action.actionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {

                throw .invalidWirePayload(reason: "Action ID must not be empty in URL route.")

            }

            components.path = "/\(action.pluginID)/action/\(action.actionID)"

            var items: [URLQueryItem] = []
            if let activityID = action.activityID {

                items.append(URLQueryItem(name: "activity", value: activityID))

            }

            // Sort parameter keys for deterministic URL output and reject "activity" so caller
            // arguments cannot silently collide with the reserved `activityID` query slot on parse.
            for key in action.parameters.keys.sorted() {

                if key == "activity" {

                    throw .invalidWirePayload(
                        reason: "Parameter key 'activity' is reserved for activityID in URL routes."
                    )

                }

                items.append(URLQueryItem(name: key, value: action.parameters[key]))

            }

            components.queryItems = items.isEmpty ? nil : items

        case .dismiss(let payload):
            try PluginManifest.validatePluginID(payload.pluginID)
            components.path = "/\(payload.pluginID)/dismiss"

            if let activityID = payload.activityID {

                components.queryItems = [URLQueryItem(name: "activity", value: activityID)]

            }
        }

        guard let url = components.url else {

            throw .invalidWirePayload(reason: "Could not assemble URL route.")

        }

        return url

    }

    /// Parses a plugin deep-link URL route, optionally enforcing `expectedScheme`.
    ///
    /// - Parameters:
    ///   - url: The incoming URL to parse.
    ///   - expectedScheme: The required URL scheme matched case-insensitively, or `nil` to accept any scheme;
    ///     defaults to `MacHooSDK.defaultURLScheme`.
    ///
    /// - Returns: The parsed `MacHooURLRoute`.
    ///
    /// - Throws: `MacHooError.invalidWirePayload` if the scheme, host, path structure, plugin identifier,
    ///   or verb is invalid.
    public static func parse(
        _ url: URL,
        expectedScheme: String? = MacHooSDK.defaultURLScheme
    ) throws(MacHooError) -> MacHooURLRoute {

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {

            throw .invalidWirePayload(reason: "Malformed URL.")

        }

        if let expectedScheme, components.scheme?.lowercased() != expectedScheme.lowercased() {

            throw .invalidWirePayload(
                reason: "Expected URL scheme '\(expectedScheme)', got '\(components.scheme ?? "nil")'."
            )

        }

        guard components.host == "plugin" else {

            throw .invalidWirePayload(reason: "Expected URL host 'plugin'.")

        }

        let segments = components.path.split(separator: "/").map(String.init)
        guard segments.count >= 2 else {

            throw .invalidWirePayload(reason: "URL path must specify a plugin ID and route verb.")

        }

        let pluginID = segments[0]
        try PluginManifest.validatePluginID(pluginID)

        let queryItems = components.queryItems ?? []

        switch segments[1] {
        case "action":
            guard segments.count == 3, !segments[2].isEmpty else {

                throw .invalidWirePayload(reason: "Action URL route must include an action identifier.")

            }

            var activityID: String?
            var parameters: [String: String] = [:]

            for item in queryItems {

                guard let value = item.value else { continue }

                if item.name == "activity" {

                    activityID = value

                } else {

                    parameters[item.name] = value

                }

            }

            return .action(
                PluginAction(
                    pluginID: pluginID,
                    actionID: segments[2],
                    activityID: activityID,
                    parameters: parameters
                )
            )

        case "dismiss":
            guard segments.count == 2 else {

                throw .invalidWirePayload(reason: "Dismiss URL route does not accept extra path segments.")

            }

            let activityID = queryItems.first { $0.name == "activity" }?.value

            return .dismiss(ActivityDismissPayload(pluginID: pluginID, activityID: activityID))

        default:
            throw .invalidWirePayload(reason: "Unknown plugin URL route verb '\(segments[1])'.")
        }

    }

}
