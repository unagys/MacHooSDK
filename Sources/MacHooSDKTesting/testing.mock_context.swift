import Foundation
import MacHooSDK

/// Provides an in-memory `MacHooHostContext` test double for unit-testing plugins without launching a host.
///
/// Mirrors the production host's ownership checks, activity validation, dismissal semantics,
/// and deterministic priority sorting while recording every call for assertions.
@MainActor
public final class MockHostContext: MacHooHostContext {

    // MARK: - Context Identity & Dependencies

    /// Reverse-DNS identifier of the plugin bound to this mock context.
    public let pluginID: String

    /// Mutable display surface, camera cutout, motion, and appearance metadata exposed to the plugin.
    public var environment: HostEnvironmentInfo

    /// Isolated key-value storage scoped to `pluginID`.
    public let storage: any PluginStorage

    /// Controllable mock host capabilities double exposed through `capabilities`.
    public let mockCapabilities: MockHostCapabilities

    /// Exposes `mockCapabilities` through the `HostCapabilities` protocol requirement.
    public var capabilities: any HostCapabilities { mockCapabilities }

    // MARK: - Recorded Calls & Fault Injection

    /// Stores every validated `NotchActivity` passed to `publish(_:)` in call order.
    public private(set) var publishedActivities: [NotchActivity] = []

    /// Stores every validated `NotchActivity` passed to `update(_:)` in call order.
    public private(set) var updatedActivities: [NotchActivity] = []

    /// Stores every activity identifier passed to `dismissActivity(id:)` in call order.
    public private(set) var dismissedActivityIDs: [String] = []

    /// Tracks how many times `dismissAllActivities()` has been invoked.
    public private(set) var dismissAllCount = 0

    /// Stores every outbound `PluginAction` passed to `dispatch(_:)` in call order.
    public private(set) var dispatchedActions: [PluginAction] = []

    /// Optional one-shot error thrown and cleared on the next call to `publish(_:)`, or `nil`.
    public var nextPublishError: (any Error)?

    /// Optional one-shot error thrown and cleared on the next call to `dispatch(_:)`, or `nil`.
    public var nextDispatchError: (any Error)?

    // MARK: - Private State

    private var activeByID: [String: NotchActivity] = [:]

    // MARK: - Lifecycle

    /// Creates an isolated mock host context scoped to the specified plugin identifier.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier that all published activities must match.
    ///   - environment: Simulated host display surface and accessibility metadata.
    ///   - storage: Custom storage backing, or `nil` to allocate an `InMemoryPluginStorage`.
    ///   - capabilities: Controllable mock capabilities double injected into the context.
    public init(
        pluginID: String,
        environment: HostEnvironmentInfo = .default,
        storage: (any PluginStorage)? = nil,
        capabilities: MockHostCapabilities = MockHostCapabilities()
    ) {

        self.pluginID         = pluginID
        self.environment      = environment
        self.storage          = storage ?? InMemoryPluginStorage(pluginID: pluginID)
        self.mockCapabilities = capabilities

    }

    // MARK: - MacHooHostContext Conformance

    /// Publishes a new activity or replaces an existing one after enforcing ownership and validation rules.
    ///
    /// Passing an activity whose `state` is `.dismissed` records the call in `publishedActivities`
    /// and removes the entry from the active set.
    ///
    /// - Parameters:
    ///   - activity: Activity payload to publish under `pluginID`.
    ///
    /// - Throws: `nextPublishError` when armed, `MacHooError.pluginIDMismatch` if `activity.pluginID`
    ///   differs from `pluginID`, or any validation error thrown by `NotchActivity.validate()`.
    public func publish(_ activity: NotchActivity) throws {

        if let error = nextPublishError {

            // Consume before throwing so a plugin's immediate retry path sees normal behavior.
            nextPublishError = nil
            throw error

        }

        try verifyOwnershipAndValidate(activity)
        publishedActivities.append(activity)

        if activity.state == .dismissed {

            activeByID.removeValue(forKey: activity.id)

        } else {

            activeByID[activity.id] = activity

        }

    }

    /// Updates an existing active activity after enforcing ownership and validation rules.
    ///
    /// - Parameters:
    ///   - activity: Replacement activity payload matching an already-published `id`.
    ///
    /// - Throws: `MacHooError.activityNotFound` if no active entry exists for `activity.id`,
    ///   `MacHooError.pluginIDMismatch`, or any validation error thrown by `NotchActivity.validate()`.
    public func update(_ activity: NotchActivity) throws {

        try verifyOwnershipAndValidate(activity)

        guard activeByID[activity.id] != nil else {

            throw MacHooError.activityNotFound(pluginID: pluginID, activityID: activity.id)

        }

        updatedActivities.append(activity)

        if activity.state == .dismissed {

            activeByID.removeValue(forKey: activity.id)

        } else {

            activeByID[activity.id] = activity

        }

    }

    /// Records the dismissal and removes the specified activity from the active set if present.
    ///
    /// - Parameters:
    ///   - activityID: Plugin-local identifier of the activity to dismiss.
    public func dismissActivity(id activityID: String) {

        dismissedActivityIDs.append(activityID)
        activeByID.removeValue(forKey: activityID)

    }

    /// Increments `dismissAllCount` and removes every active activity in this context.
    public func dismissAllActivities() {

        dismissAllCount += 1
        activeByID.removeAll()

    }

    /// Records an outbound plugin action unless `nextDispatchError` is armed.
    ///
    /// - Parameters:
    ///   - action: Outbound action sent by the plugin to the host.
    ///
    /// - Throws: `nextDispatchError` when set, clearing it before throwing.
    public func dispatch(_ action: PluginAction) async throws {

        if let error = nextDispatchError {

            nextDispatchError = nil
            throw error

        }

        dispatchedActions.append(action)

    }

    /// Returns all currently active activities ordered by priority, recency, and identifier.
    ///
    /// - Returns: Active `NotchActivity` instances sorted deterministically to match production host ordering.
    public func activeActivities() -> [NotchActivity] {

        // Deterministic 3-key tie-breaker shields tests from Swift `Dictionary` per-process hash
        // randomization while matching `MacHooIPCServer` and `IPCPluginContext` ordering.
        activeByID.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }

    }

    // MARK: - Inspection & Reset

    /// Returns the currently active activity with the specified identifier, or `nil` if absent.
    ///
    /// - Parameters:
    ///   - id: Plugin-local activity identifier to look up.
    ///
    /// - Returns: The active `NotchActivity` for `id`, or `nil` when dismissed or unpublished.
    public func activity(id: String) -> NotchActivity? {

        activeByID[id]

    }

    /// Clears all recorded history arrays and counters without modifying active activities or storage.
    public func resetHistory() {

        publishedActivities.removeAll()
        updatedActivities.removeAll()
        dismissedActivityIDs.removeAll()
        dismissAllCount = 0
        dispatchedActions.removeAll()

    }

    // MARK: - Private Helpers

    private func verifyOwnershipAndValidate(_ activity: NotchActivity) throws(MacHooError) {

        guard activity.pluginID == pluginID else {

            throw .pluginIDMismatch(expected: pluginID, actual: activity.pluginID)

        }

        try activity.validate()

    }

}
