import Foundation
import MacHooUI

// MARK: - MacHooUI Error Bridge

extension MacHooViewNode {

    /// Returns every service permission required by this tree, including inactive branches.
    /// A separate presentation grant is required for the containing surface.
    public func bindingPermissions() throws(MacHooError) -> Set<PluginPermission> {

        let required: MacHooBindingRequirements
        do {

            required = try validatedBindingRequirements()

        } catch {

            throw .invalidWirePayload(reason: error.errorDescription ?? "Invalid host-resolved UI.")

        }
        var result: Set<PluginPermission> = []
        for domain in required.domains {

            guard let permission = PluginPermission(rawValue: domain.rawValue) else {

                throw .invalidWirePayload(reason: "No permission is defined for \(domain.rawValue).")

            }
            result.insert(permission)

        }
        if required.requiresMediaControl { result.insert(.mediaControl) }
        return result

    }

    /// Validates this declarative node tree and maps validation errors into `MacHooError`.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` if the tree violates `MacHooUIValidationLimits`.
    public func validate() throws(MacHooError) {

        // MacHooUI stays strictly dependency-free, so SDK callers cross the module boundary here
        // instead of dragging MacHooError down into the UI AST package.
        do {

            try validateTree()

        } catch let error {

            throw .invalidWirePayload(reason: error.errorDescription ?? "Invalid MacHooViewNode payload.")

        }

    }

}

// MARK: - Surface Kinds

/// Identifies the host presentation slot targeted by a declarative `MacHooViewNode` surface.
public enum MacHooSurfaceKind: String, CaseIterable, Sendable, Hashable, Codable {

    // WARNING: Raw strings are wire-serialized across IPC and stored inside ExtensionStoreListing manifests.

    /// Full expanded panel rendered inside the open notch or Dynamic Island.
    case expandedPanel

    /// Interactive widget card placed in the host Shelf or Tray, optionally accepting file drops.
    case shelfWidget

    /// Menu bar status item with an optional native popover rendered from `MacHooViewNode`.
    case menuBarExtra

    /// Status row or compact card displayed on the host Lock Screen surface.
    case lockScreenWidget

    /// Dynamic live-reloadable Settings section rendered inside the host Preferences window.
    case settingsForm

    /// Standalone floating glass popover surface.
    case floatingPopover

    /// Auto-dismissing compact system HUD pill (e.g. volume, Caps Lock, VPN status, copied toast).
    case hudToast

    /// Ambient compact wings flanking the hardware notch or Dynamic Island camera keepout.
    case compactWing

    /// Interactive toggle, slider, or quick-action tile placed inside the host Command Center grid.
    case commandCenterTile

    /// User-pinnable floating mini-widget / PiP surface supporting dragging, edge stashing, and size presets.
    case pinnedMiniWidget

}

// MARK: - Surface Upsert Payload

/// Carries the full declarative tree and slot metadata needed to publish or replace a host surface.
public struct SurfaceUpsertPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Plugin-scoped identifier uniquely naming this surface within its slot.
    public let surfaceID: String

    /// Host presentation slot where the surface is rendered.
    public let kind: MacHooSurfaceKind

    /// Human-readable surface heading between `1` and `128` characters.
    public let title: String

    /// Optional secondary caption displayed in the surface header.
    public let subtitle: String?

    /// Optional SF Symbol name associated with the surface.
    public let symbolName: String?

    /// Optional compact badge string displayed alongside the surface title.
    public let badgeText: String?

    /// Camera-cutout placement strategy applied when rendering in a Dynamic Island or notched display.
    public let cameraCutoutLayout: CameraCutoutLayout

    /// Optional preferred surface width in points within `40...1200`.
    public let preferredWidth: Double?

    /// Optional preferred surface height in points within `24...900`.
    public let preferredHeight: Double?

    /// Indicates whether the surface registers as a native file drag-and-drop destination.
    public let acceptsFileDrops: Bool

    /// Uniform Type Identifiers accepted when `acceptsFileDrops` is `true`.
    public let acceptedFileTypes: [String]

    /// Declarative root node rendered inside the surface.
    public let node: MacHooViewNode

    /// Arbitrary string metadata forwarded alongside the surface registration.
    public let metadata: [String: String]

    /// Optional interactive floating placement, resize-preset, edge-stash, and visual dialog-anchor policy.
    public let floatingPolicy: MacHooFloatingSurfacePolicy?

    /// Optional opt-in surface handoff policy claiming a built-in host surface domain while active.
    public let handoffPolicy: MacHooSurfaceHandoffPolicy?

    /// Declares optional button shortcuts for a focused expanded panel on supporting hosts.
    public let focusedKeys: MacHooFocusedKeys?

    // MARK: - Initialization

    /// Creates a wire payload to publish or live-update a declarative surface.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - surfaceID: Stable surface identifier scoped to the plugin.
    ///   - kind: Target host presentation slot.
    ///   - title: Surface display title.
    ///   - subtitle: Optional secondary subtitle. Defaults to `nil`.
    ///   - symbolName: Optional SF Symbol identifier. Defaults to `nil`.
    ///   - badgeText: Optional badge caption. Defaults to `nil`.
    ///   - cameraCutoutLayout: Layout policy relative to the camera cutout. Defaults to `.belowCamera`.
    ///   - preferredWidth: Optional preferred width in points. Defaults to `nil`.
    ///   - preferredHeight: Optional preferred height in points. Defaults to `nil`.
    ///   - acceptsFileDrops: Pass `true` to accept dropped files. Defaults to `false`.
    ///   - acceptedFileTypes: Accepted Uniform Type Identifiers. Defaults to `[]`.
    ///   - node: Root declarative UI node for the surface.
    ///   - metadata: Optional string key-value metadata. Defaults to `[:]`.
    ///   - floatingPolicy: Optional interactive floating placement and edge-stash policy. Defaults to `nil`.
    ///   - handoffPolicy: Optional built-in surface handoff claim. Defaults to `nil`.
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
        metadata: [String: String] = [:],
        floatingPolicy: MacHooFloatingSurfacePolicy? = nil,
        handoffPolicy: MacHooSurfaceHandoffPolicy? = nil
    ) {

        // Preserve references to the original initializer as well as direct calls with default arguments.
        self.init(
            pluginID: pluginID, surfaceID: surfaceID, kind: kind, title: title, subtitle: subtitle,
            symbolName: symbolName, badgeText: badgeText, cameraCutoutLayout: cameraCutoutLayout,
            preferredWidth: preferredWidth, preferredHeight: preferredHeight, acceptsFileDrops: acceptsFileDrops,
            acceptedFileTypes: acceptedFileTypes, node: node, metadata: metadata, floatingPolicy: floatingPolicy,
            handoffPolicy: handoffPolicy, focusedKeys: nil
        )

    }

    /// Creates a surface with an optional map from focused keys to existing buttons in `node`.
    ///
    /// Only `expandedPanel` accepts a non-`nil` map. Keep all actions available through their buttons
    /// because a host may ignore this field. Call `validate()` before publishing.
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
        metadata: [String: String] = [:],
        floatingPolicy: MacHooFloatingSurfacePolicy? = nil,
        handoffPolicy: MacHooSurfaceHandoffPolicy? = nil,
        focusedKeys: MacHooFocusedKeys?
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
        self.floatingPolicy     = floatingPolicy
        self.handoffPolicy      = handoffPolicy
        self.focusedKeys        = focusedKeys

    }

    // MARK: - Validation

    /// Validates identifiers, title bounds, dimensions, the declarative tree and any focused key targets.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` or `MacHooError.invalidManifest(reason:)` when validation fails.
    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(pluginID)

        let cleanID = surfaceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.count <= MacHooUIValidationLimits.maxIdentifierLength else {

            throw .invalidWirePayload(reason: "Surface surfaceID must be 1...\(MacHooUIValidationLimits.maxIdentifierLength) characters.")

        }
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 128 else {

            throw .invalidWirePayload(reason: "Surface title must be 1...128 characters.")

        }
        // Check !isFinite explicitly: in IEEE 754, NaN < 40 and NaN > 1200 are both false, so NaN
        // would glide straight into AppKit/CoreAnimation geometry and trigger CALayerInvalidGeometry.
        if let preferredWidth, (!preferredWidth.isFinite || preferredWidth < 40 || preferredWidth > 1_200) {

            throw .invalidWirePayload(reason: "Surface preferredWidth must be finite and within 40...1200.")

        }
        if let preferredHeight, (!preferredHeight.isFinite || preferredHeight < 24 || preferredHeight > 900) {

            throw .invalidWirePayload(reason: "Surface preferredHeight must be finite and within 24...900.")

        }
        if let focusedKeys {

            try focusedKeys.validate(for: kind, node: node)

        } else {

            try node.validate()

        }
        if let handoffPolicy {

            do {

                try handoffPolicy.validate()

            } catch let error {

                throw .invalidWirePayload(reason: error.errorDescription ?? "Invalid handoffPolicy.")

            }

        }

    }

}

// MARK: - Surface Patch Payload

extension SurfaceUpsertPayload {

    /// Revalidates declarations against the merged tree before a server or test double publishes the change.
    package func applying(_ patch: SurfacePatchPayload) throws -> Self {

        guard pluginID == patch.pluginID, surfaceID == patch.surfaceID, kind == patch.kind else {

            throw MacHooError.invalidWirePayload(reason: "A patch must address this exact surface.")

        }
        let updated = Self(
            pluginID: pluginID, surfaceID: surfaceID, kind: kind, title: title, subtitle: subtitle,
            symbolName: symbolName, badgeText: badgeText, cameraCutoutLayout: cameraCutoutLayout,
            preferredWidth: preferredWidth, preferredHeight: preferredHeight, acceptsFileDrops: acceptsFileDrops,
            acceptedFileTypes: acceptedFileTypes, node: try node.applying(patches: patch.patches),
            metadata: metadata, floatingPolicy: floatingPolicy, handoffPolicy: handoffPolicy, focusedKeys: focusedKeys
        )
        try updated.validate()
        return updated

    }

}

/// Carries an atomic batch of keyed node replacements targeting an already-published declarative surface.
public struct SurfacePatchPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Identifier of the active surface to patch.
    public let surfaceID: String

    /// Presentation slot of the active surface.
    public let kind: MacHooSurfaceKind

    /// Ordered batch of keyed node replacements applied atomically.
    public let patches: [MacHooNodePatch]

    // MARK: - Initialization

    /// Creates a partial surface patch payload.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - surfaceID: Identifier of the existing surface to update.
    ///   - kind: Presentation slot of the existing surface.
    ///   - patches: Non-empty batch of keyed node patches.
    public init(
        pluginID: String,
        surfaceID: String,
        kind: MacHooSurfaceKind,
        patches: [MacHooNodePatch]
    ) {

        self.pluginID  = pluginID
        self.surfaceID = surfaceID
        self.kind      = kind
        self.patches   = patches

    }

    // MARK: - Validation

    /// Validates plugin and surface identifiers, batch size, target uniqueness, and each replacement subtree.
    ///
    /// Target existence and post-merge tree depth/node ceilings are verified by the host when
    /// calling `MacHooViewNode.applying(patches:)` against the live surface tree.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` or `MacHooError.invalidManifest(reason:)` when validation fails.
    public func validate() throws(MacHooError) {

        try PluginManifest.validatePluginID(pluginID)

        let cleanID = surfaceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.count <= MacHooUIValidationLimits.maxIdentifierLength else {

            throw .invalidWirePayload(
                reason: "Surface surfaceID must be 1...\(MacHooUIValidationLimits.maxIdentifierLength) characters."
            )

        }

        guard !patches.isEmpty, patches.count <= MacHooUIValidationLimits.maxPatchesPerBatch else {

            throw .invalidWirePayload(
                reason: "Surface patch batch must contain 1...\(MacHooUIValidationLimits.maxPatchesPerBatch) entries."
            )

        }

        // Wire-boundary validation only checks per-patch structure and duplicate targets; we don't
        // have the live tree here, so target presence and merged depth limits happen in applying(patches:).
        var seenTargets = Set<String>()
        for patch in patches {

            do {

                try patch.validate()

            } catch let error {

                throw .invalidWirePayload(reason: error.errorDescription ?? "Invalid surface patch.")

            }

            guard seenTargets.insert(patch.targetNodeID).inserted else {

                throw .invalidWirePayload(reason: "Duplicate targetNodeID '\(patch.targetNodeID)' in surface patch.")

            }

        }

    }

}

// MARK: - Surface Dismiss Payload

/// Requests removal of a specific surface, all surfaces in one slot, or every surface owned by a plugin.
public struct SurfaceDismissPayload: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Identifier of a specific surface to dismiss, or `nil` to match all surfaces in `kind`.
    public let surfaceID: String?

    /// Presentation slot to dismiss, or `nil` to match surfaces across all slots.
    public let kind: MacHooSurfaceKind?

    // MARK: - Initialization

    /// Creates a surface dismissal payload.
    ///
    /// Leaving `surfaceID` and `kind` as `nil` dismisses every active surface owned by `pluginID`.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - surfaceID: Optional specific surface identifier to remove. Defaults to `nil`.
    ///   - kind: Optional presentation slot scope. Defaults to `nil`.
    public init(pluginID: String, surfaceID: String? = nil, kind: MacHooSurfaceKind? = nil) {

        self.pluginID  = pluginID
        self.surfaceID = surfaceID
        self.kind      = kind

    }

}
