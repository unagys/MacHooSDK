import Darwin
import Foundation
import Observation
import MacHooSDK

// MARK: - Inspector Limits

/// Defines fixed memory and retention ceilings enforced across simulator inspector telemetry.
public enum SimulatorInspectorLimits {

    /// Maximum redacted event records retained in the rolling inspector timeline.
    public static let maxEvents = 200

    /// Maximum redacted error records retained in the inspector error log.
    public static let maxErrors = 100

    /// Maximum monotonic timestamps retained per rate-tracking bucket.
    public static let maxRateSamples = 512

    /// Maximum historical plugin session records retained alongside live connections.
    public static let maxSessionRecords = 32

    /// Maximum distinct observed capability action names retained per plugin session.
    public static let maxObservedActionsPerPlugin = 64

    /// Maximum character length permitted for a sanitized error diagnostic message.
    public static let maxErrorMessageLength = 160

    /// Sliding window length in seconds used to calculate observed throughput rates.
    public static let rateWindowSeconds: Double = 10.0

    /// Default sampling interval in seconds for simulator process resource checks while open.
    public static let resourceSampleIntervalSeconds: Double = 2.0

    /// Coarse Low Power Mode sampling interval in seconds while inspector is open.
    public static let lowPowerSampleIntervalSeconds: Double = 5.0

}

// MARK: - Bounded Ring Buffer

/// Stores up to `capacity` elements in O(1) amortized append time without linear head removals.
public struct SimulatorRingBuffer<Element: Sendable>: Sendable {

    // MARK: - Properties

    /// Hard upper bound on stored elements.
    public let capacity: Int

    /// Total number of older entries evicted after reaching `capacity`.
    public private(set) var droppedCount: UInt64 = 0

    private var storage: [Element?]
    private var head: Int = 0
    private var storedCount: Int = 0

    /// Current number of elements retained in the buffer.
    public var count: Int { storedCount }

    /// Indicates whether the buffer currently holds zero elements.
    public var isEmpty: Bool { storedCount == 0 }

    /// Returns retained elements ordered oldest-to-newest.
    public var elements: [Element] {

        guard storedCount > 0 else { return [] }
        var result: [Element] = []
        result.reserveCapacity(storedCount)
        for offset in 0..<storedCount {

            let index = (head + offset) % capacity
            if let value = storage[index] {

                result.append(value)

            }

        }
        return result

    }

    /// Returns retained elements ordered newest-to-oldest for inspector timeline rendering.
    public var newestFirst: [Element] {

        guard storedCount > 0 else { return [] }
        var result: [Element] = []
        result.reserveCapacity(storedCount)
        for offset in stride(from: storedCount - 1, through: 0, by: -1) {

            let index = (head + offset) % capacity
            if let value = storage[index] {

                result.append(value)

            }

        }
        return result

    }

    // MARK: - Initialization

    /// Creates a bounded ring buffer with at least one slot.
    ///
    /// - Parameter capacity: Maximum retained entries (`>= 1`).
    public init(capacity: Int) {

        let clamped  = max(1, capacity)
        self.capacity = clamped
        self.storage  = Array(repeating: nil, count: clamped)

    }

    // MARK: - Mutation

    /// Appends `element`, overwriting the oldest retained item if the buffer is at `capacity`.
    ///
    /// - Parameter element: Entry to append.
    public mutating func append(_ element: Element) {

        if storedCount < capacity {

            let tail = (head + storedCount) % capacity
            storage[tail] = element
            storedCount += 1

        } else {

            storage[head] = element
            head = (head + 1) % capacity
            droppedCount &+= 1

        }

    }

    /// Clears all retained elements and resets `droppedCount`.
    public mutating func removeAll() {

        storage      = Array(repeating: nil, count: capacity)
        head         = 0
        storedCount  = 0
        droppedCount = 0

    }

}

// MARK: - Explicit Field Availability

/// Represents an inspector field whose value is either reliably measured or explicitly unavailable.
///
/// Using an explicit sum type prevents UI and telemetry layers from displaying placeholder zeros
/// for values that `MacHooIPCServer` or the operating system does not expose.
public enum SimulatorFieldAvailability<Value: Sendable & Hashable>: Sendable, Hashable {

    /// A reliable measurement captured from the live server or operating system.
    case measured(Value)

    /// Explicitly unavailable, carrying the concrete technical reason.
    case unavailable(reason: String)

    /// Returns the measured value when present, or `nil` when unavailable.
    public var measuredValue: Value? {

        if case .measured(let value) = self { return value }
        return nil

    }

}

// MARK: - Inspector Tabs & Filters

/// Identifies the active section presented inside `SimulatorInspectorView`.
public enum SimulatorInspectorTab: String, CaseIterable, Sendable, Hashable, Identifiable {

    /// Displays session identity, wire versions, permissions, throughput, and process resources.
    case session

    /// Displays live declarative surfaces, redacted AST node trees, activities, and contributions.
    case surfaces

    /// Displays the bounded redacted lifecycle and IPC event timeline.
    case events

    /// Displays the bounded redacted error log.
    case errors

    /// Stable identifier matching `rawValue`.
    public var id: String { rawValue }

    /// Concise title shown in the inspector tab control.
    public var title: String {

        switch self {
        case .session:  "Session"
        case .surfaces: "Surfaces"
        case .events:   "Events"
        case .errors:   "Errors"
        }

    }

    /// SF Symbol representing this inspector section.
    public var symbolName: String {

        switch self {
        case .session:  "waveform.path.ecg"
        case .surfaces: "square.stack.3d.up"
        case .events:   "list.bullet.rectangle"
        case .errors:   "exclamationmark.triangle"
        }

    }

}

/// Filters entries displayed in the inspector event timeline.
public enum SimulatorInspectorEventFilter: String, CaseIterable, Sendable, Hashable, Identifiable {

    /// Shows every recorded event.
    case all

    /// Shows server and plugin lifecycle transitions.
    case lifecycle

    /// Shows host-to-plugin outbound events and actions.
    case outbound

    /// Shows plugin-to-host inbound callbacks and results.
    case inbound

    /// Shows deterministic scenario runs.
    case scenario

    /// Stable identifier matching `rawValue`.
    public var id: String { rawValue }

    /// Short filter title.
    public var title: String {

        switch self {
        case .all:       "All"
        case .lifecycle: "Lifecycle"
        case .outbound:  "Outbound"
        case .inbound:   "Inbound"
        case .scenario:  "Scenarios"
        }

    }

}

// MARK: - Redacted Telemetry Models

/// Summarizes the simulator host session's identity and wire version state.
public struct SimulatorSessionIdentity: Sendable, Hashable {

    /// Operating system process identifier of the running simulator process.
    public let simulatorPID: Int32

    /// Semantic version of `MacHooSDK` compiled into the simulator.
    public let sdkVersion: String

    /// Wire protocol version advertised and enforced by `MacHooIPCServer`.
    public let hostWireVersion: MacHooProtocolVersion

    /// Filesystem path of the bound Unix domain socket.
    public let socketPath: String

    /// Indicates whether `MacHooIPCServer` is actively accepting connections.
    public let isServerRunning: Bool

    /// Current monotonic `MacHooIPCServer.reloadGeneration`.
    public let reloadGeneration: UInt64

    /// Timestamp when the inspector last observed a `reloadGeneration` increment.
    public let lastGenerationChangedAt: Date?

}

/// Captures observed session metadata for one connected or recently disconnected plugin.
public struct SimulatorPluginSessionRecord: Sendable, Hashable, Identifiable {

    /// Connection lifecycle state observed by the simulator.
    public enum ConnectionState: String, Sendable, Hashable {

        /// Actively connected in `MacHooIPCServer.connectedPlugins`.
        case connected

        /// No longer listed in `MacHooIPCServer.connectedPlugins`.
        case disconnected

    }

    /// Stable identifier matching `pluginID`.
    public var id: String { pluginID }

    /// Reverse-DNS plugin identifier declared in handshake.
    public let pluginID: String

    /// Client display name declared in handshake.
    public let clientName: String

    /// Client semantic version declared in handshake.
    public let clientVersion: String

    /// Observed connection state.
    public var connectionState: ConnectionState

    /// Timestamp when the server accepted the most recent connection.
    public var connectedAt: Date

    /// Timestamp when disconnection was observed, or `nil` while connected.
    public var disconnectedAt: Date?

    /// Permissions declared by the plugin during handshake.
    public var requestedPermissions: [PluginPermission]

    /// A missing decision is distinct from an explicit denial of every permission.
    public let grantedPermissions: [PluginPermission]?
    public let launchGeneration: UInt64?
    public var isReady: Bool

    /// Sorted distinct capability action identifiers observed from this plugin while inspector was open.
    public var observedCapabilityActions: [String]

    /// Sorted distinct declarative surface kinds currently published by this plugin.
    public var observedSurfaceKinds: [MacHooSurfaceKind]

    /// Negotiated client wire version when available from the server.
    public let negotiatedWireVersion: SimulatorFieldAvailability<MacHooProtocolVersion>

    /// Peer OS process identifier when available from the server.
    public let peerProcessID: SimulatorFieldAvailability<Int32>

    /// Explicit disclosure of permission enforcement status (never claims unimplemented approval controls).
    public let permissionGrantStatus: String

    /// Per-plugin child process telemetry when available from the server.
    public let pluginResourceTelemetry: SimulatorFieldAvailability<ExtensionTelemetrySnapshot>

}

/// Represents one redacted structural node inside an inspected `MacHooViewNode` tree.
public struct SimulatorRedactedNode: Sendable, Hashable, Identifiable {

    /// Deterministic tree-position identifier (for example `"0.1.2"`).
    public let id: String

    /// `MacHooViewNode` enum case name (for example `"vstack"`, `"secureField"`, `"mediaProgress"`).
    public let kind: String

    /// 1-based depth from the surface root (`1...MacHooUIValidationLimits.maxDepth`).
    public let depth: Int

    /// Optional stable `.keyed(id:child:)` target identifier.
    public let keyedID: String?

    /// Safe structural metadata tags (never raw text, secrets, clipboard, media, or file paths).
    public let structuralBadges: [String]

}

/// Summarizes the redacted structural shape and budget consumption of a declarative `MacHooViewNode` tree.
public struct SimulatorRedactedNodeTree: Sendable, Hashable {

    /// Pre-order flattened structural node entries capped at `MacHooUIValidationLimits.maxNodes`.
    public let nodes: [SimulatorRedactedNode]

    /// Total `MacHooViewNode` count in the tree.
    public let totalNodes: Int

    /// Maximum nesting depth observed in the tree.
    public let maxDepth: Int

    /// Ordered list of `.keyed` patch target identifiers in the tree.
    public let keyedIDs: [String]

    /// Indicates whether at least one node had user, media, path, URL, or secret content redacted.
    public let hasRedactedContent: Bool

}

/// Captures redacted structural metadata for an active declarative `SurfaceUpsertPayload`.
public struct SimulatorSurfaceInspection: Sendable, Hashable, Identifiable {

    /// Stable composite key `"\(pluginID):\(kind.rawValue):\(surfaceID)"`.
    public let id: String

    /// Owning plugin reverse-DNS identifier.
    public let pluginID: String

    /// Plugin-scoped surface identifier.
    public let surfaceID: String

    /// Presentation slot targeted by this surface.
    public let kind: MacHooSurfaceKind

    /// Camera cutout placement policy.
    public let cameraCutoutLayout: CameraCutoutLayout

    /// Optional preferred width in points.
    public let preferredWidth: Double?

    /// Optional preferred height in points.
    public let preferredHeight: Double?

    /// Indicates whether the surface accepts file drops.
    public let acceptsFileDrops: Bool

    /// Number of declared accepted UTIs (never file paths).
    public let acceptedFileTypeCount: Int

    /// Count of surface metadata keys (values redacted by construction).
    public let metadataKeyCount: Int

    /// Indicates whether a `MacHooFloatingSurfacePolicy` is attached.
    public let hasFloatingPolicy: Bool

    /// Optional idle window level from `floatingPolicy`.
    public let floatingWindowLevel: MacHooFloatingWindowLevel?

    /// Optional active size preset from `floatingPolicy`.
    public let floatingSizePreset: MacHooFloatingSizePreset?

    /// Indicates whether a `MacHooSurfaceHandoffPolicy` is attached.
    public let hasHandoffPolicy: Bool

    /// Optional handoff domain identifier (for example `"floatingMediaPlayer"`).
    public let handoffDomain: String?

    /// Sorted binding service domains declared across all branches of `nodeTree`.
    public let bindingDomains: [MacHooBindingDomain]

    /// Indicates whether any branch declares a native media control binding (`.action` or `.toggle`).
    public let requiresMediaControl: Bool

    /// Indicates whether `MacHooViewNode.validatedBindingRequirements()` failed for this surface.
    public let hasInvalidBindings: Bool

    /// Redacted structural AST tree summary.
    public let nodeTree: SimulatorRedactedNodeTree

}

/// Captures redacted structural metadata for an active `NotchActivity`.
public struct SimulatorActivityInspection: Sendable, Hashable, Identifiable {

    /// Stable qualified identifier `"\(pluginID).\(activityID)"`.
    public let id: String

    /// Owning plugin reverse-DNS identifier.
    public let pluginID: String

    /// Plugin-local activity identifier.
    public let activityID: String

    /// Scheduling priority.
    public let priority: NotchActivityPriority

    /// Chrome style hint.
    public let style: NotchActivityStyle

    /// Current activity lifecycle state.
    public let state: NotchActivityState

    /// Camera cutout placement strategy.
    public let cameraCutoutLayout: CameraCutoutLayout

    /// Sorted supported presentation tiers.
    public let supportedTiers: [NotchPresentationTier]

    /// Declared action identifiers (never display titles).
    public let actionIDs: [String]

    /// Indicates whether a determinate progress value is present.
    public let hasProgress: Bool

    /// Count of metadata keys (values redacted by construction).
    public let metadataKeyCount: Int

    /// Timestamp of the last observed activity update.
    public let updatedAt: Date

}

/// Summarizes a plugin's synchronized Launcher, Action Ring, MCP, drop action, and intent contributions.
public struct SimulatorContributionInspection: Sendable, Hashable, Identifiable {

    /// Stable identifier matching `pluginID`.
    public var id: String { pluginID }

    /// Owning plugin reverse-DNS identifier.
    public let pluginID: String

    /// Count of registered static Launcher items.
    public let launcherItemCount: Int

    /// Count of registered Action Ring items.
    public let actionRingItemCount: Int

    /// Registered MCP tool names (ASCII tool identifiers only, schemas excluded).
    public let mcpToolNames: [String]

    /// Number of registered MCP tools declaring `requiresConfirmation == true`.
    public let mcpToolsRequiringConfirmation: Int

    /// Count of registered Notch Drag-to-Action handlers.
    public let notchDropActionCount: Int

    /// Registered inter-extension intent identifiers.
    public let extensionIntentIDs: [String]

    /// Indicates whether the plugin handles dynamic live Launcher queries.
    public let supportsLiveLauncherQuery: Bool

}

/// Represents one redacted event entry in the inspector's bounded timeline.
public struct SimulatorInspectorEvent: Sendable, Hashable, Identifiable {

    /// Communication direction relative to the simulator host.
    public enum Direction: String, Sendable, Hashable {

        /// Dispatched from the simulator host to connected plugin(s).
        case outbound

        /// Received from a connected plugin via server callbacks.
        case inbound

        /// Observed host or plugin lifecycle transition.
        case lifecycle

        /// Deterministic named scenario execution marker.
        case scenario

    }

    /// Structural classification of the event.
    public enum Category: String, Sendable, Hashable {

        case hostEvent
        case pluginAction
        case capability
        case lifecycle
        case surface
        case activity
        case contribution
        case mcpResult
        case launcherResult
        case intentResult
        case scenario

    }

    /// Monotonic sequence identifier.
    public let id: UInt64

    /// Timestamp when the event was recorded.
    public let timestamp: Date

    /// Event direction.
    public let direction: Direction

    /// Event category.
    public let category: Category

    /// Typed identifier name (for example `HostEventKind.rawValue`, `actionID`, or scenario ID).
    public let name: String

    /// Owning or target plugin identifier, or `nil` for broadcasts/host-wide lifecycle events.
    public let pluginID: String?

    /// Encoded payload byte count when applicable.
    public let payloadBytes: Int?

    /// Redacted structural summary generated strictly by `SimulatorTelemetryRedactor`.
    public let redactedSummary: String

}

/// Represents one redacted error entry in the inspector's bounded error log.
public struct SimulatorInspectorError: Sendable, Hashable, Identifiable {

    /// Subsystem where the error was observed.
    public enum Source: String, Sendable, Hashable {

        case transport
        case delivery
        case capability
        case mcp
        case extensionIntent
        case scenario
        case layout

    }

    /// Monotonic sequence identifier.
    public let id: UInt64

    /// Timestamp when the error was recorded.
    public let timestamp: Date

    /// Originating subsystem.
    public let source: Source

    /// Machine-readable error classification code.
    public let code: String

    /// Associated plugin identifier, if any.
    public let pluginID: String?

    /// Sanitized, bounded diagnostic message (secrets, paths, URLs, and quoted payloads stripped).
    public let redactedMessage: String

}

/// Reports observed simulator throughput over a sliding monotonic time window alongside explicit wire-counter gaps.
public struct SimulatorThroughputSnapshot: Sendable, Hashable {

    /// Sliding window duration in seconds.
    public let windowSeconds: Double

    /// Observed outbound `HostEventPayload` broadcasts per second over `windowSeconds`.
    public let outboundEventsPerSecond: Double

    /// Observed outbound `PluginAction` dispatches per second over `windowSeconds`.
    public let outboundActionsPerSecond: Double

    /// Observed inbound plugin callbacks per second over `windowSeconds`.
    public let inboundCallbacksPerSecond: Double

    /// Observed `MacHooIPCServer.reloadGeneration` increments per second over `windowSeconds`.
    public let generationChangesPerSecond: Double

    /// Cumulative outbound host events recorded while inspector was active.
    public let totalOutboundEvents: UInt64

    /// Cumulative outbound actions recorded while inspector was active.
    public let totalOutboundActions: UInt64

    /// Cumulative inbound callbacks recorded while inspector was active.
    public let totalInboundCallbacks: UInt64

    /// Cumulative generation increments recorded while inspector was active.
    public let totalGenerationChanges: UInt64

    /// Raw socket wire frame rate (explicitly unavailable without `MacHooIPCServer` transport counters).
    public let rawWireFrameRate: SimulatorFieldAvailability<Double>

    /// Empty baseline snapshot with explicit unavailability for raw socket counters.
    public static let empty = SimulatorThroughputSnapshot(
        windowSeconds: SimulatorInspectorLimits.rateWindowSeconds,
        outboundEventsPerSecond: 0,
        outboundActionsPerSecond: 0,
        inboundCallbacksPerSecond: 0,
        generationChangesPerSecond: 0,
        totalOutboundEvents: 0,
        totalOutboundActions: 0,
        totalInboundCallbacks: 0,
        totalGenerationChanges: 0,
        rawWireFrameRate: .unavailable(reason: "Raw socket frame/byte counters are not exposed by MacHooIPCServer.")
    )

}

/// Captures reliable OS resource measurements for the simulator process while marking child plugin metrics unavailable.
public struct SimulatorProcessResourceSnapshot: Sendable, Hashable {

    /// Operating system PID of the simulator host process.
    public let processID: Int32

    /// Wall-clock timestamp when this sample was taken.
    public let sampledAt: Date

    /// Physical memory footprint (`ri_phys_footprint`) of the simulator process in bytes.
    public let physicalFootprintBytes: SimulatorFieldAvailability<UInt64>

    /// Resident memory size (`ri_resident_size`) of the simulator process in bytes.
    public let residentBytes: SimulatorFieldAvailability<UInt64>

    /// Measured delta CPU usage percentage of the simulator process (`unavailable` on the first sample).
    public let cpuPercent: SimulatorFieldAvailability<Double>

    /// Current macOS thermal pressure label (`"nominal"`, `"fair"`, `"serious"`, `"critical"`).
    public let thermalStateLabel: String

    /// Indicates whether macOS Low Power Mode is currently enabled.
    public let isLowPowerModeEnabled: Bool

    /// Explicit unavailability marker for connected out-of-process plugin PID/RSS/CPU/hibernation metrics.
    public let pluginChildTelemetry: SimulatorFieldAvailability<String>

}

// MARK: - Redaction by Construction

/// Constructs strictly redacted structural summaries for inspector telemetry.
///
/// Methods accept only structural metadata (or strip raw payload strings before constructing output)
/// so secrets, private clipboard text, media metadata, lyrics, file paths, and user input cannot
/// be retained or displayed in inspector logs.
public enum SimulatorTelemetryRedactor {

    /// Produces a safe structural summary for an outbound `HostEventPayload` without inspecting its contents.
    ///
    /// - Parameters:
    ///   - kind: Wire event discriminator.
    ///   - targetPluginID: Optional recipient plugin identifier (`nil` for broadcast).
    ///   - payloadBytes: Encoded JSON payload byte length.
    ///
    /// - Returns: Redacted single-line summary.
    public static func redactedHostEventSummary(
        kind: HostEventKind,
        targetPluginID: String?,
        payloadBytes: Int
    ) -> String {

        let target = targetPluginID ?? "broadcast"
        return "kind=\(kind.rawValue) target=\(target) bytes=\(max(0, payloadBytes)) [payload redacted]"

    }

    /// Produces a safe structural summary for an outbound or inbound `PluginAction` without parameter values.
    ///
    /// - Parameters:
    ///   - pluginID: Owning plugin identifier.
    ///   - actionID: Action identifier.
    ///   - activityID: Optional activity or surface identifier.
    ///   - parameterCount: Count of parameters (keys and values excluded).
    ///   - delivered: Optional delivery result for outbound dispatches.
    ///
    /// - Returns: Redacted single-line summary.
    public static func redactedActionSummary(
        pluginID: String,
        actionID: String,
        activityID: String?,
        parameterCount: Int,
        delivered: Bool?
    ) -> String {

        var parts = ["plugin=\(pluginID)", "action=\(actionID)"]
        if let activityID { parts.append("target=\(activityID)") }
        parts.append("params=\(max(0, parameterCount))")
        if let delivered { parts.append("delivered=\(delivered ? "yes" : "no")") }
        parts.append("[values redacted]")
        return parts.joined(separator: " ")

    }

    /// Produces a safe structural summary for an inbound `CapabilityRequestPayload` without argument values.
    ///
    /// - Parameters:
    ///   - pluginID: Requesting plugin identifier.
    ///   - capabilityAction: Capability action name (for example `"secrets.set"`).
    ///   - argumentCount: Number of supplied arguments (names and values excluded).
    ///
    /// - Returns: Redacted single-line summary.
    public static func redactedCapabilitySummary(
        pluginID: String,
        capabilityAction: String,
        argumentCount: Int
    ) -> String {

        "plugin=\(pluginID) action=\(capabilityAction) args=\(max(0, argumentCount)) [arguments redacted]"

    }

    /// Sanitizes an error message by stripping URLs, filesystem paths, quoted strings, and token-like values.
    ///
    /// - Parameter raw: Raw diagnostic text to sanitize.
    ///
    /// - Returns: Bounded safe string containing no secrets, URLs, paths, or quoted payloads.
    public static func redactedErrorMessage(_ raw: String) -> String {

        var sanitized = raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")

        // Strip quoted segments first so arbitrary payload text inside quotes never survives.
        sanitized = replacingRegex(in: sanitized, pattern: #""[^"]*""#, template: "[redacted]")
        sanitized = replacingRegex(in: sanitized, pattern: #"'[^']*'"#, template: "[redacted]")

        // Strip URLs (including query tokens) and POSIX paths.
        sanitized = replacingRegex(in: sanitized, pattern: #"[A-Za-z][A-Za-z0-9+.-]*://\S+"#, template: "[url-redacted]")
        sanitized = replacingRegex(in: sanitized, pattern: #"(?:^|\s)/(?:[^\s,;:)\]]+/)*[^\s,;:)\]]*"#, template: " [path-redacted]")

        // Strip key=value assignments and long token/secret-like literals.
        sanitized = replacingRegex(in: sanitized, pattern: #"\b[A-Za-z0-9_.-]+=\S+"#, template: "[redacted]")
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"\b(?:sk|pk|tok|ghp|gho|pat|bearer)[-_A-Za-z0-9]{4,}\b"#,
            template: "[redacted]",
            caseInsensitive: true
        )
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"\b[A-Z0-9]{3,}(?:_[A-Z0-9]{2,})+\b"#,
            template: "[redacted]"
        )
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"\b[A-Za-z0-9+/=-]{20,}\b"#,
            template: "[redacted]"
        )

        // Collapse whitespace and enforce hard character limit.
        let collapsed = sanitized
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !collapsed.isEmpty else { return "Error detail redacted." }
        if collapsed.count <= SimulatorInspectorLimits.maxErrorMessageLength {

            return collapsed

        }
        return String(collapsed.prefix(SimulatorInspectorLimits.maxErrorMessageLength - 1)) + "…"

    }

    /// Walks a declarative `MacHooViewNode` tree and emits a strictly redacted structural summary.
    ///
    /// - Parameter root: Root declarative UI node from an active `SurfaceUpsertPayload`.
    ///
    /// - Returns: A bounded `SimulatorRedactedNodeTree` containing zero user, media, secret, or path text.
    public static func summarizeNodeTree(_ root: MacHooViewNode) -> SimulatorRedactedNodeTree {

        var nodes: [SimulatorRedactedNode] = []
        var totalNodes = 0
        var maxDepth   = 0
        var keyedIDs: [String] = []
        var hasRedacted = false

        func visit(_ node: MacHooViewNode, depth: Int, path: String) {

            totalNodes += 1
            if depth > maxDepth { maxDepth = depth }

            let kind: String
            var keyedID: String?
            var badges: [String] = []
            var children: [(String, MacHooViewNode)] = []

            switch node {
            case .vstack(let spacing, let alignment, let items):
                kind = "vstack"
                badges = ["align=\(alignment.rawValue)", "gap=\(Int(spacing.rounded()))", "children=\(items.count)"]
                children = items.enumerated().map { ("\($0.offset)", $0.element) }

            case .hstack(let spacing, let alignment, let items):
                kind = "hstack"
                badges = ["align=\(alignment.rawValue)", "gap=\(Int(spacing.rounded()))", "children=\(items.count)"]
                children = items.enumerated().map { ("\($0.offset)", $0.element) }

            case .zstack(let alignment, let items):
                kind = "zstack"
                badges = ["align=\(alignment.rawValue)", "children=\(items.count)"]
                children = items.enumerated().map { ("\($0.offset)", $0.element) }

            case .glassCard(let cornerRadius, let padding, let accentHex, let child):
                kind = "glassCard"
                badges = ["r=\(Int(cornerRadius.rounded()))", "pad=\(Int(padding.rounded()))"]
                if accentHex != nil { badges.append("tinted") }
                children = [("child", child)]

            case .cameraKeepoutRow(let leading, let centerBelowCamera, let trailing):
                kind = "cameraKeepoutRow"
                var slots: [String] = []
                if let leading {
                    slots.append("leading")
                    children.append(("leading", leading))
                }
                if let centerBelowCamera {
                    slots.append("belowCamera")
                    children.append(("belowCamera", centerBelowCamera))
                }
                if let trailing {
                    slots.append("trailing")
                    children.append(("trailing", trailing))
                }
                badges = ["slots=\(slots.joined(separator: "+"))"]

            case .scroll(let axis, let maxHeight, let child):
                kind = "scroll"
                badges = ["axis=\(axis.rawValue)"]
                if let maxHeight { badges.append("maxH=\(Int(maxHeight.rounded()))") }
                children = [("child", child)]

            case .text(let value, let style, let weight, _, let lineLimit):
                kind = "text"
                hasRedacted = true
                badges = ["style=\(style.rawValue)", "weight=\(weight.rawValue)", "len=\(value.count)", "[text redacted]"]
                if let lineLimit { badges.append("lines=\(lineLimit)") }

            case .symbol(let name, let size, let weight, _):
                kind = "symbol"
                badges = ["sf=\(name)", "\(Int(size.rounded()))pt", weight.rawValue]

            case .badge(let text, _, let symbolName):
                kind = "badge"
                hasRedacted = true
                badges = ["len=\(text.count)", "[text redacted]"]
                if let symbolName { badges.append("sf=\(symbolName)") }

            case .progress(let value, let label, _, let circular):
                kind = "progress"
                badges = [circular ? "circular" : "linear", value == nil ? "indeterminate" : "determinate"]
                if label != nil {
                    hasRedacted = true
                    badges.append("[label redacted]")
                }

            case .gauge(_, let minVal, let maxVal, let label, let unit, _):
                kind = "gauge"
                hasRedacted = true
                badges = ["range=\(Int(minVal.rounded()))...\(Int(maxVal.rounded()))", "labelLen=\(label.count)", "[redacted]"]
                if unit != nil { badges.append("hasUnit") }

            case .sparkline(let samples, _, let height):
                kind = "sparkline"
                badges = ["samples=\(samples.count)", "h=\(Int(height.rounded()))pt"]

            case .image(let base64Data, let width, let height, _):
                kind = "image"
                hasRedacted = true
                badges = ["\(Int(width.rounded()))x\(Int(height.rounded()))", "b64Len=\(base64Data.count)", "[bytes redacted]"]

            case .button(let id, _, let symbolName, let role, let parameters):
                kind = "button"
                hasRedacted = true
                badges = ["id=\(id)", "role=\(role.rawValue)", "params=\(parameters.count)", "[label redacted]"]
                if let symbolName { badges.append("sf=\(symbolName)") }

            case .toggle(let key, _, let isOn, let actionID):
                kind = "toggle"
                hasRedacted = true
                badges = ["key=\(key)", "action=\(actionID)", "on=\(isOn)"]

            case .slider(let key, let title, _, let minVal, let maxVal, _, let actionID):
                kind = "slider"
                if title != nil { hasRedacted = true }
                badges = ["key=\(key)", "action=\(actionID)", "range=\(Int(minVal.rounded()))...\(Int(maxVal.rounded()))"]

            case .picker(let key, _, let options, _, let actionID):
                kind = "picker"
                hasRedacted = true
                badges = ["key=\(key)", "action=\(actionID)", "options=\(options.count)"]

            case .textField(let key, _, let value, let submitActionID):
                kind = "textField"
                hasRedacted = true
                badges = ["key=\(key)", "submit=\(submitActionID)", "len=\(value.count)", "[input redacted]"]

            case .dropZone(let id, _, _, let acceptedTypes, let actionID):
                kind = "dropZone"
                hasRedacted = true
                badges = ["id=\(id)", "action=\(actionID)", "types=\(acceptedTypes.count)"]

            case .divider:
                kind = "divider"

            case .spacer(let minLength):
                kind = "spacer"
                if let minLength { badges = ["min=\(Int(minLength.rounded()))"] }

            case .padded(let top, let leading, let bottom, let trailing, let child):
                kind = "padded"
                badges = ["insets=\(Int(top)),\(Int(leading)),\(Int(bottom)),\(Int(trailing))"]
                children = [("child", child)]

            case .keyed(let id, let child):
                kind = "keyed"
                keyedID = id
                keyedIDs.append(id)
                badges = ["keyed=\(id)"]
                children = [("child", child)]

            case .liveTimer(_, let style, let countingDown, _, _):
                kind = "liveTimer"
                badges = ["style=\(style.rawValue)", countingDown ? "countdown" : "elapsed"]

            case .waveform(let levels, _, let height):
                kind = "waveform"
                badges = ["bars=\(levels.count)", "h=\(Int(height.rounded()))pt"]

            case .activityRings(let rings, let size, _):
                kind = "activityRings"
                badges = ["rings=\(rings.count)", "\(Int(size.rounded()))pt"]

            case .appIcon(let bundleID, let size, _):
                kind = "appIcon"
                badges = ["bundle=\(bundleID)", "\(Int(size.rounded()))pt"]

            case .filePreview(_, let size, _):
                kind = "filePreview"
                hasRedacted = true
                badges = ["\(Int(size.rounded()))pt", "[path redacted]"]

            case .grid(let columns, let spacing, let items):
                kind = "grid"
                badges = ["cols=\(columns)", "gap=\(Int(spacing.rounded()))", "children=\(items.count)"]
                children = items.enumerated().map { ("\($0.offset)", $0.element) }

            case .segmented(let key, let options, _, let actionID):
                kind = "segmented"
                hasRedacted = true
                badges = ["key=\(key)", "action=\(actionID)", "options=\(options.count)"]

            case .disclosure(let id, _, _, let isExpanded, let actionID, let child):
                kind = "disclosure"
                hasRedacted = true
                badges = ["id=\(id)", "expanded=\(isExpanded)"]
                if let actionID { badges.append("action=\(actionID)") }
                children = [("child", child)]

            case .secureField(let key, _, let submitActionID):
                kind = "secureField"
                hasRedacted = true
                badges = ["key=\(key)", "submit=\(submitActionID)", "[secret redacted]"]

            case .textArea(let key, _, let value, let maxHeight, let submitActionID):
                kind = "textArea"
                hasRedacted = true
                badges = ["key=\(key)", "submit=\(submitActionID)", "len=\(value.count)", "maxH=\(Int(maxHeight.rounded()))", "[input redacted]"]

            case .stepper(let key, _, _, let minVal, let maxVal, _, _, let actionID):
                kind = "stepper"
                hasRedacted = true
                badges = ["key=\(key)", "action=\(actionID)", "range=\(Int(minVal.rounded()))...\(Int(maxVal.rounded()))"]

            case .markdown(let text, let maxLines, _):
                kind = "markdown"
                hasRedacted = true
                badges = ["len=\(text.count)", "[markdown redacted]"]
                if let maxLines { badges.append("maxLines=\(maxLines)") }

            case .copyableCode(let text, _, let masked):
                kind = "copyableCode"
                hasRedacted = true
                badges = ["len=\(text.count)", "masked=\(masked)", "[code redacted]"]

            case .timedLyrics(let lines, _, _, _, let isPlaying, let showRomanization, _):
                kind = "timedLyrics"
                hasRedacted = true
                badges = ["lines=\(lines.count)", "playing=\(isPlaying)", "rom=\(showRomanization)", "[lyrics redacted]"]

            case .animated(let hint, let child):
                kind = "animated"
                badges = ["hint=\(hint.rawValue)"]
                children = [("child", child)]

            case .localizedText(let content, let style, let weight, _, _):
                kind = "localizedText"
                hasRedacted = true
                badges = ["style=\(style.rawValue)", "weight=\(weight.rawValue)", "locales=\(content.translations.count)", "[text redacted]"]

            case .styled(_, _, _, _, let opacity, let cornerRadius, let background, let border, let borderWidth, let clipped, let child):
                kind = "styled"
                badges = ["opacity=\(String(format: "%.2f", opacity))"]
                if let cornerRadius { badges.append("r=\(Int(cornerRadius.rounded()))") }
                if background != nil { badges.append("bg") }
                if border != nil && borderWidth > 0 { badges.append("border") }
                if clipped { badges.append("clipped") }
                children = [("child", child)]

            case .hoverOverlay(let scrimOpacity, let transition, let content, let overlay):
                kind = "hoverOverlay"
                badges = ["scrim=\(String(format: "%.2f", scrimOpacity))", "hint=\(transition.rawValue)"]
                children = [("content", content), ("overlay", overlay)]

            case .mediaArtwork(let base64Data, let motionReference, let size, _):
                kind = "mediaArtwork"
                hasRedacted = true
                badges = [
                    "\(Int(size.rounded()))pt",
                    "image=\(base64Data != nil ? "present" : "none")",
                    "motionRef=\(motionReference != nil ? "present" : "none")",
                    "[media redacted]"
                ]

            case .mediaProgress(_, _, let duration, _, let isPlaying, let seekActionID, _):
                kind = "mediaProgress"
                badges = ["playing=\(isPlaying)", "dur=\(Int(max(0, duration).rounded()))s"]
                if seekActionID != nil { badges.append("seekable") }

            case .contextMenu(let items, let child):
                kind = "contextMenu"
                hasRedacted = true
                badges = ["items=\(items.count)", "[labels redacted]"]
                children = [("child", child)]

            case .presentation(let style, let child, let detail):
                kind = "presentation"
                if style.fillWidth == true { badges.append("fillW") }
                if style.fillHeight == true { badges.append("fillH") }
                if style.liquidGlass == true { badges.append("glass") }
                if style.liveSpectrum == true { badges.append("liveSpectrum") }
                if let lyricLines = style.lyricLines { badges.append("lyricLines=\(lyricLines)") }
                if let dialog = style.dialog { badges.append("dialog=\(dialog.rawValue)") }
                if style.backdropData != nil {
                    hasRedacted = true
                    badges.append("[backdrop redacted]")
                }
                children.append(("child", child))
                if let detail {
                    badges.append("hasDetail")
                    children.append(("detail", detail))
                }

            case .link(_, let urlString, _, _):
                kind = "link"
                hasRedacted = true
                let scheme = URL(string: urlString)?.scheme ?? "unknown"
                badges = ["scheme=\(scheme)", "[url redacted]"]

            case .colorPicker(let key, _, _, let actionID):
                kind = "colorPicker"
                hasRedacted = true
                badges = ["key=\(key)", "action=\(actionID)"]

            case .datePicker(let key, _, _, let components, let actionID):
                kind = "datePicker"
                hasRedacted = true
                badges = ["key=\(key)", "action=\(actionID)", "parts=\(components.rawValue)"]

            case .binding(let spec, let content, let alternate):
                kind = "binding"
                switch spec {
                case .text(let source, let style, let weight, _, let lineLimit):
                    hasRedacted = true
                    badges = [
                        "text",
                        "source=\(source.rawValue)",
                        "domain=\(spec.domain.rawValue)",
                        "style=\(style.rawValue)",
                        "weight=\(weight.rawValue)",
                        "lines=\(lineLimit)",
                        "[value redacted]"
                    ]

                case .image(let source, let size, let radius):
                    hasRedacted = true
                    badges = [
                        "image",
                        "source=\(source.rawValue)",
                        "domain=\(spec.domain.rawValue)",
                        "\(Int(size.rounded()))pt",
                        "r=\(Int(radius.rounded()))",
                        "[media redacted]"
                    ]

                case .symbol(let source, let size, _):
                    badges = [
                        "symbol",
                        "source=\(source.rawValue)",
                        "domain=\(spec.domain.rawValue)",
                        "\(Int(size.rounded()))pt"
                    ]

                case .progress(let source, _):
                    badges = [
                        "progress",
                        "source=\(source.rawValue)",
                        "domain=\(spec.domain.rawValue)"
                    ]

                case .list(let source, let limit):
                    hasRedacted = true
                    badges = [
                        "list",
                        "source=\(source.rawValue)",
                        "domain=\(spec.domain.rawValue)",
                        "limit=\(limit)",
                        "[items redacted]"
                    ]

                case .action(let command, _):
                    hasRedacted = true
                    badges = [
                        "action",
                        "command=\(command.rawValue)",
                        "domain=\(spec.domain.rawValue)",
                        "requiresMediaControl",
                        "[label redacted]"
                    ]

                case .toggle(let control, _):
                    hasRedacted = true
                    badges = [
                        "toggle",
                        "control=\(control.rawValue)",
                        "domain=\(spec.domain.rawValue)",
                        "requiresMediaControl",
                        "[label redacted]"
                    ]

                case .when(let condition):
                    badges = [
                        "when",
                        "cond=\(Self.redactedConditionTag(condition))",
                        "domain=\(spec.domain.rawValue)"
                    ]
                    if alternate != nil { badges.append("hasAlternate") }

                case .enabled(let condition):
                    badges = [
                        "enabled",
                        "cond=\(Self.redactedConditionTag(condition))",
                        "domain=\(spec.domain.rawValue)"
                    ]

                case .tint(let condition, _, _):
                    badges = [
                        "tint",
                        "cond=\(Self.redactedConditionTag(condition))",
                        "domain=\(spec.domain.rawValue)"
                    ]
                }
                if let content { children.append(("content", content)) }
                if let alternate { children.append(("alternate", alternate)) }
            }

            if nodes.count < MacHooUIValidationLimits.maxNodes {

                nodes.append(
                    SimulatorRedactedNode(
                        id: path,
                        kind: kind,
                        depth: depth,
                        keyedID: keyedID,
                        structuralBadges: badges
                    )
                )

            }

            for (label, child) in children {

                visit(child, depth: depth + 1, path: "\(path).\(label)")

            }

        }

        visit(root, depth: 1, path: "0")
        return SimulatorRedactedNodeTree(
            nodes: nodes,
            totalNodes: totalNodes,
            maxDepth: maxDepth,
            keyedIDs: keyedIDs,
            hasRedactedContent: hasRedacted
        )

    }

    private static func redactedConditionTag(_ condition: MacHooCondition) -> String {

        switch condition {
        case .playing:      return "playing"
        case .favorite:     return "favorite"
        case .shuffled:     return "shuffled"
        case .charging:     return "charging"
        case .lowPowerMode: return "lowPowerMode"
        case .capsLock:     return "capsLock"
        case .fullScreen:   return "fullScreen"
        case .status(let domain, let state):
            return "status(\(domain.rawValue)==\(state.rawValue))"
        }

    }

    private static func replacingRegex(
        in input: String,
        pattern: String,
        template: String,
        caseInsensitive: Bool = false
    ) -> String {

        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: template)

    }

}

// MARK: - Reliable Simulator Process Resource Sampler

/// Reads real memory and CPU counters for the current simulator process using public Darwin APIs.
@MainActor
final class SimulatorProcessResourceSampler {

    // MARK: - Private State

    private struct CPUBaseline {

        let cpuSeconds: Double
        let wallClockSeconds: Double

    }

    private var lastCPUBaseline: CPUBaseline?

    // MARK: - Public API

    /// Clears the stored CPU delta baseline so reopening the inspector never blends idle gaps.
    func resetBaseline() {

        lastCPUBaseline = nil

    }

    /// Captures a real OS measurement snapshot for the current simulator process.
    func sample() -> SimulatorProcessResourceSnapshot {

        let pid        = ProcessInfo.processInfo.processIdentifier
        let nowWall    = ProcessInfo.processInfo.systemUptime
        let sampledAt  = Date()
        let memoryInfo = Self.readProcessMemoryBytes(pid: pid)

        let footprint: SimulatorFieldAvailability<UInt64> = memoryInfo.map {
            .measured($0.physicalFootprint)
        } ?? .unavailable(reason: "proc_pid_rusage returned unavailable footprint")

        let resident: SimulatorFieldAvailability<UInt64> = memoryInfo.map {
            .measured($0.residentSize)
        } ?? .unavailable(reason: "proc_pid_rusage returned unavailable resident size")

        let cpuAvailability: SimulatorFieldAvailability<Double>
        if let cpuSeconds = Self.readProcessCPUTimeSeconds() {

            if let previous = lastCPUBaseline {

                let wallDelta = nowWall - previous.wallClockSeconds
                let cpuDelta  = max(0, cpuSeconds - previous.cpuSeconds)
                if wallDelta >= 0.005 {

                    let percent = (cpuDelta / wallDelta) * 100.0
                    cpuAvailability = percent.isFinite
                        ? .measured(max(0, percent))
                        : .unavailable(reason: "Non-finite CPU delta")

                } else {

                    cpuAvailability = .unavailable(reason: "Sample window too short")

                }

            } else {

                cpuAvailability = .unavailable(reason: "Awaiting second sample window")

            }
            lastCPUBaseline = CPUBaseline(cpuSeconds: cpuSeconds, wallClockSeconds: nowWall)

        } else {

            cpuAvailability = .unavailable(reason: "getrusage(RUSAGE_SELF) failed")

        }

        let thermalLabel: String = switch ProcessInfo.processInfo.thermalState {
        case .nominal:  "nominal"
        case .fair:     "fair"
        case .serious:  "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }

        return SimulatorProcessResourceSnapshot(
            processID: pid,
            sampledAt: sampledAt,
            physicalFootprintBytes: footprint,
            residentBytes: resident,
            cpuPercent: cpuAvailability,
            thermalStateLabel: thermalLabel,
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            pluginChildTelemetry: .unavailable(
                reason: "Child resource and hibernation telemetry is unavailable from the local server."
            )
        )

    }

    // MARK: - Darwin Syscall Helpers

    private static func readProcessMemoryBytes(pid: Int32) -> (physicalFootprint: UInt64, residentSize: UInt64)? {

        var info = rusage_info_v4()
        // SAFETY: Darwin's `proc_pid_rusage` takes `rusage_info_t *` pointing directly at the caller's
        // `rusage_info_v4` storage buffer; `withUnsafeMutableBytes` keeps the backing storage pinned
        // strictly for the duration of the syscall.
        let status: Int32 = withUnsafeMutableBytes(of: &info) { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return -1 }
            let typed = base.assumingMemoryBound(to: rusage_info_t?.self)
            return proc_pid_rusage(pid, RUSAGE_INFO_V4, typed)
        }
        guard status == 0 else { return nil }
        return (physicalFootprint: info.ri_phys_footprint, residentSize: info.ri_resident_size)

    }

    private static func readProcessCPUTimeSeconds() -> Double? {

        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
        let sys  = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
        return user + sys

    }

}

// MARK: - Sliding Window Rate Bucket

private struct SimulatorRateBucket {

    private var timestamps = SimulatorRingBuffer<Double>(capacity: SimulatorInspectorLimits.maxRateSamples)
    private(set) var totalCount: UInt64 = 0

    mutating func record(at uptime: Double) {

        totalCount &+= 1
        timestamps.append(uptime)

    }

    func ratePerSecond(now uptime: Double, windowSeconds: Double) -> Double {

        guard windowSeconds > 0 else { return 0 }
        let cutoff = uptime - windowSeconds
        var countInWindow = 0
        for stamp in timestamps.elements where stamp >= cutoff {

            countInWindow += 1

        }
        return Double(countInWindow) / windowSeconds

    }

    mutating func reset() {

        timestamps.removeAll()
        totalCount = 0

    }

}

// MARK: - Inspector Store

/// Manages opt-in, redacted, bounded developer inspection state for `MacHooSimulatorModel`.
///
/// When `isEnabled` is `false`, the store holds zero active observation registrations, zero
/// background timers, and retains no incoming telemetry frames so idle overhead stays zero.
@MainActor
@Observable
public final class SimulatorInspectorStore {

    // MARK: - Observable State

    /// Indicates whether the opt-in inspector is currently active.
    public private(set) var isEnabled = false

    /// Active tab presented in `SimulatorInspectorView`.
    public var selectedTab: SimulatorInspectorTab = .session

    /// Active filter applied to the inspector event timeline.
    public var eventFilter: SimulatorInspectorEventFilter = .all

    /// Current simulator host session identity and generation metadata.
    public private(set) var sessionIdentity: SimulatorSessionIdentity

    /// Connected and recently disconnected plugin session records.
    public private(set) var pluginSessions: [SimulatorPluginSessionRecord] = []

    /// Active declarative surfaces with redacted structural AST summaries.
    public private(set) var surfaces: [SimulatorSurfaceInspection] = []

    /// Active notch activities with redacted structural summaries.
    public private(set) var activities: [SimulatorActivityInspection] = []

    /// Synchronized plugin automation contributions.
    public private(set) var contributions: [SimulatorContributionInspection] = []

    /// Bounded timeline of redacted events ordered newest-first.
    public private(set) var events: [SimulatorInspectorEvent] = []

    /// Number of older events evicted after reaching `SimulatorInspectorLimits.maxEvents`.
    public private(set) var droppedEventCount: UInt64 = 0

    /// Bounded log of redacted errors ordered newest-first.
    public private(set) var errors: [SimulatorInspectorError] = []

    /// Number of older errors evicted after reaching `SimulatorInspectorLimits.maxErrors`.
    public private(set) var droppedErrorCount: UInt64 = 0

    /// Sliding-window throughput metrics for simulator-observable operations.
    public private(set) var throughput: SimulatorThroughputSnapshot = .empty

    /// Reliable simulator process resource snapshot (`nil` while inspector has never been opened).
    public private(set) var processResources: SimulatorProcessResourceSnapshot?

    /// Returns `true` when any observation loop or periodic resource sampler task is currently active.
    public var hasActiveBackgroundTasks: Bool {

        isObservingServer || resourceSamplingTask != nil

    }

    // MARK: - Private Storage

    @ObservationIgnored private unowned let server: MacHooIPCServer
    @ObservationIgnored private let hostWireVersion: MacHooProtocolVersion
    @ObservationIgnored private let resourceSampler = SimulatorProcessResourceSampler()
    @ObservationIgnored private var eventBuffer = SimulatorRingBuffer<SimulatorInspectorEvent>(capacity: SimulatorInspectorLimits.maxEvents)
    @ObservationIgnored private var errorBuffer = SimulatorRingBuffer<SimulatorInspectorError>(capacity: SimulatorInspectorLimits.maxErrors)
    @ObservationIgnored private var nextEventID: UInt64 = 0
    @ObservationIgnored private var nextErrorID: UInt64 = 0

    @ObservationIgnored private var outboundEventRates    = SimulatorRateBucket()
    @ObservationIgnored private var outboundActionRates   = SimulatorRateBucket()
    @ObservationIgnored private var inboundCallbackRates  = SimulatorRateBucket()
    @ObservationIgnored private var generationChangeRates = SimulatorRateBucket()

    @ObservationIgnored private var sessionByPluginID: [String: SimulatorPluginSessionRecord] = [:]
    @ObservationIgnored private var observedActionsByPlugin: [String: Set<String>] = [:]
    @ObservationIgnored private var lastConnectedIDs: Set<String> = []
    @ObservationIgnored private var lastSurfaceKeys: Set<String> = []
    @ObservationIgnored private var lastActivityKeys: Set<String> = []
    @ObservationIgnored private var lastContributionPluginIDs: Set<String> = []
    @ObservationIgnored private var lastReloadGeneration: UInt64 = 0
    @ObservationIgnored private var lastGenerationChangedAt: Date?

    @ObservationIgnored private var isObservingServer = false
    @ObservationIgnored private var observationGeneration: UInt64 = 0
    // SAFETY: `deinit` is nonisolated on macOS 14 targets; cancelling a `Task` handle in `deinit`
    // is thread-safe and executes only after ARC confirms no other references remain.
    @ObservationIgnored private nonisolated(unsafe) var resourceSamplingTask: Task<Void, Never>?

    // MARK: - Lifecycle

    /// Creates an inspector store attached to `server` with inspection initially disabled.
    ///
    /// - Parameters:
    ///   - server: Live `MacHooIPCServer` owned by `MacHooSimulatorModel`.
    ///   - hostWireVersion: Wire protocol version configured on `server`.
    public init(server: MacHooIPCServer, hostWireVersion: MacHooProtocolVersion = .current) {

        self.server          = server
        self.hostWireVersion = hostWireVersion
        self.sessionIdentity = SimulatorSessionIdentity(
            simulatorPID: ProcessInfo.processInfo.processIdentifier,
            sdkVersion: MacHooSDK.version,
            hostWireVersion: hostWireVersion,
            socketPath: server.socketURL.path,
            isServerRunning: server.isRunning,
            reloadGeneration: server.reloadGeneration,
            lastGenerationChangedAt: nil
        )

    }

    deinit {

        resourceSamplingTask?.cancel()

    }

    // MARK: - Activation & Background Lifecycle

    /// Enables or disables opt-in inspection.
    ///
    /// Disabling cancels all observation registrations and periodic sampling immediately so the
    /// simulator incurs zero idle overhead while the inspector is closed.
    ///
    /// - Parameter enabled: `true` to activate inspection; `false` to suspend immediately.
    public func setEnabled(_ enabled: Bool) {

        guard enabled != isEnabled else { return }
        isEnabled = enabled

        if enabled {

            resourceSampler.resetBaseline()
            syncFromServer(recordTransitions: false)
            processResources = resourceSampler.sample()
            refreshThroughputSnapshot()
            startBackgroundObservation()

        } else {

            stopBackgroundObservation()
            resourceSampler.resetBaseline()

        }

    }

    /// Cancels all background tasks and synchronizes server-stopped status without discarding visible error history.
    public func stop() {

        stopBackgroundObservation()
        resourceSampler.resetBaseline()
        isEnabled = false
        sessionIdentity = SimulatorSessionIdentity(
            simulatorPID: ProcessInfo.processInfo.processIdentifier,
            sdkVersion: MacHooSDK.version,
            hostWireVersion: hostWireVersion,
            socketPath: server.socketURL.path,
            isServerRunning: false,
            reloadGeneration: server.reloadGeneration,
            lastGenerationChangedAt: lastGenerationChangedAt
        )

    }

    /// Synchronizes live state from `server` immediately when inspection is enabled.
    public func refreshNow() {

        guard isEnabled else { return }
        syncFromServer(recordTransitions: true)
        refreshThroughputSnapshot()

    }

    /// Captures a fresh simulator process resource sample immediately and returns it.
    ///
    /// - Returns: Fresh `SimulatorProcessResourceSnapshot` for the simulator process.
    @discardableResult
    public func sampleResourcesNow() -> SimulatorProcessResourceSnapshot {

        let snapshot = resourceSampler.sample()
        if isEnabled {

            processResources = snapshot
            refreshThroughputSnapshot()

        }
        return snapshot

    }

    /// Clears the bounded event timeline.
    public func clearEvents() {

        eventBuffer.removeAll()
        events            = []
        droppedEventCount = 0

    }

    /// Clears the bounded error log.
    public func clearErrors() {

        errorBuffer.removeAll()
        errors            = []
        droppedErrorCount = 0

    }

    // MARK: - Redacted Recording Hooks

    /// Records a server startup or shutdown lifecycle transition when inspection is enabled.
    public func recordServerLifecycle(running: Bool) {

        guard isEnabled else { return }
        syncFromServer(recordTransitions: false)
        appendEvent(
            direction: .lifecycle,
            category: .lifecycle,
            name: running ? "server.started" : "server.stopped",
            pluginID: nil,
            payloadBytes: nil,
            redactedSummary: running
                ? "IPC server listening (wire=\(hostWireVersion.description))"
                : "IPC server stopped"
        )

    }

    /// Records a deterministic scenario execution in the redacted event timeline.
    public func recordScenarioExecution(_ result: SimulatorScenarioResult) {

        guard isEnabled else { return }
        let kinds = result.eventKinds.map(\.rawValue).joined(separator: ",")
        appendEvent(
            direction: .scenario,
            category: .scenario,
            name: result.scenarioID,
            pluginID: nil,
            payloadBytes: nil,
            redactedSummary: result.succeeded
                ? "scenario=\(result.scenarioID) events=\(result.eventsDispatched) kinds=[\(kinds)]"
                : "scenario=\(result.scenarioID) failed"
        )
        if !result.succeeded, let message = result.errorMessage {

            recordError(
                source: .scenario,
                code: "scenarioFailed",
                pluginID: nil,
                rawMessage: message
            )

        }

    }

    /// Records an outbound `HostEventPayload` broadcast without retaining any payload contents.
    public func recordOutboundHostEvent(
        kind: HostEventKind,
        targetPluginID: String?,
        payloadBytes: Int,
        scenarioID: String? = nil
    ) {

        guard isEnabled else { return }
        outboundEventRates.record(at: ProcessInfo.processInfo.systemUptime)
        var summary = SimulatorTelemetryRedactor.redactedHostEventSummary(
            kind: kind,
            targetPluginID: targetPluginID,
            payloadBytes: payloadBytes
        )
        if let scenarioID {

            summary += " scenario=\(scenarioID)"

        }
        appendEvent(
            direction: .outbound,
            category: .hostEvent,
            name: kind.rawValue,
            pluginID: targetPluginID,
            payloadBytes: payloadBytes,
            redactedSummary: summary
        )
        refreshThroughputSnapshot()

    }

    /// Records an outbound `PluginAction` dispatch and logs a `.delivery` error if undelivered.
    public func recordOutboundAction(
        pluginID: String,
        actionID: String,
        activityID: String?,
        parameterCount: Int,
        delivered: Bool
    ) {

        guard isEnabled else { return }
        outboundActionRates.record(at: ProcessInfo.processInfo.systemUptime)
        appendEvent(
            direction: .outbound,
            category: .pluginAction,
            name: actionID,
            pluginID: pluginID,
            payloadBytes: nil,
            redactedSummary: SimulatorTelemetryRedactor.redactedActionSummary(
                pluginID: pluginID,
                actionID: actionID,
                activityID: activityID,
                parameterCount: parameterCount,
                delivered: delivered
            )
        )
        if !delivered {

            recordError(
                source: .delivery,
                code: "actionUndelivered",
                pluginID: pluginID,
                rawMessage: "Action '\(actionID)' was not delivered because no connected peer matched \(pluginID)."
            )

        }
        refreshThroughputSnapshot()

    }

    /// Records an inbound `CapabilityRequestPayload` without retaining any argument values.
    public func recordInboundCapabilityRequest(
        pluginID: String,
        capabilityAction: String,
        argumentCount: Int
    ) {

        guard isEnabled else { return }
        inboundCallbackRates.record(at: ProcessInfo.processInfo.systemUptime)
        var actions = observedActionsByPlugin[pluginID, default: []]
        if actions.count < SimulatorInspectorLimits.maxObservedActionsPerPlugin {

            actions.insert(capabilityAction)
            observedActionsByPlugin[pluginID] = actions

        }
        if var record = sessionByPluginID[pluginID] {

            record.observedCapabilityActions = observedActionsByPlugin[pluginID, default: []].sorted()
            sessionByPluginID[pluginID] = record
            publishSortedSessions()

        }
        appendEvent(
            direction: .inbound,
            category: .capability,
            name: capabilityAction,
            pluginID: pluginID,
            payloadBytes: nil,
            redactedSummary: SimulatorTelemetryRedactor.redactedCapabilitySummary(
                pluginID: pluginID,
                capabilityAction: capabilityAction,
                argumentCount: argumentCount
            )
        )
        refreshThroughputSnapshot()

    }

    /// Records an outbound correlated capability response outcome without retaining `payloadJSON`.
    public func recordInboundCapabilityResponse(
        pluginID: String,
        capabilityAction: String,
        accepted: Bool,
        errorCode: WireErrorCode?,
        errorMessage: String?
    ) {

        guard isEnabled else { return }
        if !accepted {

            let code = errorCode?.rawValue ?? "capabilityRejected"
            let raw  = errorMessage ?? "Capability '\(capabilityAction)' rejected."
            recordError(source: .capability, code: code, pluginID: pluginID, rawMessage: raw)

        }

    }

    /// Records an inbound `PluginAction` sent from a plugin to the simulator host.
    public func recordInboundPluginAction(
        pluginID: String,
        actionID: String,
        activityID: String?,
        parameterCount: Int
    ) {

        guard isEnabled else { return }
        inboundCallbackRates.record(at: ProcessInfo.processInfo.systemUptime)
        appendEvent(
            direction: .inbound,
            category: .pluginAction,
            name: actionID,
            pluginID: pluginID,
            payloadBytes: nil,
            redactedSummary: SimulatorTelemetryRedactor.redactedActionSummary(
                pluginID: pluginID,
                actionID: actionID,
                activityID: activityID,
                parameterCount: parameterCount,
                delivered: nil
            )
        )
        refreshThroughputSnapshot()

    }

    /// Records an inbound `MCPToolResultPayload` without retaining `contentText` or `structuredJSON`.
    public func recordInboundMCPResult(
        pluginID: String,
        toolName: String,
        isError: Bool,
        contentByteCount: Int
    ) {

        guard isEnabled else { return }
        inboundCallbackRates.record(at: ProcessInfo.processInfo.systemUptime)
        appendEvent(
            direction: .inbound,
            category: .mcpResult,
            name: toolName,
            pluginID: pluginID,
            payloadBytes: contentByteCount,
            redactedSummary: "plugin=\(pluginID) tool=\(toolName) isError=\(isError) bytes=\(max(0, contentByteCount)) [content redacted]"
        )
        if isError {

            recordError(
                source: .mcp,
                code: "mcpToolError",
                pluginID: pluginID,
                rawMessage: "MCP tool \(toolName) returned an error result (content redacted)."
            )

        }
        refreshThroughputSnapshot()

    }

    /// Records an inbound `LauncherQueryResultPayload` without retaining query result titles or previews.
    public func recordInboundLauncherResult(pluginID: String, resultCount: Int) {

        guard isEnabled else { return }
        inboundCallbackRates.record(at: ProcessInfo.processInfo.systemUptime)
        appendEvent(
            direction: .inbound,
            category: .launcherResult,
            name: "launcher.result",
            pluginID: pluginID,
            payloadBytes: nil,
            redactedSummary: "plugin=\(pluginID) results=\(max(0, resultCount)) [items redacted]"
        )
        refreshThroughputSnapshot()

    }

    /// Records an inbound `ExtensionIntentResult` without retaining `outputJSON`.
    public func recordInboundExtensionIntentResult(pluginID: String, intentID: String?, isError: Bool) {

        guard isEnabled else { return }
        inboundCallbackRates.record(at: ProcessInfo.processInfo.systemUptime)
        let label = intentID ?? "intent"
        appendEvent(
            direction: .inbound,
            category: .intentResult,
            name: label,
            pluginID: pluginID,
            payloadBytes: nil,
            redactedSummary: "plugin=\(pluginID) intent=\(label) isError=\(isError) [payload redacted]"
        )
        if isError {

            recordError(
                source: .extensionIntent,
                code: "intentError",
                pluginID: pluginID,
                rawMessage: "Extension intent \(label) returned an error result (payload redacted)."
            )

        }
        refreshThroughputSnapshot()

    }

    /// Records a redacted simulator-only native binding control invocation when inspection is enabled.
    public func recordNativeBindingControl(
        pluginID: String,
        control: String,
        accepted: Bool
    ) {

        guard isEnabled else { return }
        outboundActionRates.record(at: ProcessInfo.processInfo.systemUptime)
        appendEvent(
            direction: .outbound,
            category: .pluginAction,
            name: "binding.\(control)",
            pluginID: pluginID,
            payloadBytes: nil,
            redactedSummary: "plugin=\(pluginID) nativeBinding=\(control) accepted=\(accepted ? "yes" : "no") [values redacted]"
        )
        if !accepted {

            recordError(
                source: .capability,
                code: "nativeBindingControlRejected",
                pluginID: pluginID,
                rawMessage: "Native binding control \(control) rejected."
            )

        }
        refreshThroughputSnapshot()

    }

    /// Records a redacted error in the bounded inspector error log.
    public func recordError(
        source: SimulatorInspectorError.Source,
        code: String,
        pluginID: String?,
        rawMessage: String
    ) {

        guard isEnabled else { return }
        nextErrorID &+= 1
        let entry = SimulatorInspectorError(
            id: nextErrorID,
            timestamp: Date(),
            source: source,
            code: code,
            pluginID: pluginID,
            redactedMessage: SimulatorTelemetryRedactor.redactedErrorMessage(rawMessage)
        )
        errorBuffer.append(entry)
        errors            = errorBuffer.newestFirst
        droppedErrorCount = errorBuffer.droppedCount

    }

    // MARK: - Private Observation & Sampling

    private func startBackgroundObservation() {

        observationGeneration &+= 1
        isObservingServer = true
        armServerObservation()

        resourceSamplingTask?.cancel()
        resourceSamplingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {

                let interval = ProcessInfo.processInfo.isLowPowerModeEnabled
                    ? SimulatorInspectorLimits.lowPowerSampleIntervalSeconds
                    : SimulatorInspectorLimits.resourceSampleIntervalSeconds
                let tolerance = interval * 0.25
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(tolerance))
                guard !Task.isCancelled, let self, self.isEnabled else { break }
                self.processResources = self.resourceSampler.sample()
                self.refreshThroughputSnapshot()

            }
        }

    }

    private func stopBackgroundObservation() {

        observationGeneration &+= 1
        isObservingServer = false
        resourceSamplingTask?.cancel()
        resourceSamplingTask = nil

    }

    private func armServerObservation() {

        guard isEnabled, isObservingServer else { return }
        let token = observationGeneration

        withObservationTracking {
            _ = server.connectedPlugins
            _ = server.activeActivities
            _ = server.activeSurfaces
            _ = server.contributionsByPlugin
            _ = server.reloadGeneration
        } onChange: { [weak self] in
            // Hop to MainActor after willSet completes so we read the post-mutation snapshots.
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled, self.isObservingServer, self.observationGeneration == token else { return }
                self.syncFromServer(recordTransitions: true)
                self.armServerObservation()
            }
        }

    }

    private func syncFromServer(recordTransitions: Bool) {

        let now = Date()
        let currentGen = server.reloadGeneration
        if recordTransitions && currentGen != lastReloadGeneration {

            let delta = currentGen > lastReloadGeneration ? currentGen - lastReloadGeneration : 1
            for _ in 0..<min(delta, 16) {

                generationChangeRates.record(at: ProcessInfo.processInfo.systemUptime)

            }
            lastGenerationChangedAt = now
            appendEvent(
                direction: .lifecycle,
                category: .lifecycle,
                name: "generation.updated",
                pluginID: nil,
                payloadBytes: nil,
                redactedSummary: "reloadGeneration=\(currentGen)"
            )

        }
        lastReloadGeneration = currentGen

        sessionIdentity = SimulatorSessionIdentity(
            simulatorPID: ProcessInfo.processInfo.processIdentifier,
            sdkVersion: MacHooSDK.version,
            hostWireVersion: hostWireVersion,
            socketPath: server.socketURL.path,
            isServerRunning: server.isRunning,
            reloadGeneration: currentGen,
            lastGenerationChangedAt: lastGenerationChangedAt
        )

        // Reconcile connected plugin sessions.
        let currentConnected = server.connectedPlugins
        let currentConnectedIDs = Set(currentConnected.map(\.pluginID))
        let surfacesByPlugin = Dictionary(grouping: server.activeSurfaces, by: \.pluginID)

        for plugin in currentConnected {

            let surfaceKinds = Array(Set((surfacesByPlugin[plugin.pluginID] ?? []).map(\.kind)))
                .sorted { $0.rawValue < $1.rawValue }
            let observedActions = observedActionsByPlugin[plugin.pluginID, default: []].sorted()

            let previous = sessionByPluginID[plugin.pluginID]
            let grants = plugin.grantedPermissions?.sorted { $0.rawValue < $1.rawValue }
            sessionByPluginID[plugin.pluginID] = SimulatorPluginSessionRecord(
                pluginID: plugin.pluginID,
                clientName: plugin.clientName,
                clientVersion: plugin.clientVersion,
                connectionState: .connected,
                connectedAt: plugin.connectedAt,
                disconnectedAt: nil,
                requestedPermissions: plugin.requestedPermissions,
                grantedPermissions: grants,
                launchGeneration: plugin.launchGeneration,
                isReady: plugin.isReady,
                observedCapabilityActions: observedActions,
                observedSurfaceKinds: surfaceKinds,
                negotiatedWireVersion: .measured(plugin.protocolVersion),
                peerProcessID: plugin.processID.map { .measured($0) } ?? .unavailable(
                    reason: "The operating system did not report the peer PID."
                ),
                permissionGrantStatus: grants.map { "\($0.count) granted by the local permission provider" }
                    ?? "Unknown. The simulator does not enforce permissions without a local provider.",
                pluginResourceTelemetry: .unavailable(
                    reason: "Child process RSS/CPU/hibernation telemetry is not exposed by MacHooIPCServer."
                )
            )

            if recordTransitions && (!lastConnectedIDs.contains(plugin.pluginID)
                || previous?.connectedAt != plugin.connectedAt || previous?.launchGeneration != plugin.launchGeneration) {

                appendEvent(
                    direction: .lifecycle,
                    category: .lifecycle,
                    name: "plugin.connected",
                    pluginID: plugin.pluginID,
                    payloadBytes: nil,
                    redactedSummary: "plugin=\(plugin.pluginID) version=\(plugin.clientVersion) requestedPerms=\(plugin.requestedPermissions.count)"
                )

            }

        }

        for previousID in lastConnectedIDs where !currentConnectedIDs.contains(previousID) {

            if var record = sessionByPluginID[previousID] {

                record.connectionState      = .disconnected
                record.isReady              = false
                record.disconnectedAt       = now
                record.observedSurfaceKinds = []
                sessionByPluginID[previousID] = record

            }
            if recordTransitions {

                appendEvent(
                    direction: .lifecycle,
                    category: .lifecycle,
                    name: "plugin.disconnected",
                    pluginID: previousID,
                    payloadBytes: nil,
                    redactedSummary: "plugin=\(previousID) disconnected"
                )

            }

        }
        lastConnectedIDs = currentConnectedIDs
        trimHistoricalSessionsIfNeeded()
        publishSortedSessions()

        // Reconcile declarative surfaces & redacted node trees.
        let nextSurfaces = server.activeSurfaces.map { surface in
            let bindingDomains: [MacHooBindingDomain]
            let requiresMediaControl: Bool
            let hasInvalidBindings: Bool
            do {

                let req = try surface.node.validatedBindingRequirements()
                bindingDomains       = req.domains.sorted { $0.rawValue < $1.rawValue }
                requiresMediaControl = req.requiresMediaControl
                hasInvalidBindings   = false

            } catch {

                bindingDomains       = []
                requiresMediaControl = false
                hasInvalidBindings   = true

            }
            return SimulatorSurfaceInspection(
                id: "\(surface.pluginID):\(surface.kind.rawValue):\(surface.surfaceID)",
                pluginID: surface.pluginID,
                surfaceID: surface.surfaceID,
                kind: surface.kind,
                cameraCutoutLayout: surface.cameraCutoutLayout,
                preferredWidth: surface.preferredWidth,
                preferredHeight: surface.preferredHeight,
                acceptsFileDrops: surface.acceptsFileDrops,
                acceptedFileTypeCount: surface.acceptedFileTypes.count,
                metadataKeyCount: surface.metadata.count,
                hasFloatingPolicy: surface.floatingPolicy != nil,
                floatingWindowLevel: surface.floatingPolicy?.windowLevel,
                floatingSizePreset: surface.floatingPolicy?.activeSizePreset,
                hasHandoffPolicy: surface.handoffPolicy != nil,
                handoffDomain: surface.handoffPolicy?.domain,
                bindingDomains: bindingDomains,
                requiresMediaControl: requiresMediaControl,
                hasInvalidBindings: hasInvalidBindings,
                nodeTree: SimulatorTelemetryRedactor.summarizeNodeTree(surface.node)
            )
        }
        let nextSurfaceKeys = Set(nextSurfaces.map(\.id))
        if recordTransitions {

            for key in nextSurfaceKeys.subtracting(lastSurfaceKeys).sorted() {

                if let item = nextSurfaces.first(where: { $0.id == key }) {

                    appendEvent(
                        direction: .inbound,
                        category: .surface,
                        name: "surface.published",
                        pluginID: item.pluginID,
                        payloadBytes: nil,
                        redactedSummary: "surface=\(item.surfaceID) kind=\(item.kind.rawValue) nodes=\(item.nodeTree.totalNodes) depth=\(item.nodeTree.maxDepth)"
                    )

                }

            }
            for key in lastSurfaceKeys.subtracting(nextSurfaceKeys).sorted() {

                appendEvent(
                    direction: .lifecycle,
                    category: .surface,
                    name: "surface.dismissed",
                    pluginID: key.split(separator: ":").first.map(String.init),
                    payloadBytes: nil,
                    redactedSummary: "surfaceKey=\(key) dismissed"
                )

            }

        }
        lastSurfaceKeys = nextSurfaceKeys
        surfaces        = nextSurfaces

        // Reconcile active notch activities (redacted).
        let nextActivities = server.activeActivities.map { activity in
            SimulatorActivityInspection(
                id: activity.qualifiedID,
                pluginID: activity.pluginID,
                activityID: activity.id,
                priority: activity.priority,
                style: activity.style,
                state: activity.state,
                cameraCutoutLayout: activity.cameraCutoutLayout,
                supportedTiers: activity.supportedTiers.sorted { $0.rawValue < $1.rawValue },
                actionIDs: (activity.content?.actions ?? []).map(\.id),
                hasProgress: activity.content?.progress != nil,
                metadataKeyCount: activity.metadata.count,
                updatedAt: activity.updatedAt
            )
        }
        let nextActivityKeys = Set(nextActivities.map(\.id))
        if recordTransitions {

            for key in nextActivityKeys.subtracting(lastActivityKeys).sorted() {

                if let item = nextActivities.first(where: { $0.id == key }) {

                    appendEvent(
                        direction: .inbound,
                        category: .activity,
                        name: "activity.published",
                        pluginID: item.pluginID,
                        payloadBytes: nil,
                        redactedSummary: "activity=\(item.activityID) state=\(item.state.rawValue) cutout=\(item.cameraCutoutLayout.rawValue)"
                    )

                }

            }
            for key in lastActivityKeys.subtracting(nextActivityKeys).sorted() {

                appendEvent(
                    direction: .lifecycle,
                    category: .activity,
                    name: "activity.dismissed",
                    pluginID: nil,
                    payloadBytes: nil,
                    redactedSummary: "activity=\(key) dismissed"
                )

            }

        }
        lastActivityKeys = nextActivityKeys
        activities       = nextActivities

        // Reconcile synchronized contributions.
        let nextContributions = server.contributionsByPlugin.values
            .map { sync in
                SimulatorContributionInspection(
                    pluginID: sync.pluginID,
                    launcherItemCount: sync.launcherItems.count,
                    actionRingItemCount: sync.actionRingItems.count,
                    mcpToolNames: sync.mcpTools.map(\.name).sorted(),
                    mcpToolsRequiringConfirmation: sync.mcpTools.filter(\.requiresConfirmation).count,
                    notchDropActionCount: sync.notchDropActions?.count ?? 0,
                    extensionIntentIDs: (sync.extensionIntents ?? []).map(\.id).sorted(),
                    supportsLiveLauncherQuery: sync.supportsLiveLauncherQuery ?? false
                )
            }
            .sorted { $0.pluginID < $1.pluginID }

        let nextContributionIDs = Set(nextContributions.map(\.pluginID))
        if recordTransitions {

            for id in nextContributionIDs.subtracting(lastContributionPluginIDs).sorted() {

                if let item = nextContributions.first(where: { $0.pluginID == id }) {

                    appendEvent(
                        direction: .inbound,
                        category: .contribution,
                        name: "contribution.sync",
                        pluginID: id,
                        payloadBytes: nil,
                        redactedSummary: "launcher=\(item.launcherItemCount) ring=\(item.actionRingItemCount) mcp=\(item.mcpToolNames.count) intents=\(item.extensionIntentIDs.count)"
                    )

                }

            }

        }
        lastContributionPluginIDs = nextContributionIDs
        contributions             = nextContributions

        refreshThroughputSnapshot()

    }

    private func trimHistoricalSessionsIfNeeded() {

        guard sessionByPluginID.count > SimulatorInspectorLimits.maxSessionRecords else { return }
        let disconnected = sessionByPluginID.values
            .filter { $0.connectionState == .disconnected }
            .sorted { ($0.disconnectedAt ?? .distantPast) < ($1.disconnectedAt ?? .distantPast) }

        var excess = sessionByPluginID.count - SimulatorInspectorLimits.maxSessionRecords
        for candidate in disconnected where excess > 0 {

            sessionByPluginID.removeValue(forKey: candidate.pluginID)
            observedActionsByPlugin.removeValue(forKey: candidate.pluginID)
            excess -= 1

        }

    }

    private func publishSortedSessions() {

        pluginSessions = sessionByPluginID.values.sorted { lhs, rhs in
            if lhs.connectionState != rhs.connectionState {

                return lhs.connectionState == .connected

            }
            return lhs.pluginID < rhs.pluginID
        }

    }

    private func appendEvent(
        direction: SimulatorInspectorEvent.Direction,
        category: SimulatorInspectorEvent.Category,
        name: String,
        pluginID: String?,
        payloadBytes: Int?,
        redactedSummary: String
    ) {

        nextEventID &+= 1
        eventBuffer.append(
            SimulatorInspectorEvent(
                id: nextEventID,
                timestamp: Date(),
                direction: direction,
                category: category,
                name: name,
                pluginID: pluginID,
                payloadBytes: payloadBytes,
                redactedSummary: redactedSummary
            )
        )
        events            = eventBuffer.newestFirst
        droppedEventCount = eventBuffer.droppedCount

    }

    private func refreshThroughputSnapshot() {

        let now    = ProcessInfo.processInfo.systemUptime
        let window = SimulatorInspectorLimits.rateWindowSeconds
        throughput = SimulatorThroughputSnapshot(
            windowSeconds: window,
            outboundEventsPerSecond: outboundEventRates.ratePerSecond(now: now, windowSeconds: window),
            outboundActionsPerSecond: outboundActionRates.ratePerSecond(now: now, windowSeconds: window),
            inboundCallbacksPerSecond: inboundCallbackRates.ratePerSecond(now: now, windowSeconds: window),
            generationChangesPerSecond: generationChangeRates.ratePerSecond(now: now, windowSeconds: window),
            totalOutboundEvents: outboundEventRates.totalCount,
            totalOutboundActions: outboundActionRates.totalCount,
            totalInboundCallbacks: inboundCallbackRates.totalCount,
            totalGenerationChanges: generationChangeRates.totalCount,
            rawWireFrameRate: .unavailable(
                reason: "Raw socket frame/byte counters are not exposed by MacHooIPCServer."
            )
        )

    }

}
