import Foundation

/// Additional host capabilities supporting VPN, network, external drives, sleep assertions,
/// standalone overlays (such as lock screens), and reusable widgets — strictly pure contracts
/// with zero private OS APIs.

// MARK: - VPN Capability

public enum VPNConnectionState: String, CaseIterable, Sendable, Hashable, Codable {

    case disconnected
    case connecting
    case connected
    case disconnecting
    case dropped

}

public struct VPNSnapshot: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let name: String
    public let state: VPNConnectionState
    public let serverAddress: String?
    public let connectedSince: Date?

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

@MainActor
public protocol VPNCapability: AnyObject {

    var currentVPN: VPNSnapshot? { get }
    var onVPNChanged: MacHooSignal<VPNSnapshot?> { get }

    func refreshVPNStatus() async throws

}

// MARK: - Network Capability

public enum NetworkInterfaceKind: String, CaseIterable, Sendable, Hashable, Codable {

    case wifi
    case ethernet
    case cellular
    case other
    case none

}

public struct NetworkStatusSnapshot: Sendable, Hashable, Codable {

    public let isOnline: Bool
    public let interfaceKind: NetworkInterfaceKind
    public let networkName: String?
    public let hasInternetReachability: Bool
    public let isExpensive: Bool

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

@MainActor
public protocol NetworkCapability: AnyObject {

    var currentNetwork: NetworkStatusSnapshot? { get }
    var onNetworkChanged: MacHooSignal<NetworkStatusSnapshot> { get }

}

// MARK: - External Drive Capability

public enum DriveEventKind: String, CaseIterable, Sendable, Hashable, Codable {

    case mounted
    case ejecting
    case ejected
    case ejectFailed
    case unmountedUnexpectedly

}

public struct MountedDriveEvent: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let volumeUUID: String
    /// Optional host-issued mount-epoch token required by strict hosts when ejecting.
    public let connectionToken: String?
    public let name: String
    public let mountPath: String
    public let kind: DriveEventKind
    public let totalBytes: Int64?
    public let availableBytes: Int64?
    public let isRemovable: Bool
    public let failureReason: String?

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

@MainActor
public protocol DriveCapability: AnyObject {

    var onDriveEvent: MacHooSignal<MountedDriveEvent> { get }

    func ejectDrive(volumeUUID: String, connectionToken: String?) async throws

    func ejectDrive(volumeUUID: String) async throws

}

public extension DriveCapability {

    func ejectDrive(volumeUUID: String) async throws {

        try await ejectDrive(volumeUUID: volumeUUID, connectionToken: nil)

    }

}

// MARK: - Sleep Assertion Capability (Stay Awake)

public enum SleepAssertionMode: String, CaseIterable, Sendable, Hashable, Codable {

    case display
    case system

}

public struct SleepAssertionState: Sendable, Hashable, Codable {

    public let assertionID: String
    public let mode: SleepAssertionMode
    public let reason: String
    public let expiresAt: Date?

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

}

@MainActor
public protocol SleepAssertionCapability: AnyObject {

    var activeAssertion: SleepAssertionState? { get }

    func acquireAssertion(_ state: SleepAssertionState) async throws
    func releaseAssertion(id assertionID: String) async throws

}

// MARK: - Overlay Surface Capability (Lock Screen / Fullscreen / HUD)

public enum OverlayPresentationAction: String, CaseIterable, Sendable, Hashable, Codable {

    case present
    case update
    case dismiss

}

public struct OverlaySurfaceUpdate: Sendable, Hashable, Codable {

    public let descriptor: OverlaySurfaceDescriptor
    public let action: OverlayPresentationAction
    public let metadata: [String: String]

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

@MainActor
public protocol OverlayCapability: AnyObject {

    var activeOverlays: [OverlaySurfaceDescriptor] { get }
    var onOverlayChanged: MacHooSignal<OverlaySurfaceUpdate> { get }

    func presentOverlay(_ descriptor: OverlaySurfaceDescriptor, metadata: [String: String]) async throws
    func dismissOverlay(id surfaceID: String) async throws

}

public extension OverlayCapability {

    func presentOverlay(_ descriptor: OverlaySurfaceDescriptor) async throws {

        try await presentOverlay(descriptor, metadata: [:])

    }

}
