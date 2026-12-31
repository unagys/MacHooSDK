import Foundation

// MARK: - Plugin Actions

/// Represents an action routed between the host surface and a plugin.
///
/// Host controls such as notch buttons, command palettes, shortcuts, and IPC clients construct
/// `PluginAction` values to invoke behavior on a registered plugin or notify the host of outbound events.
public struct PluginAction: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The reverse-DNS identifier of the target or originating plugin.
    public let pluginID: String

    /// The action or command identifier, such as `"start"`, `"pause"`, or `"reset"`.
    public let actionID: String

    /// The optional plugin-local activity identifier when triggered from a specific notch activity.
    public let activityID: String?

    /// The string key-value arguments accompanying the action.
    public let parameters: [String: String]

    // MARK: - Lifecycle

    /// Creates a plugin action descriptor.
    ///
    /// - Parameters:
    ///   - pluginID: The reverse-DNS identifier of the target or originating plugin.
    ///   - actionID: The command or action identifier to route.
    ///   - activityID: An optional plugin-local activity identifier, or `nil` for plugin-wide actions.
    ///   - parameters: Optional key-value arguments attached to the action.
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

}

// MARK: - Host Context

/// Defines the host capability surface provided to an active `MacHooPlugin`.
///
/// Each plugin receives a context scoped to its own `pluginID`, enforcing storage isolation and
/// preventing plugins from mutating activities owned by another plugin.
@MainActor
public protocol MacHooHostContext: AnyObject {

    // MARK: - Scoped Environment & Services

    /// The identifier of the plugin bound to this context.
    var pluginID: String { get }

    /// The current display surface, camera cutout, motion preference, and appearance metadata.
    var environment: HostEnvironmentInfo { get }

    /// The scoped key-value storage isolated to this plugin's namespace.
    var storage: any PluginStorage { get }

    /// The typed bundle of host capabilities available to this plugin.
    var capabilities: any HostCapabilities { get }

    // MARK: - Activity Lifecycle

    /// Publishes a new activity or replaces an existing activity with the same `id` for this plugin.
    ///
    /// Passing an activity with `state == .dismissed` removes any existing activity matching its `id`.
    ///
    /// - Parameter activity: The activity descriptor to validate and publish.
    ///
    /// - Throws: `MacHooError` if ownership validation or activity schema validation fails.
    func publish(_ activity: NotchActivity) throws

    /// Updates an existing published activity owned by this plugin.
    ///
    /// - Parameter activity: The replacement activity descriptor.
    ///
    /// - Throws: `MacHooError.activityNotFound` if no matching activity is currently published,
    ///   or another `MacHooError` if validation fails.
    func update(_ activity: NotchActivity) throws

    /// Dismisses a single activity published by this plugin.
    ///
    /// - Parameter activityID: The plugin-local identifier of the activity to remove.
    func dismissActivity(id activityID: String)

    /// Dismisses every active activity published by this plugin.
    func dismissAllActivities()

    // MARK: - Action Dispatch & Queries

    /// Dispatches an outbound action from the plugin to the host.
    ///
    /// - Parameter action: The action payload to forward to the host router.
    ///
    /// - Throws: Any error thrown by the host's outbound action handler or IPC transport.
    func dispatch(_ action: PluginAction) async throws

    /// Returns all activities currently published by this plugin, ordered by priority and recency.
    ///
    /// - Returns: The plugin's active `NotchActivity` descriptors.
    func activeActivities() -> [NotchActivity]

}

// MARK: - Default Implementations

public extension MacHooHostContext {

    /// Returns the shared no-op capability bundle when a host does not inject custom capabilities.
    var capabilities: any HostCapabilities { DefaultHostCapabilities.noop }

}
