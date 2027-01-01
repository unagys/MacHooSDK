import Foundation
import MacHooUI

// MARK: - VPN Capability

/// Describes the lifecycle state of a host-monitored VPN tunnel.
public enum VPNConnectionState: String, CaseIterable, Sendable, Hashable, Codable {

    /// No VPN tunnel is currently established.
    case disconnected

    /// The VPN tunnel is negotiating a connection.
    case connecting

    /// The VPN tunnel is established and routing traffic.
    case connected

    /// The VPN tunnel is tearing down an active session.
    case disconnecting

    /// The VPN tunnel terminated unexpectedly without a user-initiated disconnect.
    case dropped

}

/// Represents a point-in-time snapshot of the active VPN connection exposed by the host.
public struct VPNSnapshot: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// The stable identifier of the VPN configuration or tunnel.
    public let id: String

    /// The human-readable display name of the VPN service.
    public let name: String

    /// The current connection lifecycle state.
    public let state: VPNConnectionState

    /// The remote server hostname or IP address, or `nil` when unavailable.
    public let serverAddress: String?

    /// The timestamp when the current session entered `.connected`, or `nil` when not connected.
    public let connectedSince: Date?

    // MARK: - Lifecycle

    /// Creates a VPN connection snapshot.
    ///
    /// - Parameters:
    ///   - id: The stable identifier of the VPN configuration.
    ///   - name: The display name of the VPN service.
    ///   - state: The current connection state.
    ///   - serverAddress: The remote server address, or `nil` if unknown.
    ///   - connectedSince: The session start timestamp, or `nil` if disconnected.
    public init(
        id: String,
        name: String,
        state: VPNConnectionState,
        serverAddress: String? = nil,
        connectedSince: Date? = nil
    ) {

        self.id             = id
        self.name           = name
        self.state          = state
        self.serverAddress  = serverAddress
        self.connectedSince = connectedSince

    }

}

/// Provides host-observed VPN status snapshots and on-demand refresh requests.
@MainActor
public protocol VPNCapability: AnyObject {

    /// The latest VPN snapshot reported by the host, or `nil` when no VPN is observed.
    var currentVPN: VPNSnapshot? { get }

    /// Emits whenever the host observes a VPN state transition or tunnel change.
    var onVPNChanged: MacHooSignal<VPNSnapshot?> { get }

    /// Requests that the host re-query its VPN state and emit any updated snapshot.
    ///
    /// - Throws: Any transport or host error encountered while triggering the refresh.
    func refreshVPNStatus() async throws

}

// MARK: - Network Capability

/// Classifies the primary network transport interface reported by the host.
public enum NetworkInterfaceKind: String, CaseIterable, Sendable, Hashable, Codable {

    /// A wireless local area network interface.
    case wifi

    /// A wired Ethernet interface.
    case ethernet

    /// A cellular or tethered mobile data interface.
    case cellular

    /// Another active interface type not enumerated separately.
    case other

    /// No active network interface is available.
    case none

}

/// Represents a snapshot of the host's network reachability and active interface metadata.
public struct NetworkStatusSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Indicates whether a local network link is active.
    public let isOnline: Bool

    /// The primary transport interface currently carrying traffic.
    public let interfaceKind: NetworkInterfaceKind

    /// The active network name (such as an SSID or interface label), or `nil` if unavailable.
    public let networkName: String?

    /// Indicates whether the host has confirmed external internet reachability.
    public let hasInternetReachability: Bool

    /// Indicates whether macOS marks the active path as expensive (for example, a hotspot).
    public let isExpensive: Bool

    // MARK: - Lifecycle

    /// Creates a network status snapshot.
    ///
    /// - Parameters:
    ///   - isOnline: `true` if a local network link is active.
    ///   - interfaceKind: The primary transport interface kind.
    ///   - networkName: The active network name, or `nil` when unavailable.
    ///   - hasInternetReachability: `true` if external reachability is available.
    ///   - isExpensive: `true` if the path is billed or constrained.
    public init(
        isOnline: Bool,
        interfaceKind: NetworkInterfaceKind,
        networkName: String? = nil,
        hasInternetReachability: Bool = true,
        isExpensive: Bool = false
    ) {

        self.isOnline                = isOnline
        self.interfaceKind           = interfaceKind
        self.networkName             = networkName
        self.hasInternetReachability = hasInternetReachability
        self.isExpensive             = isExpensive

    }

}

/// Provides host-multiplexed network interface and reachability updates.
@MainActor
public protocol NetworkCapability: AnyObject {

    /// The most recent network status snapshot, or `nil` if not yet observed.
    var currentNetwork: NetworkStatusSnapshot? { get }

    /// Emits whenever the host observes a network interface or reachability change.
    var onNetworkChanged: MacHooSignal<NetworkStatusSnapshot> { get }

}

// MARK: - External Drive Capability

/// Describes a mount or ejection lifecycle transition for an external volume.
public enum DriveEventKind: String, CaseIterable, Sendable, Hashable, Codable {

    /// The volume mounted and became accessible.
    case mounted

    /// The host initiated an ejection request for the volume.
    case ejecting

    /// The volume ejected cleanly and is safe to disconnect.
    case ejected

    /// Ejection failed, typically because files on the volume remain open.
    case ejectFailed

    /// The volume disappeared without a clean ejection.
    case unmountedUnexpectedly

}

/// Represents a lifecycle event emitted for an external or removable storage volume.
public struct MountedDriveEvent: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// The stable identifier matching `volumeUUID`.
    public let id: String

    /// The unique volume UUID reported by the operating system.
    public let volumeUUID: String

    /// The optional host-issued mount-epoch token required by strict hosts when ejecting.
    public let connectionToken: String?

    /// The user-visible volume name.
    public let name: String

    /// The filesystem mount point path of the volume.
    public let mountPath: String

    /// The lifecycle transition represented by this event.
    public let kind: DriveEventKind

    /// The total capacity of the volume in bytes, or `nil` if unavailable.
    public let totalBytes: Int64?

    /// The remaining free capacity of the volume in bytes, or `nil` if unavailable.
    public let availableBytes: Int64?

    /// Indicates whether the operating system classifies the volume as removable media.
    public let isRemovable: Bool

    /// The human-readable failure explanation when `kind` is `.ejectFailed`, or `nil` otherwise.
    public let failureReason: String?

    // MARK: - Lifecycle

    /// Creates a mounted drive lifecycle event.
    ///
    /// - Parameters:
    ///   - volumeUUID: The unique volume UUID (also assigned to `id`).
    ///   - connectionToken: An optional mount-epoch token binding ejection requests to this mount instance.
    ///   - name: The user-visible volume name.
    ///   - mountPath: The filesystem path where the volume is mounted.
    ///   - kind: The drive lifecycle transition kind.
    ///   - totalBytes: The total volume capacity in bytes, or `nil` if unavailable.
    ///   - availableBytes: The free capacity in bytes, or `nil` if unavailable.
    ///   - isRemovable: `true` if the volume is removable media.
    ///   - failureReason: An optional failure reason for `.ejectFailed` events.
    public init(
        volumeUUID: String,
        connectionToken: String? = nil,
        name: String,
        mountPath: String,
        kind: DriveEventKind,
        totalBytes: Int64? = nil,
        availableBytes: Int64? = nil,
        isRemovable: Bool = true,
        failureReason: String? = nil
    ) {

        self.id              = volumeUUID
        self.volumeUUID      = volumeUUID
        self.connectionToken = connectionToken
        self.name            = name
        self.mountPath       = mountPath
        self.kind            = kind
        self.totalBytes      = totalBytes
        self.availableBytes  = availableBytes
        self.isRemovable     = isRemovable
        self.failureReason   = failureReason

    }

}

/// Provides host-mediated external volume monitoring and safe ejection requests.
@MainActor
public protocol DriveCapability: AnyObject {

    /// Emits whenever an external volume mounts, ejects, or fails ejection.
    var onDriveEvent: MacHooSignal<MountedDriveEvent> { get }

    /// Requests that the host safely eject the volume identified by `volumeUUID`.
    ///
    /// - Parameters:
    ///   - volumeUUID: The UUID of the volume to eject.
    ///   - connectionToken: The mount-epoch token from `MountedDriveEvent.connectionToken`, or `nil`
    ///     when the host does not enforce mount-epoch binding.
    ///
    /// - Throws: Any host or IPC error if ejection is rejected or fails to dispatch.
    func ejectDrive(volumeUUID: String, connectionToken: String?) async throws

    /// Requests that the host safely eject `volumeUUID` without specifying a mount-epoch token.
    ///
    /// - Parameter volumeUUID: The UUID of the volume to eject.
    ///
    /// - Throws: Any host or IPC error if ejection is rejected or fails to dispatch.
    func ejectDrive(volumeUUID: String) async throws

}

// MARK: - DriveCapability Defaults

public extension DriveCapability {

    /// Forwards an untokenized ejection request to `ejectDrive(volumeUUID:connectionToken:)` with `nil`.
    ///
    /// - Parameter volumeUUID: The UUID of the volume to eject.
    ///
    /// - Throws: Any error thrown by `ejectDrive(volumeUUID:connectionToken:)`.
    func ejectDrive(volumeUUID: String) async throws {

        // Legacy callers without a mount-epoch token pass nil; strict hosts still reject that
        // so a delayed eject click cannot nuke a freshly re-plugged volume sharing the same UUID.
        try await ejectDrive(volumeUUID: volumeUUID, connectionToken: nil)

    }

}

// MARK: - Sleep Assertion Capability

/// Specifies which power-management sleep tier a sleep assertion suppresses.
public enum SleepAssertionMode: String, CaseIterable, Sendable, Hashable, Codable {

    /// Prevents both the display and system from idling to sleep.
    case display

    /// Prevents system idle sleep while allowing the display to dim or sleep.
    case system

}

/// Represents a host-managed stay-awake assertion acquired on behalf of a plugin.
public struct SleepAssertionState: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The plugin-supplied identifier used to track and release this assertion.
    public let assertionID: String

    /// The sleep tier suppressed by this assertion.
    public let mode: SleepAssertionMode

    /// The human-readable reason surfaced in power diagnostics.
    public let reason: String

    /// The optional expiration timestamp after which the host automatically releases the assertion.
    public let expiresAt: Date?

    // MARK: - Lifecycle

    /// Creates a sleep assertion descriptor.
    ///
    /// - Parameters:
    ///   - assertionID: The unique identifier for the assertion.
    ///   - mode: The sleep suppression mode.
    ///   - reason: The human-readable reason describing why sleep is prevented.
    ///   - expiresAt: An optional automatic expiration date, or `nil` for an indefinite assertion.
    public init(
        assertionID: String,
        mode: SleepAssertionMode,
        reason: String,
        expiresAt: Date? = nil
    ) {

        self.assertionID = assertionID
        self.mode        = mode
        self.reason      = reason
        self.expiresAt   = expiresAt

    }

    var isValidHostUpdate: Bool {

        let trimmedID     = assertionID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedID == assertionID,
            !trimmedID.isEmpty,
            trimmedID.count <= 128,
            !assertionID.contains("\0"),
            !assertionID.contains("\n"),
            !assertionID.contains("\r"),
            !trimmedReason.isEmpty,
            reason.count <= 128
        else { return false }
        if let expiresAt, !expiresAt.timeIntervalSince1970.isFinite { return false }
        return true

    }

}

/// Mediates stay-awake power assertions through the host so plugins avoid managing raw power handles.
@MainActor
public protocol SleepAssertionCapability: AnyObject {

    /// The currently active sleep assertion, or `nil` when none is held.
    var activeAssertion: SleepAssertionState? { get }

    /// Emits authoritative host-pushed sleep assertion updates (`nil` when released, expired, or cleared).
    var onAssertionChanged: MacHooSignal<SleepAssertionState?> { get }

    /// Acquires or replaces a host-managed sleep assertion.
    ///
    /// - Parameter state: The sleep assertion parameters to activate.
    ///
    /// - Throws: Any host or IPC error if the assertion cannot be acquired.
    func acquireAssertion(_ state: SleepAssertionState) async throws

    /// Releases a previously acquired sleep assertion by identifier.
    ///
    /// - Parameter assertionID: The identifier of the assertion to release.
    ///
    /// - Throws: Any host or IPC error if the release fails to dispatch.
    func releaseAssertion(id assertionID: String) async throws

}

// MARK: - SleepAssertionCapability Defaults

public extension SleepAssertionCapability {

    /// Default inert signal preserving source compatibility for conformers without host-pushed updates.
    var onAssertionChanged: MacHooSignal<SleepAssertionState?> { MacHooSignal() }

}

// MARK: - Overlay Surface Capability

/// Describes a presentation lifecycle transition for a standalone host overlay surface.
public enum OverlayPresentationAction: String, CaseIterable, Sendable, Hashable, Codable {

    /// Presents a new overlay surface.
    case present

    /// Updates an already visible overlay surface in place.
    case update

    /// Dismisses an active overlay surface.
    case dismiss

}

/// Represents a state change broadcast for a host-managed overlay surface.
public struct OverlaySurfaceUpdate: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The descriptor identifying the overlay surface and its presentation options.
    public let descriptor: OverlaySurfaceDescriptor

    /// The lifecycle transition applied to the overlay.
    public let action: OverlayPresentationAction

    /// The arbitrary string metadata accompanying the transition.
    public let metadata: [String: String]

    // MARK: - Lifecycle

    /// Creates an overlay surface update payload.
    ///
    /// - Parameters:
    ///   - descriptor: The descriptor of the affected overlay surface.
    ///   - action: The presentation transition applied to `descriptor`.
    ///   - metadata: Optional metadata attached to the update.
    public init(
        descriptor: OverlaySurfaceDescriptor,
        action: OverlayPresentationAction,
        metadata: [String: String] = [:]
    ) {

        self.descriptor = descriptor
        self.action     = action
        self.metadata   = metadata

    }

}

/// Mediates standalone host overlay surfaces such as lock screens, full-screen shades, and HUDs.
@MainActor
public protocol OverlayCapability: AnyObject {

    /// The overlay descriptors currently active in the host.
    var activeOverlays: [OverlaySurfaceDescriptor] { get }

    /// Emits whenever an overlay surface is presented, updated, or dismissed.
    var onOverlayChanged: MacHooSignal<OverlaySurfaceUpdate> { get }

    /// Presents or updates an overlay surface with optional metadata.
    ///
    /// - Parameters:
    ///   - descriptor: The overlay surface configuration to present.
    ///   - metadata: Key-value metadata passed through to the host surface renderer.
    ///
    /// - Throws: Any host or IPC error if presentation fails.
    func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, metadata: [String: String]) async throws

    /// Presents or updates an overlay surface rendered from a validated declarative `MacHooViewNode` tree.
    ///
    /// Unlike `presentOverlay(_:metadata:)`, declarative overlay presentation fails closed when
    /// unsupported, invalid, or rejected by the host, and never falls back to metadata delivery.
    ///
    /// - Parameters:
    ///   - descriptor: The overlay surface configuration to present.
    ///   - content: The declarative UI tree rendered inside the overlay surface.
    ///
    /// - Throws: `MacHooServiceError.unavailable` when unsupported, `MacHooError` on validation or
    ///   wire rejection, `CancellationError`, or any host presentation error.
    func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, content: MacHooViewNode) async throws

    /// Dismisses an active overlay surface by identifier.
    ///
    /// - Parameter surfaceID: The identifier of the overlay surface to dismiss.
    ///
    /// - Throws: Any host or IPC error if dismissal fails to dispatch.
    func dismissOverlay(id surfaceID: String) async throws

}

// MARK: - OverlayCapability Defaults

public extension OverlayCapability {

    /// Presents or updates an overlay surface with empty metadata.
    ///
    /// - Parameter descriptor: The overlay surface configuration to present.
    ///
    /// - Throws: Any error thrown by `presentOverlay(_:metadata:)`.
    func presentOverlay(_ descriptor: OverlaySurfaceDescriptor) async throws {

        try await presentOverlay(descriptor, metadata: [:])

    }

    /// Fails closed on legacy `OverlayCapability` conformers that do not implement declarative overlay content.
    func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, content: MacHooViewNode) async throws {

        throw MacHooServiceError.unavailable

    }

}

// MARK: - Overlay Content Wire Validation

enum OverlayContentCodec {

    static let maxContentJSONBytes = 262_144

    static func validateAndEncode(
        descriptor: OverlaySurfaceDescriptor,
        content: MacHooViewNode
    ) throws -> String {

        try PluginManifest.validatePluginID(descriptor.pluginID)

        let cleanID = descriptor.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID == descriptor.id,
              descriptor.id.count <= MacHooUIValidationLimits.maxIdentifierLength
        else {

            throw MacHooError.invalidWirePayload(
                reason: "Overlay surfaceID must be 1...\(MacHooUIValidationLimits.maxIdentifierLength) trimmed characters."
            )

        }

        guard !descriptor.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              descriptor.title.count <= 128
        else {

            throw MacHooError.invalidWirePayload(reason: "Overlay title must be 1...128 characters.")

        }

        try content.validate()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        let data: Data
        do {

            data = try encoder.encode(content)

        } catch {

            throw MacHooError.invalidWirePayload(
                reason: "Failed to encode overlay content: \(error.localizedDescription)"
            )

        }

        guard data.count <= maxContentJSONBytes else {

            throw MacHooError.invalidWirePayload(
                reason: "Overlay contentJSON exceeded maximum of \(maxContentJSONBytes) UTF-8 bytes."
            )

        }

        guard let json = String(data: data, encoding: .utf8) else {

            throw MacHooError.invalidWirePayload(reason: "Overlay contentJSON is not valid UTF-8.")

        }

        return json

    }

}
