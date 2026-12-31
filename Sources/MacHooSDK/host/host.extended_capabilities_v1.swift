import Foundation

// MARK: - Clipboard Capability (Scoped, Concealed-Filtered)

/// Snapshot of a non-concealed pasteboard item forwarded by an explicitly authorized host.
public struct ClipboardEntrySnapshot: Sendable, Hashable, Codable {

    public let text: String
    public let sourceBundleID: String?
    public let observedAt: Date

    public init(text: String, sourceBundleID: String? = nil, observedAt: Date = Date()) {

        self.text           = text
        self.sourceBundleID = sourceBundleID
        self.observedAt     = observedAt

    }

}

/// Host-mediated clipboard access; concealed/transient password-manager entries are never forwarded.
@MainActor
public protocol ClipboardCapability: AnyObject {

    var latestEntry: ClipboardEntrySnapshot? { get }
    var onClipboardChanged: MacHooSignal<ClipboardEntrySnapshot> { get }

    func writeText(_ text: String) async throws

}

// MARK: - Active Application Capability (Read-Only Metadata, Zero Raw Accessibility)

/// Coarse read-only metadata about the frontmost desktop application.
public struct ActiveAppSnapshot: Sendable, Hashable, Codable {

    public let bundleID: String
    public let localizedName: String
    public let windowTitle: String?
    public let isFullScreen: Bool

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

@MainActor
public protocol ActiveAppCapability: AnyObject {

    var currentApp: ActiveAppSnapshot? { get }
    var onActiveAppChanged: MacHooSignal<ActiveAppSnapshot> { get }

}

// MARK: - System Stats Capability (Host-Multiplexed Single Sampler)

/// Coarse CPU, memory, and thermal snapshot multiplexed from the host's single low-power sampler.
public struct SystemStatsSnapshot: Sendable, Hashable, Codable {

    public let cpuPercent: Double
    public let memoryUsedMB: Double
    public let memoryTotalMB: Double
    public let thermalState: String
    public let sampledAt: Date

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

@MainActor
public protocol SystemStatsCapability: AnyObject {

    var currentStats: SystemStatsSnapshot? { get }
    var onStatsChanged: MacHooSignal<SystemStatsSnapshot> { get }

}

// MARK: - Calendar & Reminders Capability (Read-Only Summary)

public struct CalendarEventSummary: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let meetingURL: String?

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

@MainActor
public protocol CalendarCapability: AnyObject {

    var upcomingEvents: [CalendarEventSummary] { get }
    var onEventsChanged: MacHooSignal<[CalendarEventSummary]> { get }

}

// MARK: - Focus / Do Not Disturb Capability

public struct FocusStateSnapshot: Sendable, Hashable, Codable {

    public let isActive: Bool
    public let name: String?
    public let symbolName: String?

    public init(isActive: Bool, name: String? = nil, symbolName: String? = nil) {

        self.isActive   = isActive
        self.name       = name
        self.symbolName = symbolName

    }

}

@MainActor
public protocol FocusCapability: AnyObject {

    var currentFocus: FocusStateSnapshot? { get }
    var onFocusChanged: MacHooSignal<FocusStateSnapshot> { get }

}

// MARK: - Audio Device Capability

public struct AudioDeviceSnapshot: Sendable, Hashable, Codable {

    public let outputDeviceName: String
    public let volume: Double
    public let isMuted: Bool

    public init(outputDeviceName: String, volume: Double, isMuted: Bool) {

        self.outputDeviceName = outputDeviceName
        self.volume           = volume
        self.isMuted          = isMuted

    }

}

@MainActor
public protocol AudioDeviceCapability: AnyObject {

    var currentOutput: AudioDeviceSnapshot? { get }
    var onAudioDeviceChanged: MacHooSignal<AudioDeviceSnapshot> { get }

}

// MARK: - URL Route & Shortcuts Capabilities

@MainActor
public protocol URLRouteCapability: AnyObject {

    var onURLRoute: MacHooSignal<URLRouteEvent> { get }

}

@MainActor
public protocol ShortcutsCapability: AnyObject {

    func runShortcut(named name: String, input: String?) async throws

}

// MARK: - Declarative Surface & Automation Publishing Capability

@MainActor
public protocol SurfacePublishingCapability: AnyObject {

    var onFileDropped: MacHooSignal<ShelfFileDropEvent> { get }
    var onMCPToolInvoked: MacHooSignal<MCPToolInvocationEvent> { get }

    func publishSurface(_ surface: SurfaceUpsertPayload) async throws
    func dismissSurface(id surfaceID: String?, kind: MacHooSurfaceKind?) async throws
    func syncContributions(_ payload: ContributionSyncPayload) async throws
    func submitMCPResult(_ result: MCPToolResultPayload) async throws

}
