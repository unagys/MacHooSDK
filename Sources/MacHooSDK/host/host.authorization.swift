import Foundation

/// A declaration is a request. Only a live host can report the effective decision.
public enum MacHooPermissionStatus: Sendable, Equatable {

    case undeclared
    case unknown
    case granted
    case denied
    case inactive

}

/// Optional permission reporting for a host session. Older hosts leave the report unknown.
@MainActor
public final class MacHooPermissionReport {

    public private(set) var granted: Set<PluginPermission>?
    /// Consent for the floating player alone never grants a general surface override.
    public private(set) var permitsPlayerHandoff = false
    public let changes = MacHooSignal<Set<PluginPermission>>()
    let lifetimeChanges = MacHooSignal<Set<PluginPermission>>()

    public init() {}

    func replace(_ permissions: Set<PluginPermission>, playerHandoff: Bool) {

        guard permissions != granted || permitsPlayerHandoff != playerHandoff else { return }
        granted = permissions
        permitsPlayerHandoff = playerHandoff
        // Cancel the old scopes before any public callback can immediately regrant access.
        lifetimeChanges.replaceSnapshot(permissions)
        guard granted == permissions, permitsPlayerHandoff == playerHandoff else { return }
        changes.replaceSnapshot(permissions)

    }

    func reset() {

        lifetimeChanges.invalidateDelivery()
        changes.invalidateDelivery()
        granted = nil
        permitsPlayerHandoff = false

    }

}

/// Codable using strings so a newer host can add grants without invalidating older clients' reports.
struct PermissionUpdate: Codable, Sendable {

    let granted: [String]

}

public extension MacHooServices {

    /// A narrow host approval applies only to a player preserving its auxiliary surfaces.
    var permitsPlayerHandoff: Bool {

        guard lifetime.active, permissions.contains(.surfaceOverride) else { return false }
        return status(for: .surfaceOverride) == .granted
            || (context.capabilities.permissionReport?.permitsPlayerHandoff == true && status(for: .mediaRead) == .granted)

    }

    /// Reports the effective permission for this activation, including partial revocations.
    func status(for permission: PluginPermission) -> MacHooPermissionStatus {

        guard lifetime.active else { return .inactive }
        guard permissions.contains(permission) || (permission == .mediaRead && permissions.contains(.mediaControl))
        else { return .undeclared }
        guard let grants = context.capabilities.permissionReport?.granted else { return .unknown }
        return grants.contains(permission) ? .granted : .denied

    }

    /// The status stream survives revocations so a consumer can resubscribe after a new grant.
    func permission(_ permission: PluginPermission) -> MacHooState<MacHooPermissionStatus> {

        let read: @MainActor () -> MacHooPermissionStatus = { [weak self] in

            self?.status(for: permission) ?? .inactive

        }
        let events: MacHooEvents<MacHooPermissionStatus>
        if let report = context.capabilities.permissionReport {

            events = lifetime.shared(report.changes).map { _ in read() }

        } else {

            events = .init(owner: lifetime) { _ in MacHooSubscription {} }

        }
        return .init(current: read, events: events)

    }

}
