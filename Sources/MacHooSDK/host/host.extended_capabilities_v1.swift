import Foundation

// MARK: - Clipboard Capability

/// Represents a non-concealed pasteboard item forwarded by an explicitly authorized host.
public struct ClipboardEntrySnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The plain-text payload copied to the pasteboard.
    public let text: String

    /// The bundle identifier of the originating application, or `nil` when unavailable or redacted.
    public let sourceBundleID: String?

    /// The timestamp when the host observed the pasteboard change.
    public let observedAt: Date

    // MARK: - Lifecycle

    /// Creates a clipboard entry snapshot.
    ///
    /// - Parameters:
    ///   - text: The plain-text pasteboard contents.
    ///   - sourceBundleID: The originating application bundle identifier, or `nil` if unknown.
    ///   - observedAt: The observation timestamp; defaults to the current date.
    public init(text: String, sourceBundleID: String? = nil, observedAt: Date = Date()) {

        self.text           = text
        self.sourceBundleID = sourceBundleID
        self.observedAt     = observedAt

    }

}

/// Provides host-mediated clipboard observation and text writing with concealed-item filtering.
///
/// Hosts filter concealed and transient pasteboard types (such as password-manager secrets) before
/// forwarding entries to plugins.
@MainActor
public protocol ClipboardCapability: AnyObject {

    /// The latest non-concealed clipboard snapshot, or `nil` if none has been observed.
    var latestEntry: ClipboardEntrySnapshot? { get }

    /// Emits whenever a non-concealed text entry is copied to the pasteboard.
    var onClipboardChanged: MacHooSignal<ClipboardEntrySnapshot> { get }

    /// Writes plain text to the host's general pasteboard.
    ///
    /// - Parameter text: The text to copy onto the pasteboard.
    ///
    /// - Throws: Any host or IPC error if the write is denied or fails to dispatch.
    func writeText(_ text: String) async throws

}

// MARK: - Active Application Capability

/// Represents coarse, read-only metadata about the frontmost desktop application.
public struct ActiveAppSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The bundle identifier of the frontmost application.
    public let bundleID: String

    /// The localized display name of the frontmost application.
    public let localizedName: String

    /// The title of the focused window, or `nil` when unavailable or redacted by the host.
    public let windowTitle: String?

    /// Indicates whether the frontmost application is occupying a full-screen space.
    public let isFullScreen: Bool

    // MARK: - Lifecycle

    /// Creates an active application snapshot.
    ///
    /// - Parameters:
    ///   - bundleID: The frontmost application's bundle identifier.
    ///   - localizedName: The application's localized display name.
    ///   - windowTitle: The focused window title, or `nil` if omitted.
    ///   - isFullScreen: `true` if the application is in full-screen presentation.
    public init(
        bundleID: String,
        localizedName: String,
        windowTitle: String? = nil,
        isFullScreen: Bool = false
    ) {

        self.bundleID      = bundleID
        self.localizedName = localizedName
        self.windowTitle   = windowTitle
        self.isFullScreen  = isFullScreen

    }

}

/// Provides host-mediated frontmost application metadata without granting raw accessibility access.
@MainActor
public protocol ActiveAppCapability: AnyObject {

    /// The latest observed frontmost application snapshot, or `nil` if unobserved.
    var currentApp: ActiveAppSnapshot? { get }

    /// Emits whenever the frontmost application or its coarse window state changes.
    var onActiveAppChanged: MacHooSignal<ActiveAppSnapshot> { get }

}

// MARK: - System Stats Capability

/// Represents a coarse CPU, memory, and thermal snapshot multiplexed from the host's low-power sampler.
public struct SystemStatsSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// The aggregate CPU utilization percentage reported by the host sampler.
    public let cpuPercent: Double

    /// The currently used physical memory in megabytes.
    public let memoryUsedMB: Double

    /// The total physical memory installed on the host in megabytes.
    public let memoryTotalMB: Double

    /// The host thermal pressure descriptor, such as `"nominal"`, `"fair"`, `"serious"`, or `"critical"`.
    public let thermalState: String

    /// The timestamp when the host captured this sample.
    public let sampledAt: Date

    // MARK: - Lifecycle

    /// Creates a system statistics snapshot.
    ///
    /// - Parameters:
    ///   - cpuPercent: The aggregate CPU utilization percentage.
    ///   - memoryUsedMB: The used memory in megabytes.
    ///   - memoryTotalMB: The total physical memory in megabytes.
    ///   - thermalState: The thermal pressure label; defaults to `"nominal"`.
    ///   - sampledAt: The sample timestamp; defaults to the current date.
    public init(
        cpuPercent: Double,
        memoryUsedMB: Double,
        memoryTotalMB: Double,
        thermalState: String = "nominal",
        sampledAt: Date = Date()
    ) {

        self.cpuPercent    = cpuPercent
        self.memoryUsedMB  = memoryUsedMB
        self.memoryTotalMB = memoryTotalMB
        self.thermalState  = thermalState
        self.sampledAt     = sampledAt

    }

}

/// Provides host-multiplexed system utilization samples from a single shared sampler.
@MainActor
public protocol SystemStatsCapability: AnyObject {

    /// The most recent system statistics sample, or `nil` if none has been captured.
    var currentStats: SystemStatsSnapshot? { get }

    /// Emits whenever the host publishes a fresh system statistics sample.
    var onStatsChanged: MacHooSignal<SystemStatsSnapshot> { get }

}

// MARK: - Calendar & Reminders Capability

/// Represents a read-only summary of an upcoming calendar event exposed by the host.
public struct CalendarEventSummary: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// The host-assigned stable event identifier.
    public let id: String

    /// The display title of the calendar event.
    public let title: String

    /// The scheduled start timestamp of the event.
    public let startDate: Date

    /// The scheduled end timestamp of the event.
    public let endDate: Date

    /// Indicates whether the event spans one or more whole days.
    public let isAllDay: Bool

    /// The extracted video or conference join URL string, or `nil` when none is attached.
    public let meetingURL: String?

    // MARK: - Lifecycle

    /// Creates a calendar event summary.
    ///
    /// - Parameters:
    ///   - id: The stable event identifier.
    ///   - title: The event title.
    ///   - startDate: The event start date.
    ///   - endDate: The event end date.
    ///   - isAllDay: `true` if the event is an all-day entry.
    ///   - meetingURL: An optional meeting join URL string.
    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        meetingURL: String? = nil
    ) {

        self.id         = id
        self.title      = title
        self.startDate  = startDate
        self.endDate    = endDate
        self.isAllDay   = isAllDay
        self.meetingURL = meetingURL

    }

}

/// Provides read-only access to upcoming calendar event summaries observed by the host.
@MainActor
public protocol CalendarCapability: AnyObject {

    /// The ordered list of upcoming calendar events currently visible to plugins.
    var upcomingEvents: [CalendarEventSummary] { get }

    /// Emits whenever the host refreshes its upcoming calendar event list.
    var onEventsChanged: MacHooSignal<[CalendarEventSummary]> { get }

}

// MARK: - Focus Capability

/// Represents the host's current Focus or Do Not Disturb mode state.
public struct FocusStateSnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Indicates whether a Focus mode is currently active.
    public let isActive: Bool

    /// The display name of the active Focus mode, or `nil` when inactive or unknown.
    public let name: String?

    /// The SF Symbol name associated with the active Focus mode, or `nil` when unavailable.
    public let symbolName: String?

    // MARK: - Lifecycle

    /// Creates a Focus state snapshot.
    ///
    /// - Parameters:
    ///   - isActive: `true` when any Focus mode is active.
    ///   - name: The optional Focus mode display name.
    ///   - symbolName: The optional SF Symbol name for the active Focus mode.
    public init(isActive: Bool, name: String? = nil, symbolName: String? = nil) {

        self.isActive   = isActive
        self.name       = name
        self.symbolName = symbolName

    }

}

/// Provides host-observed Focus and Do Not Disturb status updates.
@MainActor
public protocol FocusCapability: AnyObject {

    /// The latest Focus state snapshot, or `nil` if not yet observed.
    var currentFocus: FocusStateSnapshot? { get }

    /// Emits whenever the host observes a Focus mode transition.
    var onFocusChanged: MacHooSignal<FocusStateSnapshot> { get }

}

// MARK: - Audio Device Capability

/// Represents a snapshot of the host's default audio output device and volume state.
public struct AudioDeviceSnapshot: Sendable, Hashable, Codable {

    /// Available routes. Pass the selected identifier to selectOutputDevice.
    public let outputDevices: [Output]?

    public struct Output: Sendable, Hashable, Codable, Identifiable {

        public let id: String
        public let name: String
        public let isCurrent: Bool

        public init(id: String, name: String, isCurrent: Bool) {

            self.id        = id
            self.name      = name
            self.isCurrent = isCurrent

        }

    }

    // MARK: - Properties

    /// The user-visible name of the active audio output device.
    public let outputDeviceName: String

    /// The normalized output volume level in `0.0...1.0`.
    public let volume: Double

    /// Indicates whether audio output is currently muted.
    public let isMuted: Bool

    // MARK: - Lifecycle

    /// Creates an audio output device snapshot.
    ///
    /// - Parameters:
    ///   - outputDeviceName: The name of the active output device.
    ///   - volume: The normalized output volume level.
    ///   - isMuted: `true` if audio output is muted.
    public init(outputDeviceName: String, volume: Double, isMuted: Bool, outputDevices: [Output]? = nil) {

        self.outputDevices    = outputDevices

        self.outputDeviceName = outputDeviceName
        self.volume           = volume
        self.isMuted          = isMuted

    }

}

/// Provides host-observed audio output device and volume change notifications.
@MainActor
public protocol AudioDeviceCapability: AnyObject {

    /// The latest audio output device snapshot, or `nil` if unobserved.
    var currentOutput: AudioDeviceSnapshot? { get }

    /// Emits whenever the default audio output device, volume, or mute state changes.
    var onAudioDeviceChanged: MacHooSignal<AudioDeviceSnapshot> { get }

}

// MARK: - URL Route & Shortcuts Capabilities

/// Delivers custom URL scheme invocations routed by the host to a plugin.
@MainActor
public protocol URLRouteCapability: AnyObject {

    /// Emits whenever the host dispatches a URL route addressed to this plugin.
    var onURLRoute: MacHooSignal<URLRouteEvent> { get }

}

/// Allows plugins to trigger user-configured Apple Shortcuts through the host.
@MainActor
public protocol ShortcutsCapability: AnyObject {

    /// Runs a named Apple Shortcut with an optional string input.
    ///
    /// - Parameters:
    ///   - name: The exact name of the Shortcut to execute.
    ///   - input: An optional text input supplied to the Shortcut, or `nil` for no input.
    ///
    /// - Throws: Any host or IPC error if execution is rejected or fails.
    func runShortcut(named name: String, input: String?) async throws

}

// MARK: - Declarative Surface & Automation Publishing Capability

/// Publishes declarative `MacHooUI` surfaces, launcher/action-ring contributions, and MCP tool results.
@MainActor
public protocol SurfacePublishingCapability: AnyObject {

    /// Emits when a user drops files onto a plugin-owned shelf surface.
    var onFileDropped: MacHooSignal<ShelfFileDropEvent> { get }

    /// Emits when the host invokes an MCP tool registered by this plugin.
    var onMCPToolInvoked: MacHooSignal<MCPToolInvocationEvent> { get }

    /// Emits when the host broadcasts a debounced live Launcher search query.
    var onLauncherQuery: MacHooSignal<LauncherQueryEvent> { get }

    /// Publishes or replaces a full declarative surface tree in the host.
    ///
    /// - Parameter surface: The validated surface upsert payload.
    ///
    /// - Throws: `MacHooError` if validation fails, or any host/IPC transport error.
    func publishSurface(_ surface: SurfaceUpsertPayload) async throws

    /// Applies an incremental patch list to an already published declarative surface.
    ///
    /// - Parameter patch: The validated surface patch payload.
    ///
    /// - Throws: `MacHooError` if validation fails, or any host/IPC transport error.
    func patchSurface(_ patch: SurfacePatchPayload) async throws

    /// Dismisses one or more published declarative surfaces owned by the plugin.
    ///
    /// - Parameters:
    ///   - surfaceID: A specific surface identifier to dismiss, or `nil` to match all identifiers.
    ///   - kind: A specific surface kind to filter by, or `nil` to match all kinds.
    ///
    /// - Throws: Any host or IPC transport error.
    func dismissSurface(id surfaceID: String?, kind: MacHooSurfaceKind?) async throws

    /// Synchronizes the plugin's full set of launcher, action-ring, MCP tool, drop-action, and intent contributions.
    ///
    /// - Parameter payload: The validated contribution sync snapshot.
    ///
    /// - Throws: `MacHooError` if validation fails, or any host/IPC transport error.
    func syncContributions(_ payload: ContributionSyncPayload) async throws

    /// Submits the result of a previously received MCP tool invocation back to the host.
    ///
    /// - Parameter result: The validated MCP tool result payload.
    ///
    /// - Throws: `MacHooError` if validation fails, or any host/IPC transport error.
    func submitMCPResult(_ result: MCPToolResultPayload) async throws

    /// Submits dynamic search results in response to a live `LauncherQueryEvent`.
    ///
    /// - Parameter payload: The validated Launcher query result payload.
    ///
    /// - Throws: `MacHooError` if validation fails, or any host/IPC transport error.
    func submitLauncherResults(_ payload: LauncherQueryResultPayload) async throws

}

public extension SurfacePublishingCapability {

    /// Default no-op Launcher query signal for v1.x conformers.
    var onLauncherQuery: MacHooSignal<LauncherQueryEvent> { DefaultHostCapabilities.noop.onLauncherQuery }

    /// Default no-op dynamic Launcher submission for v1.x conformers.
    func submitLauncherResults(_ payload: LauncherQueryResultPayload) async throws {}

}
