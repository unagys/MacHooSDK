import Foundation

// MARK: - Contribution Limits

/// Defines per-plugin quota and schema size bounds enforced on host automation and surface contributions.
public enum MacHooContributionLimits {

    /// Maximum searchable Launcher commands a single plugin may register (`32`).
    public static let maxLauncherItems   = 32

    /// Maximum Action Ring wedges a single plugin may register (`16`).
    public static let maxActionRingItems = 16

    /// Maximum Model Context Protocol (MCP) tools a single plugin may expose (`16`).
    public static let maxMCPTools        = 16

    /// Maximum UTF-8 byte length permitted for an MCP tool's `inputSchemaJSON` (`16 KiB`).
    public static let maxSchemaBytes     = 16_384

    /// Maximum Notch Drag-to-Action handlers a single plugin may register (`16`).
    public static let maxDropActions     = 16

    /// Maximum typed inter-extension intents a single plugin may expose (`16`).
    public static let maxExtensionIntents = 16

    /// Maximum dynamic Launcher results a plugin may return per live query (`24`).
    public static let maxDynamicLauncherResults = 24

}

// MARK: - Contribution Descriptors

/// Describes a searchable command entry contributed by an extension to the host Launcher.
public struct LauncherItemContribution: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Plugin-scoped unique identifier for the command item.
    public let id: String

    /// Primary command title indexed by Launcher search.
    public let title: String

    /// Optional secondary description shown beneath `title`.
    public let subtitle: String?

    /// Additional search keywords matched against user queries.
    public let keywords: [String]

    /// SF Symbol name displayed beside the command.
    public let symbolName: String

    /// Optional trailing badge caption.
    public let badgeText: String?

    /// Action identifier dispatched to the plugin when the user executes this command.
    public let actionID: String

    /// Category used to group the command inside the Launcher.
    public let category: PluginCategory

    // MARK: - Initialization

    /// Creates a Launcher command contribution.
    ///
    /// - Parameters:
    ///   - id: Unique command identifier within the plugin.
    ///   - title: Primary searchable title.
    ///   - subtitle: Optional secondary line. Defaults to `nil`.
    ///   - keywords: Extra search terms. Defaults to `[]`.
    ///   - symbolName: SF Symbol name. Defaults to `"command"`.
    ///   - badgeText: Optional badge caption. Defaults to `nil`.
    ///   - actionID: Action identifier routed back on invocation.
    ///   - category: Launcher grouping category. Defaults to `.utilities`.
    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        keywords: [String] = [],
        symbolName: String = "command",
        badgeText: String? = nil,
        actionID: String,
        category: PluginCategory = .utilities
    ) {

        self.id         = id
        self.title      = title
        self.subtitle   = subtitle
        self.keywords   = keywords
        self.symbolName = symbolName
        self.badgeText  = badgeText
        self.actionID   = actionID
        self.category   = category

    }

}

/// Describes a radial wedge item contributed by an extension to the host Action Ring.
public struct ActionRingItemContribution: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Plugin-scoped unique identifier for the ring item.
    public let id: String

    /// Short display label rendered for the wedge.
    public let title: String

    /// SF Symbol name rendered inside the wedge.
    public let symbolName: String

    /// Optional 6- or 8-digit hex accent tint for the wedge.
    public let accentHex: String?

    /// Action identifier dispatched to the plugin when selected.
    public let actionID: String

    /// Relative ordering priority used by the host when arranging wedges.
    public let priority: Int

    // MARK: - Initialization

    /// Creates an Action Ring wedge contribution.
    ///
    /// - Parameters:
    ///   - id: Unique wedge identifier within the plugin.
    ///   - title: Display label for the wedge.
    ///   - symbolName: SF Symbol name displayed in the wedge.
    ///   - accentHex: Optional hex tint string. Defaults to `nil`.
    ///   - actionID: Action identifier routed back on selection.
    ///   - priority: Ordering priority hint. Defaults to `50`.
    public init(
        id: String,
        title: String,
        symbolName: String,
        accentHex: String? = nil,
        actionID: String,
        priority: Int = 50
    ) {

        self.id         = id
        self.title      = title
        self.symbolName = symbolName
        self.accentHex  = accentHex
        self.actionID   = actionID
        self.priority   = priority

    }

}

/// Describes a Model Context Protocol (MCP) tool exposed safely by an out-of-process extension.
public struct MCPToolContribution: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Stable MCP tool name matching `[A-Za-z0-9_.-]{1,64}`.
    public let name: String

    /// Human-readable display title shown in tool lists and confirmation prompts.
    public let title: String

    /// Functional description surfaced to MCP clients and models.
    public let description: String

    /// JSON Schema string describing the tool's object parameters (`"type": "object"`).
    public let inputSchemaJSON: String

    /// Indicates whether the host must prompt the user before invoking the tool.
    public let requiresConfirmation: Bool

    /// Returns `name` as the stable `Identifiable` key.
    public var id: String { name }

    // MARK: - Initialization

    /// Creates an MCP tool contribution.
    ///
    /// - Parameters:
    ///   - name: Unique ASCII tool name within the plugin.
    ///   - title: Human-readable display title.
    ///   - description: Description of the tool's behavior and parameters.
    ///   - inputSchemaJSON: JSON Schema object string. Defaults to `{"type":"object","properties":{}}`.
    ///   - requiresConfirmation: Pass `true` to require explicit user confirmation before execution. Defaults to `false`.
    public init(
        name: String,
        title: String,
        description: String,
        inputSchemaJSON: String = "{\"type\":\"object\",\"properties\":{}}",
        requiresConfirmation: Bool = false
    ) {

        self.name                 = name
        self.title                = title
        self.description          = description
        self.inputSchemaJSON      = inputSchemaJSON
        self.requiresConfirmation = requiresConfirmation

    }

}

/// Describes a contextual drag-to-action handler offered when the user drops files onto the notch or island.
public struct NotchDropActionContribution: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Plugin-scoped unique identifier for this drop action.
    public let id: String

    /// Concise display title shown in the drop action pill (for example `"Compress Image"`).
    public let title: String

    /// SF Symbol name displayed beside `title`.
    public let symbolName: String

    /// Uniform Type Identifiers matched by the host before presenting this action.
    public let acceptedUTTypes: [String]

    /// Action identifier routed back to the plugin with a host-scoped `dropToken`.
    public let actionID: String

    /// Optional 6- or 8-digit hex accent tint applied to the drop action pill.
    public let accentHex: String?

    // MARK: - Initialization

    /// Creates a Notch Drag-to-Action contribution.
    ///
    /// - Parameters:
    ///   - id: Plugin-scoped drop action identifier.
    ///   - title: Concise user-facing title.
    ///   - symbolName: SF Symbol name; defaults to `"tray.and.arrow.down"`.
    ///   - acceptedUTTypes: Non-empty Uniform Type Identifiers matched against dropped files.
    ///   - actionID: Action identifier echoed when selected.
    ///   - accentHex: Optional hex tint string; defaults to `nil`.
    public init(
        id: String,
        title: String,
        symbolName: String = "tray.and.arrow.down",
        acceptedUTTypes: [String],
        actionID: String,
        accentHex: String? = nil
    ) {

        self.id              = id
        self.title           = title
        self.symbolName      = symbolName
        self.acceptedUTTypes = acceptedUTTypes
        self.actionID        = actionID
        self.accentHex       = accentHex

    }

}

/// Describes a typed intent exposed to peer extensions and optionally projected into Apple App Intents.
public struct ExtensionIntentContribution: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Plugin-scoped intent identifier matching `[A-Za-z0-9_.-]{1,64}`.
    public let id: String

    /// Human-readable intent title surfaced in Shortcuts and inter-extension pickers.
    public let title: String

    /// Short description of the intent's transformation or action.
    public let summary: String

    /// JSON Schema object string describing accepted input parameters.
    public let inputSchemaJSON: String

    /// Indicates whether the host may project this intent into Apple Shortcuts / App Intents.
    public let exposeAsAppIntent: Bool

    // MARK: - Initialization

    /// Creates an inter-extension intent contribution.
    ///
    /// - Parameters:
    ///   - id: Stable intent identifier.
    ///   - title: Display title.
    ///   - summary: Concise description.
    ///   - inputSchemaJSON: Object JSON Schema string; defaults to an empty object schema.
    ///   - exposeAsAppIntent: Pass `true` to allow host App Intent projection.
    public init(
        id: String,
        title: String,
        summary: String,
        inputSchemaJSON: String = #"{"type":"object","properties":{}}"#,
        exposeAsAppIntent: Bool = false
    ) {

        self.id                = id
        self.title             = title
        self.summary           = summary
        self.inputSchemaJSON   = inputSchemaJSON
        self.exposeAsAppIntent = exposeAsAppIntent

    }

}

// MARK: - Contribution Sync Payload

/// Carries an atomic snapshot replacing a plugin's Launcher, Action Ring, MCP tool, Drop Action, and Intent registrations.
///
/// Full-snapshot replacement guarantees crashed or restarted extensions never strand stale commands
/// or phantom tools inside the host registry.
public struct ContributionSyncPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the contributing plugin.
    public let pluginID: String

    /// Complete set of Launcher items currently registered by the plugin.
    public let launcherItems: [LauncherItemContribution]

    /// Complete set of Action Ring wedges currently registered by the plugin.
    public let actionRingItems: [ActionRingItemContribution]

    /// Complete set of MCP tools currently exposed by the plugin.
    public let mcpTools: [MCPToolContribution]

    /// Optional Notch Drag-to-Action handlers registered by the plugin.
    public let notchDropActions: [NotchDropActionContribution]?

    /// Optional inter-extension intents registered by the plugin.
    public let extensionIntents: [ExtensionIntentContribution]?

    /// Indicates whether this plugin handles dynamic live Launcher search queries (`onLauncherQuery`).
    public let supportsLiveLauncherQuery: Bool?

    // MARK: - Initialization

    /// Creates an atomic contribution synchronization payload.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - launcherItems: Launcher items to register. Defaults to `[]`.
    ///   - actionRingItems: Action Ring wedges to register. Defaults to `[]`.
    ///   - mcpTools: MCP tools to expose. Defaults to `[]`.
    ///   - notchDropActions: Optional Notch Drag-to-Action handlers. Defaults to `nil`.
    ///   - extensionIntents: Optional inter-extension intents. Defaults to `nil`.
    ///   - supportsLiveLauncherQuery: Pass `true` to receive live `LauncherQueryEvent` broadcasts.
    public init(
        pluginID: String,
        launcherItems: [LauncherItemContribution] = [],
        actionRingItems: [ActionRingItemContribution] = [],
        mcpTools: [MCPToolContribution] = [],
        notchDropActions: [NotchDropActionContribution]? = nil,
        extensionIntents: [ExtensionIntentContribution]? = nil,
        supportsLiveLauncherQuery: Bool? = nil
    ) {

        self.pluginID                  = pluginID
        self.launcherItems             = launcherItems
        self.actionRingItems           = actionRingItems
        self.mcpTools                  = mcpTools
        self.notchDropActions          = notchDropActions
        self.extensionIntents          = extensionIntents
        self.supportsLiveLauncherQuery = supportsLiveLauncherQuery

    }

    // MARK: - Validation

    /// Validates quotas, required fields, identifier uniqueness, MCP tool names, and JSON Schema structure.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` or `MacHooError.invalidManifest(reason:)` when any
    ///   quota, uniqueness, naming, or JSON Schema invariant is violated.
    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(pluginID)

        guard launcherItems.count <= MacHooContributionLimits.maxLauncherItems else {

            throw .invalidWirePayload(
                reason: "Launcher items exceeded limit of \(MacHooContributionLimits.maxLauncherItems)."
            )

        }
        guard actionRingItems.count <= MacHooContributionLimits.maxActionRingItems else {

            throw .invalidWirePayload(
                reason: "Action Ring items exceeded limit of \(MacHooContributionLimits.maxActionRingItems)."
            )

        }
        guard mcpTools.count <= MacHooContributionLimits.maxMCPTools else {

            throw .invalidWirePayload(
                reason: "MCP tools exceeded limit of \(MacHooContributionLimits.maxMCPTools)."
            )

        }

        var launcherIDs = Set<String>()
        for item in launcherItems {

            guard !item.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.actionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {

                throw .invalidWirePayload(reason: "Launcher item requires non-empty id, title, and actionID.")

            }
            guard launcherIDs.insert(item.id).inserted else {

                throw .invalidWirePayload(reason: "Duplicate launcher item id '\(item.id)'.")

            }

        }

        var ringIDs = Set<String>()
        for item in actionRingItems {

            guard !item.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.actionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {

                throw .invalidWirePayload(reason: "Action Ring item requires non-empty id, title, and actionID.")

            }
            guard ringIDs.insert(item.id).inserted else {

                throw .invalidWirePayload(reason: "Duplicate action ring item id '\(item.id)'.")

            }

        }

        var toolNames = Set<String>()
        for tool in mcpTools {

            guard Self.isValidToolName(tool.name) else {

                throw .invalidWirePayload(reason: "Invalid MCP tool name '\(tool.name)'.")

            }
            guard !tool.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !tool.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {

                throw .invalidWirePayload(reason: "MCP tool '\(tool.name)' requires non-empty title and description.")

            }
            guard toolNames.insert(tool.name).inserted else {

                throw .invalidWirePayload(reason: "Duplicate MCP tool name '\(tool.name)'.")

            }
            // SAFETY: Enforce the 16 KiB UTF-8 cap *before* calling JSONSerialization so a hostile
            // extension cannot feed a multi-megabyte deeply nested schema bomb into the host parser.
            guard let data = tool.inputSchemaJSON.data(using: .utf8),
                  data.count <= MacHooContributionLimits.maxSchemaBytes,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["type"] as? String == "object"
            else {

                throw .invalidWirePayload(
                    reason: "MCP tool '\(tool.name)' inputSchemaJSON must be a JSON object with \"type\": \"object\"."
                )

            }

        }

    }

    // MARK: - Private Helpers

    private static func isValidToolName(_ name: String) -> Bool {

        // Raw ASCII scalar whitelist ([A-Za-z0-9_.-]) blocks whitespace, control chars, and Unicode
        // confusables that trip up JSON-RPC clients and MCP tool dispatch tables.
        guard !name.isEmpty, name.count <= 64 else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 97 && v <= 122) || (v >= 65 && v <= 90) || (v >= 48 && v <= 57)
                || v == 95 || v == 45 || v == 46
        }

    }

}

// MARK: - Host Interaction Events

/// Delivers file paths dropped by the user onto a plugin's Shelf widget or `.dropZone` node.
public struct ShelfFileDropEvent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Identifier of the surface receiving the drop gesture.
    public let surfaceID: String

    /// Identifier of the targeted drop zone node.
    public let dropZoneID: String

    /// Host-issued capability token proving these paths were explicitly leased for this drop gesture.
    public let dropToken: String

    /// Absolute filesystem paths dropped by the user.
    public let filePaths: [String]

    // MARK: - Initialization

    /// Creates a shelf file-drop event.
    ///
    /// - Parameters:
    ///   - surfaceID: Receiving surface identifier.
    ///   - dropZoneID: Targeted drop zone identifier.
    ///   - dropToken: Host-generated lease token for the dropped paths.
    ///   - filePaths: Dropped absolute file paths.
    public init(surfaceID: String, dropZoneID: String, dropToken: String, filePaths: [String]) {

        self.surfaceID  = surfaceID
        self.dropZoneID = dropZoneID
        self.dropToken  = dropToken
        self.filePaths  = filePaths

    }

}

/// Delivers an external deep link routed to a plugin (`<scheme>://ext/<plugin-id>/<path>`).
public struct URLRouteEvent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the target plugin.
    public let pluginID: String

    /// Route path segment following `<plugin-id>`.
    public let path: String

    /// Decoded query parameters extracted from the incoming URL.
    public let queryItems: [String: String]

    // MARK: - Initialization

    /// Creates a URL deep-link route event.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the target plugin.
    ///   - path: Subpath routed to the plugin.
    ///   - queryItems: Key-value query parameters. Defaults to `[:]`.
    public init(pluginID: String, path: String, queryItems: [String: String] = [:]) {

        self.pluginID   = pluginID
        self.path       = path
        self.queryItems = queryItems

    }

}

/// Delivers a request from an authorized MCP client invoking one of the plugin's registered tools.
public struct MCPToolInvocationEvent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Correlation identifier echoed back in `MCPToolResultPayload`.
    public let invocationID: String

    /// Name of the registered MCP tool being invoked.
    public let toolName: String

    /// JSON object string containing caller-supplied tool arguments.
    public let argumentsJSON: String

    // MARK: - Initialization

    /// Creates an MCP tool invocation event.
    ///
    /// - Parameters:
    ///   - invocationID: Unique correlation ID for matching the tool's response.
    ///   - toolName: Name of the target registered tool.
    ///   - argumentsJSON: Serialized JSON arguments object. Defaults to `"{}"`.
    public init(invocationID: String, toolName: String, argumentsJSON: String = "{}") {

        self.invocationID  = invocationID
        self.toolName      = toolName
        self.argumentsJSON = argumentsJSON

    }

}

// MARK: - Tool Result Payload

/// Carries a plugin's response for a specific `MCPToolInvocationEvent`.
public struct MCPToolResultPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the responding plugin.
    public let pluginID: String

    /// Correlation identifier matching the originating `MCPToolInvocationEvent`.
    public let invocationID: String

    /// Name of the invoked MCP tool.
    public let toolName: String

    /// Indicates whether the tool execution failed (`true`) or succeeded (`false`).
    public let isError: Bool

    /// Plain-text response content returned to the MCP client.
    public let contentText: String

    /// Optional serialized JSON payload accompanying `contentText` for structured clients.
    public let structuredJSON: String?

    // MARK: - Initialization

    /// Creates an MCP tool result payload.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the responding plugin.
    ///   - invocationID: Correlation identifier from the triggering invocation event.
    ///   - toolName: Name of the executed tool.
    ///   - isError: Pass `true` when returning a tool execution error. Defaults to `false`.
    ///   - contentText: Human- or model-readable response text.
    ///   - structuredJSON: Optional structured JSON output string. Defaults to `nil`.
    public init(
        pluginID: String,
        invocationID: String,
        toolName: String,
        isError: Bool = false,
        contentText: String,
        structuredJSON: String? = nil
    ) {

        self.pluginID       = pluginID
        self.invocationID   = invocationID
        self.toolName       = toolName
        self.isError        = isError
        self.contentText    = contentText
        self.structuredJSON = structuredJSON

    }

    // MARK: - Validation

    /// Validates plugin, invocation, and tool identifiers along with response text length.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` or `MacHooError.invalidManifest(reason:)` when validation fails.
    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(pluginID)
        guard !invocationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {

            throw .invalidWirePayload(reason: "MCP result requires non-empty invocationID and toolName.")

        }
        // FIXME: String.count counts extended grapheme clusters, not UTF-8 bytes—65,536 multi-byte
        // emoji blow past 64 KiB on the wire, so upstream IPC framing remains the actual hard byte cap.
        guard contentText.count <= 65_536 else {

            throw .invalidWirePayload(reason: "MCP result contentText exceeded 64 KiB.")

        }

    }

}

// MARK: - Dynamic Live Launcher Query Payloads

/// Delivers a debounced live Launcher search query from the host to plugins supporting dynamic search.
public struct LauncherQueryEvent: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Correlation identifier echoed in `LauncherQueryResultPayload`.
    public let queryID: String

    /// User-entered search text (capped at `256` characters).
    public let query: String

    /// Maximum result rows the host will render from this plugin (`1...24`).
    public let limit: Int

    // MARK: - Initialization

    /// Creates a live Launcher search query event.
    ///
    /// - Parameters:
    ///   - queryID: Correlation identifier for matching asynchronous results.
    ///   - query: User search text.
    ///   - limit: Maximum number of results requested; defaults to `12`.
    public init(queryID: String = UUID().uuidString, query: String, limit: Int = 12) {

        self.queryID = queryID
        self.query   = query
        self.limit   = max(1, min(MacHooContributionLimits.maxDynamicLauncherResults, limit))

    }

}

/// Describes a single dynamic search result returned for a live Launcher query, with an optional native preview pane.
public struct LauncherDynamicResult: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Stable result identifier within the response.
    public let id: String

    /// Primary row title.
    public let title: String

    /// Optional secondary subtitle.
    public let subtitle: String?

    /// SF Symbol name shown beside the row.
    public let symbolName: String

    /// Optional trailing badge text.
    public let badgeText: String?

    /// Action identifier dispatched if the user executes this result.
    public let actionID: String

    /// Relevance score hint used by the host to rank results across extensions (`0` by default).
    public let score: Double

    /// Optional parameters forwarded alongside `actionID`.
    public let parameters: [String: String]

    /// Optional declarative `MacHooViewNode` rendered in the Launcher's live preview pane.
    public let previewNode: MacHooViewNode?

    // MARK: - Initialization

    /// Creates a dynamic Launcher result row.
    ///
    /// - Parameters:
    ///   - id: Result row identifier.
    ///   - title: Primary display title.
    ///   - subtitle: Optional secondary caption.
    ///   - symbolName: SF Symbol name; defaults to `"magnifyingglass"`.
    ///   - badgeText: Optional trailing badge.
    ///   - actionID: Action identifier dispatched on selection.
    ///   - score: Optional ranking score hint; defaults to `0`.
    ///   - parameters: Optional action parameters; defaults to `[:]`.
    ///   - previewNode: Optional declarative preview subtree.
    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String = "magnifyingglass",
        badgeText: String? = nil,
        actionID: String,
        score: Double = 0,
        parameters: [String: String] = [:],
        previewNode: MacHooViewNode? = nil
    ) {

        self.id          = id
        self.title       = title
        self.subtitle    = subtitle
        self.symbolName  = symbolName
        self.badgeText   = badgeText
        self.actionID    = actionID
        self.score       = score.isFinite ? score : 0
        self.parameters  = parameters
        self.previewNode = previewNode

    }

    private enum CodingKeys: String, CodingKey {

        case id, title, subtitle, symbolName, badgeText, actionID, score, parameters, previewNode

    }

    /// Decodes a dynamic Launcher result, defaulting `score` to `0` when omitted by older peers.
    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id          = try c.decode(String.self, forKey: .id)
        self.title       = try c.decode(String.self, forKey: .title)
        self.subtitle    = try c.decodeIfPresent(String.self, forKey: .subtitle)
        self.symbolName  = try c.decodeIfPresent(String.self, forKey: .symbolName) ?? "magnifyingglass"
        self.badgeText   = try c.decodeIfPresent(String.self, forKey: .badgeText)
        self.actionID    = try c.decode(String.self, forKey: .actionID)
        let rawScore     = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
        self.score       = rawScore.isFinite ? rawScore : 0
        self.parameters  = try c.decodeIfPresent([String: String].self, forKey: .parameters) ?? [:]
        self.previewNode = try c.decodeIfPresent(MacHooViewNode.self, forKey: .previewNode)

    }

}

/// Carries dynamic Launcher search results returned by a plugin for a specific `LauncherQueryEvent`.
public struct LauncherQueryResultPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the responding plugin.
    public let pluginID: String

    /// Correlation identifier matching `LauncherQueryEvent.queryID`.
    public let queryID: String

    /// Ordered dynamic results capped at `MacHooContributionLimits.maxDynamicLauncherResults`.
    public let results: [LauncherDynamicResult]

    // MARK: - Initialization

    /// Creates a dynamic Launcher query result payload.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS plugin identifier.
    ///   - queryID: Correlated query identifier.
    ///   - results: Ordered dynamic results.
    public init(pluginID: String, queryID: String, results: [LauncherDynamicResult]) {

        self.pluginID = pluginID
        self.queryID  = queryID
        self.results  = results

    }

    /// Validates identifiers, result count bounds, and any attached `previewNode` trees.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` or `MacHooError.invalidManifest(reason:)` on violation.
    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(pluginID)
        guard !queryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {

            throw .invalidWirePayload(reason: "Launcher query result requires non-empty queryID.")

        }
        guard results.count <= MacHooContributionLimits.maxDynamicLauncherResults else {

            throw .invalidWirePayload(
                reason: "Launcher dynamic results exceeded limit of \(MacHooContributionLimits.maxDynamicLauncherResults)."
            )

        }
        for row in results {

            guard !row.id.isEmpty, !row.title.isEmpty, !row.actionID.isEmpty else {

                throw .invalidWirePayload(reason: "Launcher dynamic result requires non-empty id, title, and actionID.")

            }
            if let preview = row.previewNode {

                try preview.validate()

            }

        }

    }

}
