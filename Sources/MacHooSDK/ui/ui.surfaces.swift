import Foundation

/// Host presentation slot targeted by a declarative `MacHooViewNode` surface.
public enum MacHooSurfaceKind: String, CaseIterable, Sendable, Hashable, Codable {

    /// Full expanded panel rendered inside the open notch or Dynamic Island.
    case expandedPanel

    /// Interactive widget card placed in the host Shelf/Tray (optionally accepting file drops).
    case shelfWidget

    /// Menu bar status item with optional native popover rendered from `MacHooViewNode`.
    case menuBarExtra

    /// Status row or compact card displayed on the host Lock Screen surface.
    case lockScreenWidget

    /// Dynamic live-reloadable Settings section rendered inside the host Preferences window.
    case settingsForm

    /// Standalone floating glass popover surface.
    case floatingPopover

}

/// Wire payload publishing or live-updating a declarative `MacHooUI` surface in the host.
public struct SurfaceUpsertPayload: Sendable, Hashable, Codable {

    public let pluginID: String
    public let surfaceID: String
    public let kind: MacHooSurfaceKind
    public let title: String
    public let subtitle: String?
    public let symbolName: String?
    public let badgeText: String?
    public let cameraCutoutLayout: CameraCutoutLayout
    public let preferredWidth: Double?
    public let preferredHeight: Double?
    public let acceptsFileDrops: Bool
    public let acceptedFileTypes: [String]
    public let node: MacHooViewNode
    public let metadata: [String: String]

    public init(
        pluginID: String,
        surfaceID: String,
        kind: MacHooSurfaceKind,
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        badgeText: String? = nil,
        cameraCutoutLayout: CameraCutoutLayout = .belowCamera,
        preferredWidth: Double? = nil,
        preferredHeight: Double? = nil,
        acceptsFileDrops: Bool = false,
        acceptedFileTypes: [String] = [],
        node: MacHooViewNode,
        metadata: [String: String] = [:]
    ) {

        self.pluginID           = pluginID
        self.surfaceID          = surfaceID
        self.kind               = kind
        self.title              = title
        self.subtitle           = subtitle
        self.symbolName         = symbolName
        self.badgeText          = badgeText
        self.cameraCutoutLayout = cameraCutoutLayout
        self.preferredWidth     = preferredWidth
        self.preferredHeight    = preferredHeight
        self.acceptsFileDrops   = acceptsFileDrops
        self.acceptedFileTypes  = acceptedFileTypes
        self.node               = node
        self.metadata           = metadata

    }

    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(pluginID)

        let cleanID = surfaceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.count <= MacHooUIValidationLimits.maxIdentifierLength else {

            throw .invalidWirePayload(reason: "Surface surfaceID must be 1...\(MacHooUIValidationLimits.maxIdentifierLength) characters.")

        }
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 128 else {

            throw .invalidWirePayload(reason: "Surface title must be 1...128 characters.")

        }
        if let preferredWidth, (!preferredWidth.isFinite || preferredWidth < 40 || preferredWidth > 1_200) {

            throw .invalidWirePayload(reason: "Surface preferredWidth must be finite and within 40...1200.")

        }
        if let preferredHeight, (!preferredHeight.isFinite || preferredHeight < 24 || preferredHeight > 900) {

            throw .invalidWirePayload(reason: "Surface preferredHeight must be finite and within 24...900.")

        }
        try node.validate()

    }

}

/// Wire payload removing one or all declarative surfaces owned by a plugin.
public struct SurfaceDismissPayload: Sendable, Hashable, Codable {

    public let pluginID: String
    public let surfaceID: String?
    public let kind: MacHooSurfaceKind?

    public init(pluginID: String, surfaceID: String? = nil, kind: MacHooSurfaceKind? = nil) {

        self.pluginID  = pluginID
        self.surfaceID = surfaceID
        self.kind      = kind

    }

}
