import Foundation

/// Validation bounds for plugin surface and automation contributions.
public enum MacHooContributionLimits {

    public static let maxLauncherItems   = 32
    public static let maxActionRingItems = 16
    public static let maxMCPTools        = 16
    public static let maxSchemaBytes     = 16_384

}

/// Searchable command item contributed by an extension to the host Launcher.
public struct LauncherItemContribution: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let title: String
    public let subtitle: String?
    public let keywords: [String]
    public let symbolName: String
    public let badgeText: String?
    public let actionID: String
    public let category: PluginCategory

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

/// Radial wedge item contributed by an extension to the host Action Ring.
public struct ActionRingItemContribution: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let title: String
    public let symbolName: String
    public let accentHex: String?
    public let actionID: String
    public let priority: Int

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

/// Model Context Protocol (MCP) tool exposed safely by an out-of-process extension.
public struct MCPToolContribution: Sendable, Hashable, Codable, Identifiable {

    public let name: String
    public let title: String
    public let description: String
    public let inputSchemaJSON: String
    public let requiresConfirmation: Bool

    public var id: String { name }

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

/// Atomic contribution sync payload replacing a plugin's Launcher, Action Ring, and MCP registrations.
public struct ContributionSyncPayload: Sendable, Hashable, Codable {

    public let pluginID: String
    public let launcherItems: [LauncherItemContribution]
    public let actionRingItems: [ActionRingItemContribution]
    public let mcpTools: [MCPToolContribution]

    public init(
        pluginID: String,
        launcherItems: [LauncherItemContribution] = [],
        actionRingItems: [ActionRingItemContribution] = [],
        mcpTools: [MCPToolContribution] = []
    ) {

        self.pluginID        = pluginID
        self.launcherItems   = launcherItems
        self.actionRingItems = actionRingItems
        self.mcpTools        = mcpTools

    }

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

    private static func isValidToolName(_ name: String) -> Bool {

        guard !name.isEmpty, name.count <= 64 else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 97 && v <= 122) || (v >= 65 && v <= 90) || (v >= 48 && v <= 57)
                || v == 95 || v == 45 || v == 46
        }

    }

}

/// Host event delivered when the user drops files onto a plugin's Shelf widget or DropZone.
public struct ShelfFileDropEvent: Sendable, Hashable, Codable {

    public let surfaceID: String
    public let dropZoneID: String
    public let dropToken: String
    public let filePaths: [String]

    public init(surfaceID: String, dropZoneID: String, dropToken: String, filePaths: [String]) {

        self.surfaceID  = surfaceID
        self.dropZoneID = dropZoneID
        self.dropToken  = dropToken
        self.filePaths  = filePaths

    }

}

/// Host event delivered when an external deep link targets this plugin (`<scheme>://ext/<plugin-id>/<path>`).
public struct URLRouteEvent: Sendable, Hashable, Codable {

    public let pluginID: String
    public let path: String
    public let queryItems: [String: String]

    public init(pluginID: String, path: String, queryItems: [String: String] = [:]) {

        self.pluginID   = pluginID
        self.path       = path
        self.queryItems = queryItems

    }

}

/// Host event delivered when an authorized MCP client invokes one of the plugin's registered tools.
public struct MCPToolInvocationEvent: Sendable, Hashable, Codable {

    public let invocationID: String
    public let toolName: String
    public let argumentsJSON: String

    public init(invocationID: String, toolName: String, argumentsJSON: String = "{}") {

        self.invocationID  = invocationID
        self.toolName      = toolName
        self.argumentsJSON = argumentsJSON

    }

}

/// Wire payload returning a plugin's result for a specific `MCPToolInvocationEvent`.
public struct MCPToolResultPayload: Sendable, Hashable, Codable {

    public let pluginID: String
    public let invocationID: String
    public let toolName: String
    public let isError: Bool
    public let contentText: String
    public let structuredJSON: String?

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

    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(pluginID)
        guard !invocationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {

            throw .invalidWirePayload(reason: "MCP result requires non-empty invocationID and toolName.")

        }
        guard contentText.count <= 65_536 else {

            throw .invalidWirePayload(reason: "MCP result contentText exceeded 64 KiB.")

        }

    }

}
