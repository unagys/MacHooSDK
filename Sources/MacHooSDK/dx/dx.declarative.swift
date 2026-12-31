import Foundation

// MARK: - Persistent Setting Property Wrapper

/// Persists a typed `Codable` preference value into a plugin's scoped `PluginStorage` with zero boilerplate.
///
/// Bind the wrapper to a live `PluginStorage` inside `activate(in:)` via `$mySetting.bind(context.storage)` so
/// reads and writes automatically persist under the plugin's isolated key namespace.
@MainActor
@propertyWrapper
public final class MacHooSetting<Value: Codable & Sendable> {

    // MARK: - Properties

    /// Stable storage key within the plugin's `PluginStorage` namespace.
    public let key: String

    /// Default value returned before any persisted value exists or when unbound.
    public let defaultValue: Value

    /// Optional human-readable label surfaced when generating a Settings schema.
    public let title: String?

    private var cachedValue: Value
    // SAFETY: `PluginStorage` implementations are value-backed or vault handles that never retain
    // the plugin instance, so storing an existential reference here cannot introduce a retain cycle.
    private var storage: (any PluginStorage)?

    // MARK: - Lifecycle

    /// Creates a typed plugin setting descriptor.
    ///
    /// - Parameters:
    ///   - wrappedValue: Default value used before storage binding or when no value is persisted yet.
    ///   - key: Storage key unique within this plugin's namespace.
    ///   - title: Optional display label for generated settings forms.
    public init(wrappedValue: Value, key: String, title: String? = nil) {

        self.key          = key
        self.defaultValue = wrappedValue
        self.title        = title
        self.cachedValue  = wrappedValue

    }

    // MARK: - Property Wrapper Access

    /// Reads the cached setting value or writes and persists an updated value to bound storage.
    public var wrappedValue: Value {

        get { cachedValue }
        set {
            cachedValue = newValue
            // Persist eagerly on mutation; ignore throw here because Swift property setters cannot throw.
            // Callers requiring strict persistence error propagation should invoke `save(_:)` directly.
            try? storage?.set(newValue, forKey: key)
        }

    }

    /// Exposes binding, reload, and throwing persistence operations via `$propertyName`.
    public var projectedValue: MacHooSetting<Value> { self }

    // MARK: - Storage Binding

    /// Binds this setting to `storage` and immediately hydrates `wrappedValue` if a stored value exists.
    ///
    /// - Parameter storage: Scoped plugin storage provided by `MacHooHostContext.storage`.
    public func bind(_ storage: any PluginStorage) {

        self.storage = storage
        if let loaded = try? storage.value(forKey: key, as: Value.self) {

            cachedValue = loaded

        }

    }

    /// Writes `value` to bound storage and propagates any persistence error.
    ///
    /// - Parameter value: New value to persist.
    ///
    /// - Throws: Any `MacHooError` thrown by `PluginStorage.set(_:forKey:)`.
    public func save(_ value: Value) throws {

        cachedValue = value
        guard let storage else { return }
        try storage.set(value, forKey: key)

    }

    /// Resets the setting back to `defaultValue` and removes the persisted key from storage.
    public func reset() {

        cachedValue = defaultValue
        storage?.removeValue(forKey: key)

    }

}

// MARK: - Declarative Action Routing

/// Binds a typed action identifier to an async handler invoked when the host dispatches `PluginAction`.
@MainActor
public struct MacHooActionRoute {

    // MARK: - Properties

    /// Exact action identifier matched against `PluginAction.actionID`.
    public let actionID: String

    /// Async handler invoked when a matching `PluginAction` arrives.
    public let handler: @MainActor (PluginAction, any MacHooHostContext) async throws -> Void

    // MARK: - Lifecycle

    /// Creates a declarative action route.
    ///
    /// - Parameters:
    ///   - actionID: Exact action identifier handled by this route.
    ///   - handler: Async closure executed on `@MainActor`.
    public init(
        _ actionID: String,
        handler: @escaping @MainActor (PluginAction, any MacHooHostContext) async throws -> Void
    ) {

        self.actionID = actionID
        self.handler  = handler

    }

}

/// Composes `[MacHooActionRoute]` lists using Swift result-builder syntax without external macro dependencies.
@resultBuilder
public enum MacHooActionBuilder {

    /// Combines sequential route groups into a single flat array.
    public static func buildBlock(_ components: [MacHooActionRoute]...) -> [MacHooActionRoute] {

        components.flatMap { $0 }

    }

    /// Lifts a single `MacHooActionRoute` into a single-element list.
    public static func buildExpression(_ expression: MacHooActionRoute) -> [MacHooActionRoute] {

        [expression]

    }

    /// Handles optional `if` branches cleanly.
    public static func buildOptional(_ component: [MacHooActionRoute]?) -> [MacHooActionRoute] {

        component ?? []

    }

    /// Handles the `if` branch of an `if/else` block.
    public static func buildEither(first component: [MacHooActionRoute]) -> [MacHooActionRoute] {

        component

    }

    /// Handles the `else` branch of an `if/else` block.
    public static func buildEither(second component: [MacHooActionRoute]) -> [MacHooActionRoute] {

        component

    }

    /// Flattens `for ... in` loops inside an action table.
    public static func buildArray(_ components: [[MacHooActionRoute]]) -> [MacHooActionRoute] {

        components.flatMap { $0 }

    }

}

// MARK: - Declarative MCP Tool Table

/// Pairs an `MCPToolContribution` descriptor with its typed invocation handler.
@MainActor
public struct MacHooDeclarativeMCPTool {

    // MARK: - Properties

    /// Wire-serializable MCP tool metadata and JSON Schema published to the host.
    public let contribution: MCPToolContribution

    /// Async invocation handler returning a text result or error payload.
    public let handler: @MainActor (MCPToolInvocationEvent, any MacHooHostContext) async throws -> MCPToolResultPayload

    // MARK: - Lifecycle

    /// Creates a declarative MCP tool binding.
    ///
    /// - Parameters:
    ///   - name: Stable MCP tool name matching `[A-Za-z0-9_.-]{1,64}`.
    ///   - title: Display title shown in confirmation UI.
    ///   - description: Tool description surfaced to MCP clients.
    ///   - inputSchemaJSON: JSON Schema object string; defaults to an empty object schema.
    ///   - requiresConfirmation: Pass `true` to require explicit user confirmation before execution.
    ///   - handler: Async execution closure returning `MCPToolResultPayload`.
    public init(
        name: String,
        title: String,
        description: String,
        inputSchemaJSON: String = #"{"type":"object","properties":{}}"#,
        requiresConfirmation: Bool = false,
        handler: @escaping @MainActor (MCPToolInvocationEvent, any MacHooHostContext) async throws -> MCPToolResultPayload
    ) {

        self.contribution = MCPToolContribution(
            name: name,
            title: title,
            description: description,
            inputSchemaJSON: inputSchemaJSON,
            requiresConfirmation: requiresConfirmation
        )
        self.handler = handler

    }

}

/// Composes `[MacHooDeclarativeMCPTool]` declarations using Swift result-builder syntax.
@resultBuilder
public enum MacHooMCPToolBuilder {

    /// Combines sequential tool groups into a single array.
    public static func buildBlock(_ components: [MacHooDeclarativeMCPTool]...) -> [MacHooDeclarativeMCPTool] {

        components.flatMap { $0 }

    }

    /// Lifts a single tool declaration into an array.
    public static func buildExpression(_ expression: MacHooDeclarativeMCPTool) -> [MacHooDeclarativeMCPTool] {

        [expression]

    }

    /// Handles optional `if` branches cleanly.
    public static func buildOptional(_ component: [MacHooDeclarativeMCPTool]?) -> [MacHooDeclarativeMCPTool] {

        component ?? []

    }

    /// Handles the first branch of an `if/else` block.
    public static func buildEither(first component: [MacHooDeclarativeMCPTool]) -> [MacHooDeclarativeMCPTool] {

        component

    }

    /// Handles the second branch of an `if/else` block.
    public static func buildEither(second component: [MacHooDeclarativeMCPTool]) -> [MacHooDeclarativeMCPTool] {

        component

    }

}

// MARK: - Declarative Plugin Protocol

/// Reduces plugin boilerplate by auto-dispatching `PluginAction` routes and exporting declared MCP tools.
///
/// Built purely on Swift standard result builders and property wrappers so plugins enjoy concise
/// declarative ergonomics while keeping `MacHooSDK` strictly zero-dependency.
@MainActor
public protocol MacHooDeclarativePlugin: MacHooPlugin {

    /// Declarative action route table dispatched automatically by `handleAction(_:in:)`.
    @MacHooActionBuilder
    var actionRoutes: [MacHooActionRoute] { get }

    /// Declarative MCP tools whose descriptors and handlers are wired automatically.
    @MacHooMCPToolBuilder
    var declarativeMCPTools: [MacHooDeclarativeMCPTool] { get }

}

public extension MacHooDeclarativePlugin {

    /// Defaults to an empty action table when the plugin handles no actions.
    var actionRoutes: [MacHooActionRoute] { [] }

    /// Defaults to an empty MCP tool table when the plugin exposes no MCP tools.
    var declarativeMCPTools: [MacHooDeclarativeMCPTool] { [] }

    /// Dispatches `action` to the first matching route in `actionRoutes`.
    ///
    /// - Parameters:
    ///   - action: Action payload sent by the host.
    ///   - context: Host context active for this plugin.
    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        guard let route = actionRoutes.first(where: { $0.actionID == action.actionID }) else { return }
        try await route.handler(action, context)

    }

    /// Dispatches an incoming `MCPToolInvocationEvent` to the matching `declarativeMCPTools` handler.
    ///
    /// - Parameters:
    ///   - event: Incoming correlated MCP invocation event.
    ///   - context: Active host context used to submit the result.
    ///
    /// - Returns: The `MCPToolResultPayload` produced by the matching tool, or an error payload when unknown.
    @discardableResult
    func dispatchDeclarativeMCPInvocation(
        _ event: MCPToolInvocationEvent,
        in context: any MacHooHostContext
    ) async throws -> MCPToolResultPayload {

        guard let tool = declarativeMCPTools.first(where: { $0.contribution.name == event.toolName }) else {

            let unknown = MCPToolResultPayload(
                pluginID: manifest.id,
                invocationID: event.invocationID,
                toolName: event.toolName,
                isError: true,
                contentText: "Unknown MCP tool '\(event.toolName)'."
            )
            try await context.capabilities.surfaces.submitMCPResult(unknown)
            return unknown

        }

        let result = try await tool.handler(event, context)
        try await context.capabilities.surfaces.submitMCPResult(result)
        return result

    }

}
