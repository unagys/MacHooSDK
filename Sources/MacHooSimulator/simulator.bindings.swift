import AppKit
import Foundation
import ImageIO
import Observation
import SwiftUI
import MacHooSDK

// MARK: - Binding Authorization & Projection Types

/// Summarizes whether a declarative `MacHooViewNode` tree is authorized to project host bindings
/// for a specific connected plugin session.
public enum SimulatorBindingAuthorization: Sendable, Equatable {

    /// The tree contains no `.binding` nodes and follows standard non-bound rendering rules.
    case notBound

    /// Every domain and control requirement across all branches is covered by live effective grants.
    case authorized(Set<PluginPermission>)

    /// One or more required grants are missing, or no local permission provider has decided grants yet (`granted == nil`).
    case missingGrants(required: Set<PluginPermission>, granted: Set<PluginPermission>?)

    /// The tree failed `MacHooViewNode.validatedBindingRequirements()`.
    case invalidTree(reason: String)

    /// Returns `true` when the surface is permitted to render normally.
    public var isAllowed: Bool {

        switch self {
        case .notBound, .authorized: true
        case .missingGrants, .invalidTree: false
        }

    }

}

/// Represents one bounded, host-projected display row for `MacHooBinding.list(source:limit:)`.
public struct SimulatorBoundListRow: Sendable, Hashable, Identifiable {

    /// Stable host-assigned item identifier.
    public let id: String

    /// Primary display title.
    public let title: String

    /// Optional secondary subtitle.
    public let subtitle: String?

    /// Optional trailing formatted metadata (duration, battery percentage, or time summary).
    public let detail: String?

    /// Optional SF Symbol representing the item category or status.
    public let symbolName: String?

    /// Optional SF Symbol displayed alongside `detail` (for example `"bolt.fill"` when charging).
    public let detailSymbolName: String?

    /// Creates a projected bound list row.
    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        detail: String? = nil,
        symbolName: String? = nil,
        detailSymbolName: String? = nil
    ) {

        self.id               = id
        self.title            = title
        self.subtitle         = subtitle
        self.detail           = detail
        self.symbolName       = symbolName
        self.detailSymbolName = detailSymbolName

    }

}

/// Captures anchored media timeline data for `MacHooProgressSource.playback` without per-frame IPC.
struct SimulatorPlaybackTimeline: Sendable, Equatable {

    let clockAnchorEpoch: Double?
    let receivedAtEpoch: Double
    let elapsed: Double
    let duration: Double
    let playbackRate: Double
    let isPlaying: Bool
    let discontinuitySequence: UInt64?

    /// Projects the normalized `[0, 1]` fraction at `date`.
    ///
    /// Explicit evaluation dates (`explicitDate != nil`) project directly against `clockAnchorEpoch`
    /// for deterministic clock math. Live UI ticks (`explicitDate == nil`) re-anchor historical
    /// deterministic scenario fixtures (such as a fixed past reference epoch) to `receivedAtEpoch`
    /// so playback bars advance naturally from the fixture's starting position.
    func fraction(at explicitDate: Date? = nil, now: Date = Date()) -> Double? {

        guard duration.isFinite, duration > 0, elapsed.isFinite else { return nil }
        let position: Double
        if isPlaying, playbackRate.isFinite, playbackRate > 0 {

            if let explicitDate {

                let anchor = clockAnchorEpoch ?? receivedAtEpoch
                let delta  = max(0, explicitDate.timeIntervalSince1970 - anchor)
                position   = elapsed + delta * playbackRate

            } else {

                let effectiveAnchor: Double
                if let clockAnchorEpoch, abs(receivedAtEpoch - clockAnchorEpoch) <= 300 {

                    effectiveAnchor = clockAnchorEpoch

                } else {

                    effectiveAnchor = receivedAtEpoch

                }
                let delta = max(0, now.timeIntervalSince1970 - effectiveAnchor)
                position  = elapsed + delta * playbackRate

            }

        } else {

            position = elapsed

        }
        return min(max(position / duration, 0), 1)

    }

    /// Indicates whether live UI rendering should schedule a coarse periodic tick for this timeline.
    var shouldAdvanceLiveClock: Bool {

        isPlaying && duration.isFinite && duration > 0 && playbackRate.isFinite && playbackRate > 0

    }

}

// MARK: - Domain Permission Mapping

extension MacHooBindingDomain {

    /// Maps each closed binding domain to its corresponding wire permission.
    var permission: PluginPermission {

        switch self {
        case .mediaRead:    .mediaRead
        case .systemEvents: .systemEvents
        case .activeApp:    .activeApp
        case .weather:      .weather
        case .devices:      .devices
        case .calendar:     .calendar
        case .systemStats:  .systemStats
        }

    }

}

extension MacHooBindingRequirements {

    /// Derives the complete permission set required across all branches and controls of the tree.
    var requiredPermissions: Set<PluginPermission> {

        var result = Set(domains.map(\.permission))
        if requiresMediaControl {

            result.insert(.mediaControl)
            result.insert(.mediaRead)

        }
        return result

    }

    /// Indicates whether the tree contains at least one `.binding` node.
    var hasBindings: Bool {

        !domains.isEmpty || requiresMediaControl

    }

}

// MARK: - Fine-Grained Per-Domain Observable Leaf Boxes

@MainActor
@Observable
final class SimulatorPluginAuthBox {

    var effectiveGrants: Set<PluginPermission>?

    func update(_ grants: Set<PluginPermission>?) {

        if effectiveGrants != grants { effectiveGrants = grants }

    }

}

@MainActor
@Observable
final class SimulatorMediaBindingBox {

    var status: MacHooBindingStatus = .loading
    var title: String?
    var artist: String?
    var album: String?
    var artworkData: Data?
    var isPlaying = false
    var isFavorite = false
    var isShuffled = false
    var playbackTimeline: SimulatorPlaybackTimeline?
    var queue: [MediaQueueItem] = []

    // Backing snapshots stay untracked so internal native transport commands never spuriously
    // invalidate leaf views that only observe specific scalar fields.
    @ObservationIgnored var latestSnapshot: MediaPlaybackSnapshot?
    @ObservationIgnored var trackHistory: [MediaPlaybackSnapshot] = []

    func apply(snapshot: MediaPlaybackSnapshot?, receivedAtEpoch: Double) {

        latestSnapshot = snapshot
        guard let snapshot else {

            trackHistory.removeAll(keepingCapacity: false)
            clearFields(nextStatus: .empty)
            return

        }

        if status != .available { status = .available }
        let nextTitle = snapshot.title.isEmpty ? nil : snapshot.title
        if title != nextTitle { title = nextTitle }

        let nextArtist = snapshot.artist.isEmpty ? nil : snapshot.artist
        if artist != nextArtist { artist = nextArtist }

        let nextAlbum = snapshot.album.flatMap { $0.isEmpty ? nil : $0 }
        if album != nextAlbum { album = nextAlbum }

        if artworkData != snapshot.artworkData { artworkData = snapshot.artworkData }
        if isPlaying != snapshot.isPlaying { isPlaying = snapshot.isPlaying }

        let nextFavorite = snapshot.isFavorite ?? false
        if isFavorite != nextFavorite { isFavorite = nextFavorite }

        let nextShuffled = snapshot.isShuffled ?? false
        if isShuffled != nextShuffled { isShuffled = nextShuffled }

        let nextTimeline = SimulatorPlaybackTimeline(
            clockAnchorEpoch: snapshot.clockAnchorEpoch,
            receivedAtEpoch: receivedAtEpoch,
            elapsed: snapshot.elapsed,
            duration: snapshot.duration,
            playbackRate: snapshot.playbackRate ?? (snapshot.isPlaying ? 1.0 : 0.0),
            isPlaying: snapshot.isPlaying,
            discontinuitySequence: snapshot.discontinuitySequence
        )
        if playbackTimeline != nextTimeline { playbackTimeline = nextTimeline }

        let nextQueue = snapshot.queue ?? []
        if queue != nextQueue { queue = nextQueue }

    }

    func markFailed() {

        latestSnapshot = nil
        trackHistory.removeAll(keepingCapacity: false)
        clearFields(nextStatus: .failed)

    }

    func invalidate() {

        latestSnapshot = nil
        trackHistory.removeAll(keepingCapacity: false)
        clearFields(nextStatus: .loading)

    }

    private func clearFields(nextStatus: MacHooBindingStatus) {

        if status != nextStatus { status = nextStatus }
        if title != nil { title = nil }
        if artist != nil { artist = nil }
        if album != nil { album = nil }
        if artworkData != nil { artworkData = nil }
        if isPlaying != false { isPlaying = false }
        if isFavorite != false { isFavorite = false }
        if isShuffled != false { isShuffled = false }
        if playbackTimeline != nil { playbackTimeline = nil }
        if !queue.isEmpty { queue = [] }

    }

}

@MainActor
@Observable
final class SimulatorSystemEventsBindingBox {

    var status: MacHooBindingStatus = .loading
    var batteryPercentage: Int?
    var isCharging = false
    var isLowPowerMode = false
    var isCapsLockEnabled = false

    @ObservationIgnored private var hasCapsLockSample = false

    func applyBattery(_ snapshot: SystemBatterySnapshot?) {

        guard let snapshot else {

            if batteryPercentage != nil { batteryPercentage = nil }
            if isCharging != false { isCharging = false }
            if isLowPowerMode != false { isLowPowerMode = false }
            if !hasCapsLockSample, status != .empty { status = .empty }
            return

        }
        if status != .available { status = .available }
        if batteryPercentage != snapshot.percentage { batteryPercentage = snapshot.percentage }
        if isCharging != snapshot.isCharging { isCharging = snapshot.isCharging }
        if isLowPowerMode != snapshot.isLowPowerMode { isLowPowerMode = snapshot.isLowPowerMode }

    }

    func applyCapsLock(_ event: CapsLockEvent?) {

        guard let event else {

            hasCapsLockSample = false
            if isCapsLockEnabled != false { isCapsLockEnabled = false }
            if batteryPercentage == nil, status != .empty { status = .empty }
            return

        }
        hasCapsLockSample = true
        if status != .available { status = .available }
        if isCapsLockEnabled != event.isEnabled { isCapsLockEnabled = event.isEnabled }

    }

    func markFailed() {

        hasCapsLockSample = false
        clearFields(nextStatus: .failed)

    }

    func invalidate() {

        hasCapsLockSample = false
        clearFields(nextStatus: .loading)

    }

    private func clearFields(nextStatus: MacHooBindingStatus) {

        if status != nextStatus { status = nextStatus }
        if batteryPercentage != nil { batteryPercentage = nil }
        if isCharging != false { isCharging = false }
        if isLowPowerMode != false { isLowPowerMode = false }
        if isCapsLockEnabled != false { isCapsLockEnabled = false }

    }

}

@MainActor
@Observable
final class SimulatorActiveAppBindingBox {

    var status: MacHooBindingStatus = .loading
    var appName: String?
    var bundleID: String?
    var isFullScreen = false

    func apply(_ snapshot: ActiveAppSnapshot?) {

        guard let snapshot, !snapshot.localizedName.isEmpty || !snapshot.bundleID.isEmpty else {

            clearFields(nextStatus: .empty)
            return

        }
        if status != .available { status = .available }
        let nextName = snapshot.localizedName.isEmpty ? snapshot.bundleID : snapshot.localizedName
        if appName != nextName { appName = nextName }
        let nextBundle = snapshot.bundleID.isEmpty ? nil : snapshot.bundleID
        if bundleID != nextBundle { bundleID = nextBundle }
        if isFullScreen != snapshot.isFullScreen { isFullScreen = snapshot.isFullScreen }

    }

    func markFailed() { clearFields(nextStatus: .failed) }
    func invalidate() { clearFields(nextStatus: .loading) }

    private func clearFields(nextStatus: MacHooBindingStatus) {

        if status != nextStatus { status = nextStatus }
        if appName != nil { appName = nil }
        if bundleID != nil { bundleID = nil }
        if isFullScreen != false { isFullScreen = false }

    }

}

@MainActor
@Observable
final class SimulatorWeatherBindingBox {

    var status: MacHooBindingStatus = .loading
    var locationName: String?
    var conditionSummary: String?
    var conditionSymbol: String?
    var temperatureCelsius: Double?

    func apply(_ snapshot: WeatherSnapshot?) {

        guard let snapshot else {

            clearFields(nextStatus: .empty)
            return

        }
        guard snapshot.temperatureCelsius.isFinite else {

            clearFields(nextStatus: .failed)
            return

        }
        if status != .available { status = .available }
        let nextLoc = snapshot.locationName.isEmpty ? nil : snapshot.locationName
        if locationName != nextLoc { locationName = nextLoc }

        let nextSummary = snapshot.conditionSummary.isEmpty ? nil : snapshot.conditionSummary
        if conditionSummary != nextSummary { conditionSummary = nextSummary }

        let nextSymbol = snapshot.conditionSymbol.isEmpty ? nil : snapshot.conditionSymbol
        if conditionSymbol != nextSymbol { conditionSymbol = nextSymbol }

        if temperatureCelsius != snapshot.temperatureCelsius { temperatureCelsius = snapshot.temperatureCelsius }

    }

    func markFailed() { clearFields(nextStatus: .failed) }
    func invalidate() { clearFields(nextStatus: .loading) }

    private func clearFields(nextStatus: MacHooBindingStatus) {

        if status != nextStatus { status = nextStatus }
        if locationName != nil { locationName = nil }
        if conditionSummary != nil { conditionSummary = nil }
        if conditionSymbol != nil { conditionSymbol = nil }
        if temperatureCelsius != nil { temperatureCelsius = nil }

    }

}

@MainActor
@Observable
final class SimulatorDevicesBindingBox {

    var status: MacHooBindingStatus = .loading
    var devices: [ConnectedDeviceSnapshot] = []

    func apply(_ list: [ConnectedDeviceSnapshot]) {

        let connected = list.filter(\.isConnected)
        if connected.isEmpty {

            if status != .empty { status = .empty }
            if !devices.isEmpty { devices = [] }
            return

        }
        if status != .available { status = .available }
        if devices != connected { devices = connected }

    }

    func markFailed() {

        if status != .failed { status = .failed }
        if !devices.isEmpty { devices = [] }

    }

    func invalidate() {

        if status != .loading { status = .loading }
        if !devices.isEmpty { devices = [] }

    }

}

@MainActor
@Observable
final class SimulatorCalendarBindingBox {

    var status: MacHooBindingStatus = .loading
    var events: [CalendarEventSummary] = []

    func apply(_ list: [CalendarEventSummary]) {

        let sorted = list.sorted { lhs, rhs in

            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            if lhs.endDate != rhs.endDate { return lhs.endDate < rhs.endDate }
            return lhs.id < rhs.id

        }
        if sorted.isEmpty {

            if status != .empty { status = .empty }
            if !events.isEmpty { events = [] }
            return

        }
        if status != .available { status = .available }
        if events != sorted { events = sorted }

    }

    func markFailed() {

        if status != .failed { status = .failed }
        if !events.isEmpty { events = [] }

    }

    func invalidate() {

        if status != .loading { status = .loading }
        if !events.isEmpty { events = [] }

    }

}

@MainActor
@Observable
final class SimulatorSystemStatsBindingBox {

    var status: MacHooBindingStatus = .loading
    var cpuPercent: Double?
    var memoryFraction: Double?

    func apply(_ snapshot: SystemStatsSnapshot?) {

        guard let snapshot else {

            clearFields(nextStatus: .empty)
            return

        }
        guard snapshot.cpuPercent.isFinite, snapshot.memoryUsedMB.isFinite, snapshot.memoryTotalMB.isFinite else {

            clearFields(nextStatus: .failed)
            return

        }
        if status != .available { status = .available }
        let clampedCPU = min(max(snapshot.cpuPercent, 0), 100)
        if cpuPercent != clampedCPU { cpuPercent = clampedCPU }

        let nextMemory: Double?
        if snapshot.memoryTotalMB > 0 {

            nextMemory = min(max(snapshot.memoryUsedMB / snapshot.memoryTotalMB, 0), 1)

        } else {

            nextMemory = nil

        }
        if memoryFraction != nextMemory { memoryFraction = nextMemory }

    }

    func markFailed() { clearFields(nextStatus: .failed) }
    func invalidate() { clearFields(nextStatus: .loading) }

    private func clearFields(nextStatus: MacHooBindingStatus) {

        if status != nextStatus { status = nextStatus }
        if cpuPercent != nil { cpuPercent = nil }
        if memoryFraction != nil { memoryFraction = nil }

    }

}

// MARK: - Per-Plugin Isolated Binding Session

@MainActor
final class SimulatorPluginBindingState {

    struct SessionToken: Equatable {

        let connectedAt: Date
        let launchGeneration: UInt64?
        let processID: Int32?
        let clientVersion: String

    }

    var sessionToken: SessionToken?
    let auth         = SimulatorPluginAuthBox()
    let media        = SimulatorMediaBindingBox()
    let systemEvents = SimulatorSystemEventsBindingBox()
    let activeApp    = SimulatorActiveAppBindingBox()
    let weather      = SimulatorWeatherBindingBox()
    let devices      = SimulatorDevicesBindingBox()
    let calendar     = SimulatorCalendarBindingBox()
    let systemStats  = SimulatorSystemStatsBindingBox()

    var isScreenLocked  = false
    var isDisplayAsleep = false

    func invalidateAllDomains() {

        media.invalidate()
        systemEvents.invalidate()
        activeApp.invalidate()
        weather.invalidate()
        devices.invalidate()
        calendar.invalidate()
        systemStats.invalidate()

    }

    func invalidate(domain: MacHooBindingDomain) {

        switch domain {
        case .mediaRead:    media.invalidate()
        case .systemEvents: systemEvents.invalidate()
        case .activeApp:    activeApp.invalidate()
        case .weather:      weather.invalidate()
        case .devices:      devices.invalidate()
        case .calendar:     calendar.invalidate()
        case .systemStats:  systemStats.invalidate()
        }

    }

    func resetForNewSession(_ token: SessionToken?, grants: Set<PluginPermission>?) {

        sessionToken    = token
        isScreenLocked  = false
        isDisplayAsleep = false
        invalidateAllDomains()
        auth.update(grants)

    }

    func reconcileGrants(_ grants: Set<PluginPermission>?) {

        let previous = auth.effectiveGrants
        auth.update(grants)

        guard let grants else {

            invalidateAllDomains()
            return

        }
        for domain in MacHooBindingDomain.allCases {

            let hadGrant = previous?.contains(domain.permission) ?? false
            let hasGrant = grants.contains(domain.permission)
            if !hasGrant && hadGrant {

                invalidate(domain: domain)

            } else if !hasGrant {

                // Ensure domains never retain data when not effectively granted.
                invalidate(domain: domain)

            }

        }

    }

}

// MARK: - Bounded Image Cache for Bound Artwork & App Icons

@MainActor
final class SimulatorBoundImageCache {

    private struct Key: Hashable {

        let kind: String
        let contentDigest: UInt64
        let byteCount: Int
        let pixelSize: Int

    }

    private let maxEntries = 16
    private var images: [Key: NSImage] = [:]
    private var order: [Key] = []

    func artworkImage(from data: Data, pointSize: Double) -> NSImage? {

        let pixels = max(16, min(512, Int((pointSize * 2.0).rounded(.up))))
        let key    = Key(kind: "art", contentDigest: Self.fnv1a64(data), byteCount: data.count, pixelSize: pixels)
        if let cached = images[key] { return cached }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {

            return nil

        }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
        store(image, for: key)
        return image

    }

    func appIcon(forBundleID bundleID: String, pointSize: Double) -> NSImage? {

        let pixels = max(16, min(256, Int((pointSize * 2.0).rounded(.up))))
        let key    = Key(
            kind: "app:\(bundleID)",
            contentDigest: Self.fnv1a64(Data(bundleID.utf8)),
            byteCount: bundleID.utf8.count,
            pixelSize: pixels
        )
        if let cached = images[key] { return cached }

        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {

            return nil

        }
        let rawIcon = NSWorkspace.shared.icon(forFile: appURL.path)
        let target  = NSSize(width: pointSize, height: pointSize)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {

            return nil

        }
        rep.size = target
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {

            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            rawIcon.draw(
                in: NSRect(origin: .zero, size: target),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )

        }
        NSGraphicsContext.restoreGraphicsState()

        let rendered = NSImage(size: target)
        rendered.addRepresentation(rep)
        store(rendered, for: key)
        return rendered

    }

    func clear() {

        images.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)

    }

    private func store(_ image: NSImage, for key: Key) {

        if images[key] == nil {

            if order.count >= maxEntries {

                let oldest = order.removeFirst()
                images.removeValue(forKey: oldest)

            }
            order.append(key)

        }
        images[key] = image

    }

    private static func fnv1a64(_ data: Data) -> UInt64 {

        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data {

            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211

        }
        return hash

    }

}

// MARK: - Simulator Binding Store

/// Projects typed `MacHooBinding` values per connected plugin session in `MacHooSimulator`.
///
/// Enforces effective permission grants from `MacHooIPCServer.connectedPlugins` across all
/// branches (via `MacHooViewNode.validatedBindingRequirements()`), isolates state per plugin,
/// resets on reload/disconnect/revocation/display-sleep/screen-lock, and updates only the
/// fine-grained `@Observable` leaf properties affected by each incoming `HostEventPayload`.
@MainActor
public final class SimulatorBindingStore {

    // MARK: - Private Storage

    private unowned let server: MacHooIPCServer
    var onBroadcastEvent: (@MainActor (HostEventPayload) -> Void)?
    private let onNativeControlAudit: @MainActor (String, String, Bool) -> Void
    private var statesByPluginID: [String: SimulatorPluginBindingState] = [:]
    private let unconnectedState = SimulatorPluginBindingState()
    let imageCache = SimulatorBoundImageCache()

    private var isObservingServer = false
    private var observationGeneration: UInt64 = 0
    private var needsReconcile = false

    // MARK: - Lifecycle

    init(
        server: MacHooIPCServer,
        onBroadcastEvent: (@MainActor (HostEventPayload) -> Void)? = nil,
        onNativeControlAudit: @escaping @MainActor (String, String, Bool) -> Void
    ) {

        self.server               = server
        self.onBroadcastEvent     = onBroadcastEvent
        self.onNativeControlAudit = onNativeControlAudit

    }

    func startObserving() {

        guard !isObservingServer else { return }
        observationGeneration &+= 1
        isObservingServer = true
        reconcileWithServer()
        armConnectedPluginsObservation()

    }

    func stop() {

        observationGeneration &+= 1
        isObservingServer = false
        needsReconcile    = false
        for state in statesByPluginID.values {

            state.resetForNewSession(nil, grants: nil)

        }
        statesByPluginID.removeAll(keepingCapacity: false)
        imageCache.clear()

    }

    // MARK: - Authorization

    /// Validates `node` across all branches and verifies that `pluginID` holds effective grants
    /// for every required domain and native media control.
    public func authorization(
        for node: MacHooViewNode,
        pluginID: String
    ) -> SimulatorBindingAuthorization {

        reconcileIfNeeded()
        let requirements: MacHooBindingRequirements
        do {

            requirements = try node.validatedBindingRequirements()

        } catch {

            return .invalidTree(reason: error.localizedDescription)

        }
        return authorization(for: requirements, pluginID: pluginID)

    }

    func authorization(
        for requirements: MacHooBindingRequirements,
        pluginID: String
    ) -> SimulatorBindingAuthorization {

        reconcileIfNeeded()
        guard requirements.hasBindings else { return .notBound }
        let needed = requirements.requiredPermissions
        guard let state = statesByPluginID[pluginID] else {

            // Subscribe to `connectedPlugins` only while disconnected so SwiftUI re-evaluates on connect
            // without allocating per-unknown-ID entries or invalidating live connected leaves.
            _ = server.connectedPlugins
            return .missingGrants(required: needed, granted: nil)

        }
        let grants = state.auth.effectiveGrants
        guard let grants, needed.isSubset(of: grants) else {

            return .missingGrants(required: needed, granted: grants)

        }
        return .authorized(grants)

    }

    func hasEffectiveGrant(for domain: MacHooBindingDomain, pluginID: String) -> Bool {

        reconcileIfNeeded()
        guard let grants = existingOrEmptyState(for: pluginID).auth.effectiveGrants else { return false }
        return grants.contains(domain.permission)

    }

    func hasEffectiveMediaControlGrant(for pluginID: String) -> Bool {

        reconcileIfNeeded()
        guard let grants = existingOrEmptyState(for: pluginID).auth.effectiveGrants else { return false }
        return grants.contains(.mediaRead) && grants.contains(.mediaControl)

    }

    // MARK: - Event Ingestion (Consumed via MacHooSimulatorModel.broadcastHostEvent)

    /// Ingests a typed `HostEventPayload` into the per-plugin binding projections matching
    /// `event.targetPluginID` and each plugin's live effective grants.
    func ingest(_ event: HostEventPayload) {

        reconcileWithServer()
        let nowEpoch = Date().timeIntervalSince1970

        // Screen lock and display sleep are host-level lifecycle boundaries that invalidate
        // cached projections even for plugins that do not hold `.systemEvents`.
        if event.kind == .screenLockChanged {

            guard let locked = try? event.decode(Bool.self) else { return }
            for plugin in matchingPlugins(for: event.targetPluginID) {

                let state = pluginState(for: plugin.pluginID)
                state.isScreenLocked = locked
                if locked { state.invalidateAllDomains() }

            }
            return

        }

        if event.kind == .displaySleepChanged {

            guard let asleep = try? event.decode(Bool.self) else { return }
            for plugin in matchingPlugins(for: event.targetPluginID) {

                let state = pluginState(for: plugin.pluginID)
                state.isDisplayAsleep = asleep
                if asleep { state.invalidateAllDomains() }

            }
            return

        }

        for plugin in matchingPlugins(for: event.targetPluginID) {

            guard let grants = plugin.grantedPermissions else { continue }
            let state = pluginState(for: plugin.pluginID)
            guard !state.isScreenLocked, !state.isDisplayAsleep else { continue }

            switch event.kind {
            case .mediaPlayback:
                guard grants.contains(.mediaRead) else { continue }
                do {

                    let snapshot = try event.decode(MediaPlaybackSnapshot?.self)
                    state.media.apply(snapshot: snapshot, receivedAtEpoch: nowEpoch)

                } catch {

                    state.media.markFailed()

                }

            case .batteryChanged:
                guard grants.contains(.systemEvents) else { continue }
                do {

                    let snapshot = try event.decode(SystemBatterySnapshot?.self)
                    state.systemEvents.applyBattery(snapshot)

                } catch {

                    state.systemEvents.markFailed()

                }

            case .capsLockChanged:
                guard grants.contains(.systemEvents) else { continue }
                do {

                    let caps = try event.decode(CapsLockEvent?.self)
                    state.systemEvents.applyCapsLock(caps)

                } catch {

                    state.systemEvents.markFailed()

                }

            case .activeAppChanged:
                guard grants.contains(.activeApp) else { continue }
                do {

                    let app = try event.decode(ActiveAppSnapshot?.self)
                    state.activeApp.apply(app)

                } catch {

                    state.activeApp.markFailed()

                }

            case .weather:
                guard grants.contains(.weather) else { continue }
                do {

                    let weather = try event.decode(WeatherSnapshot?.self)
                    state.weather.apply(weather)

                } catch {

                    state.weather.markFailed()

                }

            case .devicesChanged:
                guard grants.contains(.devices) else { continue }
                do {

                    let list = try event.decode([ConnectedDeviceSnapshot].self)
                    state.devices.apply(list)

                } catch {

                    state.devices.markFailed()

                }

            case .calendarChanged:
                guard grants.contains(.calendar) else { continue }
                do {

                    let list = try event.decode([CalendarEventSummary].self)
                    state.calendar.apply(list)

                } catch {

                    state.calendar.markFailed()

                }

            case .systemStatsChanged:
                guard grants.contains(.systemStats) else { continue }
                do {

                    let stats = try event.decode(SystemStatsSnapshot?.self)
                    state.systemStats.apply(stats)

                } catch {

                    state.systemStats.markFailed()

                }

            default:
                break
            }

        }

    }

    // MARK: - Fine-Grained Leaf Projections

    /// Returns the current lifecycle status for `domain` in `pluginID`'s isolated binding state.
    public func status(for domain: MacHooBindingDomain, pluginID: String) -> MacHooBindingStatus {

        reconcileIfNeeded()
        let state = existingOrEmptyState(for: pluginID)
        switch domain {
        case .mediaRead:    return state.media.status
        case .systemEvents: return state.systemEvents.status
        case .activeApp:    return state.activeApp.status
        case .weather:      return state.weather.status
        case .devices:      return state.devices.status
        case .calendar:     return state.calendar.status
        case .systemStats:  return state.systemStats.status
        }

    }

    /// Resolves a closed `MacHooTextSource` leaf using locale-aware formatting while subscribing
    /// only to the exact backing field for `source`.
    public func text(
        _ source: MacHooTextSource,
        for pluginID: String,
        locale: Locale = .current
    ) -> String? {

        reconcileIfNeeded()
        let state = existingOrEmptyState(for: pluginID)
        switch source {
        case .musicTitle:
            return state.media.title
        case .musicArtist:
            return state.media.artist
        case .musicAlbum:
            return state.media.album
        case .batteryPercentage:
            guard let pct = state.systemEvents.batteryPercentage else { return nil }
            return Self.formatPercentage(pct, locale: locale)
        case .activeAppName:
            return state.activeApp.appName
        case .weatherLocation:
            return state.weather.locationName
        case .weatherCondition:
            return state.weather.conditionSummary
        case .temperatureCelsius:
            guard let celsius = state.weather.temperatureCelsius, celsius.isFinite else { return nil }
            return Self.formatTemperature(celsius, unit: .celsius, locale: locale)
        case .temperatureFahrenheit:
            guard let celsius = state.weather.temperatureCelsius, celsius.isFinite else { return nil }
            let fahrenheit = (celsius * 9.0 / 5.0) + 32.0
            return Self.formatTemperature(fahrenheit, unit: .fahrenheit, locale: locale)
        case .cpuPercentage:
            guard let cpu = state.systemStats.cpuPercent, cpu.isFinite else { return nil }
            return Self.formatPercentage(Int(min(max(cpu, 0), 100).rounded()), locale: locale)
        case .memoryPercentage:
            guard let mem = state.systemStats.memoryFraction, mem.isFinite else { return nil }
            return Self.formatPercentage(Int((min(max(mem, 0), 1) * 100.0).rounded()), locale: locale)
        }

    }

    /// Returns the raw artwork bytes for `.musicArtwork`, or `nil` when absent or unauthorized.
    public func artworkData(for pluginID: String) -> Data? {

        reconcileIfNeeded()
        return existingOrEmptyState(for: pluginID).media.artworkData

    }

    /// Returns the frontmost application's bundle identifier for `.activeAppIcon`, or `nil` when absent.
    public func activeAppBundleID(for pluginID: String) -> String? {

        reconcileIfNeeded()
        return existingOrEmptyState(for: pluginID).activeApp.bundleID

    }

    /// Resolves the SF Symbol name for a closed `MacHooSymbolSource` leaf.
    public func symbolName(_ source: MacHooSymbolSource, for pluginID: String) -> String {

        reconcileIfNeeded()
        let state = existingOrEmptyState(for: pluginID)
        switch source {
        case .playPause:
            return state.media.isPlaying ? "pause.fill" : "play.fill"
        case .battery:
            if state.systemEvents.isCharging { return "battery.100.bolt" }
            guard let pct = state.systemEvents.batteryPercentage else { return "battery.0" }
            if pct >= 88 { return "battery.100" }
            if pct >= 63 { return "battery.75" }
            if pct >= 38 { return "battery.50" }
            if pct >= 13 { return "battery.25" }
            return "battery.0"
        case .weather:
            if let symbol = state.weather.conditionSymbol,
               (try? MacHooViewNode.symbol(name: symbol).validateTree()) != nil
            {
                return symbol
            }
            return "cloud"
        }

    }

    /// Resolves a normalized `[0, 1]` progress fraction for a closed `MacHooProgressSource` leaf.
    public func progress(
        _ source: MacHooProgressSource,
        for pluginID: String,
        at date: Date? = nil
    ) -> Double? {

        reconcileIfNeeded()
        let state = existingOrEmptyState(for: pluginID)
        switch source {
        case .playback:
            return state.media.playbackTimeline?.fraction(at: date)
        case .battery:
            guard let pct = state.systemEvents.batteryPercentage else { return nil }
            return min(max(Double(pct) / 100.0, 0), 1)
        case .cpu:
            guard let cpu = state.systemStats.cpuPercent, cpu.isFinite else { return nil }
            return min(max(cpu / 100.0, 0), 1)
        case .memory:
            return state.systemStats.memoryFraction
        }

    }

    func playbackTimeline(for pluginID: String) -> SimulatorPlaybackTimeline? {

        reconcileIfNeeded()
        return existingOrEmptyState(for: pluginID).media.playbackTimeline

    }

    /// Projects up to `limit` (`1...16`) stably identified display rows for `MacHooListSource`.
    public func listRows(
        _ source: MacHooListSource,
        limit: Int,
        for pluginID: String,
        locale: Locale = .current
    ) -> [SimulatorBoundListRow] {

        reconcileIfNeeded()
        let clampedLimit = max(1, min(16, limit))
        let state        = existingOrEmptyState(for: pluginID)

        switch source {
        case .queue:
            return state.media.queue.prefix(clampedLimit).map { item in
                SimulatorBoundListRow(
                    id: item.id,
                    title: item.title,
                    subtitle: item.artist.isEmpty ? nil : item.artist,
                    detail: item.duration > 0 ? Self.formatDuration(item.duration) : nil,
                    symbolName: "music.note"
                )
            }

        case .devices:
            return state.devices.devices.prefix(clampedLimit).map { device in
                let detail = device.batteryPercentage.map { pct in
                    Self.formatPercentage(pct, locale: locale)
                }
                return SimulatorBoundListRow(
                    id: device.id,
                    title: device.name,
                    subtitle: device.kind,
                    detail: detail,
                    symbolName: Self.deviceSymbol(for: device.kind),
                    detailSymbolName: device.isCharging ? "bolt.fill" : nil
                )
            }

        case .calendar:
            return state.calendar.events.prefix(clampedLimit).map { event in
                let detail: String
                if event.isAllDay {

                    detail = "All Day"

                } else {

                    let style = Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)
                    detail = event.startDate.formatted(style)

                }
                return SimulatorBoundListRow(
                    id: event.id,
                    title: event.title,
                    subtitle: nil,
                    detail: detail,
                    symbolName: event.meetingURL != nil ? "video.fill" : "calendar"
                )
            }
        }

    }

    /// Evaluates a closed `MacHooCondition` while reading only the single field required by `condition`.
    public func evaluate(_ condition: MacHooCondition, for pluginID: String) -> Bool {

        reconcileIfNeeded()
        let state = existingOrEmptyState(for: pluginID)
        switch condition {
        case .playing:
            return state.media.isPlaying
        case .favorite:
            return state.media.isFavorite
        case .shuffled:
            return state.media.isShuffled
        case .charging:
            return state.systemEvents.isCharging
        case .lowPowerMode:
            return state.systemEvents.isLowPowerMode
        case .capsLock:
            return state.systemEvents.isCapsLockEnabled
        case .fullScreen:
            return state.activeApp.isFullScreen
        case .status(let domain, let expected):
            return status(for: domain, pluginID: pluginID) == expected
        }

    }

    /// Returns the current Boolean state for a native media toggle leaf.
    public func toggleValue(_ control: MacHooNativeToggle, for pluginID: String) -> Bool {

        reconcileIfNeeded()
        let state = existingOrEmptyState(for: pluginID)
        switch control {
        case .favorite: return state.media.isFavorite
        case .shuffle:  return state.media.isShuffled
        }

    }

    /// Indicates whether native simulator media controls are currently authorized and backed by an active track.
    public func canPerformNativeMediaControl(for pluginID: String) -> Bool {

        reconcileIfNeeded()
        guard hasEffectiveMediaControlGrant(for: pluginID) else { return false }
        return existingOrEmptyState(for: pluginID).media.status == .available

    }

    // MARK: - Native Simulator-Only Actions & Toggles

    /// Executes a native simulator-only media transport action scoped strictly to `pluginID`'s
    /// simulated playback state without touching any real host or personal media player.
    @discardableResult
    public func performNativeAction(
        _ command: MacHooNativeAction,
        for pluginID: String
    ) -> MediaCommandResult {

        reconcileWithServer()
        let requestID = "sim-native-\(command.rawValue)-\(UUID().uuidString.prefix(8))"
        guard hasEffectiveMediaControlGrant(for: pluginID) else {

            onNativeControlAudit(pluginID, "action.\(command.rawValue)", false)
            return MediaCommandResult(
                requestID: requestID,
                status: .rejected,
                reason: "Missing effective mediaControl grant."
            )

        }

        let state = pluginState(for: pluginID)
        guard let current = state.media.latestSnapshot else {

            onNativeControlAudit(pluginID, "action.\(command.rawValue)", false)
            return MediaCommandResult(
                requestID: requestID,
                status: .rejected,
                reason: "No active simulated media session."
            )

        }

        let nowEpoch = Date().timeIntervalSince1970
        let nextSeq  = (current.discontinuitySequence ?? 0) &+ 1
        let updated: MediaPlaybackSnapshot

        switch command {
        case .playPause:
            let nextPlaying = !current.isPlaying
            let currentElapsed: Double
            if let timeline = state.media.playbackTimeline,
               let fraction = timeline.fraction(at: nil, now: Date(timeIntervalSince1970: nowEpoch))
            {

                currentElapsed = fraction * current.duration

            } else {

                currentElapsed = current.elapsed

            }
            updated = copyPlayback(
                current,
                isPlaying: nextPlaying,
                elapsed: currentElapsed,
                clockAnchorEpoch: nowEpoch,
                playbackRate: nextPlaying ? 1.0 : 0.0,
                discontinuitySequence: nextSeq
            )

        case .nextTrack:
            if var queue = current.queue, !queue.isEmpty {

                let nextItem = queue.removeFirst()
                if state.media.trackHistory.count >= 16 { state.media.trackHistory.removeFirst() }
                state.media.trackHistory.append(current)
                updated = MediaPlaybackSnapshot(
                    isPlaying: current.isPlaying,
                    title: nextItem.title,
                    artist: nextItem.artist,
                    album: nextItem.album ?? current.album,
                    duration: nextItem.duration > 0 ? nextItem.duration : current.duration,
                    elapsed: 0,
                    artworkData: current.artworkData,
                    artworkMotionReference: current.artworkMotionReference,
                    trackID: nextItem.id,
                    clockAnchorEpoch: nowEpoch,
                    playbackRate: current.isPlaying ? 1.0 : 0.0,
                    discontinuitySequence: nextSeq,
                    isLossless: current.isLossless,
                    isDolbyAtmos: current.isDolbyAtmos,
                    repeatMode: current.repeatMode,
                    isShuffled: current.isShuffled,
                    isFavorite: false,
                    volume: current.volume,
                    activeOutputDeviceID: current.activeOutputDeviceID,
                    queue: queue,
                    sessionID: current.sessionID,
                    isHiResLossless: current.isHiResLossless,
                    isExplicit: current.isExplicit,
                    canSeek: current.canSeek,
                    canFavorite: current.canFavorite,
                    canRepeat: current.canRepeat,
                    canShuffle: current.canShuffle
                )

            } else {

                updated = copyPlayback(
                    current,
                    elapsed: 0,
                    clockAnchorEpoch: nowEpoch,
                    playbackRate: current.isPlaying ? 1.0 : 0.0,
                    discontinuitySequence: nextSeq
                )

            }

        case .previousTrack:
            let effectiveElapsed: Double
            if let timeline = state.media.playbackTimeline,
               let fraction = timeline.fraction(at: nil, now: Date(timeIntervalSince1970: nowEpoch))
            {

                effectiveElapsed = fraction * current.duration

            } else {

                effectiveElapsed = current.elapsed

            }
            if effectiveElapsed < 3.0, let previous = state.media.trackHistory.popLast() {

                let currentAsQueueItem = MediaQueueItem(
                    id: current.trackID ?? "sim-prev-\(nextSeq)",
                    title: current.title,
                    artist: current.artist,
                    album: current.album,
                    duration: current.duration
                )
                let restoredQueue = [currentAsQueueItem] + (current.queue ?? [])
                updated = copyPlayback(
                    previous,
                    isPlaying: current.isPlaying,
                    elapsed: 0,
                    clockAnchorEpoch: nowEpoch,
                    playbackRate: current.isPlaying ? 1.0 : 0.0,
                    discontinuitySequence: nextSeq,
                    isShuffled: current.isShuffled,
                    queue: restoredQueue
                )

            } else {

                updated = copyPlayback(
                    current,
                    elapsed: 0,
                    clockAnchorEpoch: nowEpoch,
                    playbackRate: current.isPlaying ? 1.0 : 0.0,
                    discontinuitySequence: nextSeq
                )

            }
        }

        let result = MediaCommandResult(
            requestID: requestID,
            status: .confirmed,
            activeTrackID: updated.trackID,
            confirmedSnapshot: updated
        )
        broadcastNativeMediaUpdate(updated, result: result, pluginID: pluginID)
        onNativeControlAudit(pluginID, "action.\(command.rawValue)", true)
        return result

    }

    /// Applies an explicit Boolean value for a native simulator-only media toggle (`.favorite` or `.shuffle`)
    /// without mutating unrelated track fields or touching any external media player.
    @discardableResult
    public func performNativeToggle(
        _ control: MacHooNativeToggle,
        desiredValue: Bool,
        for pluginID: String
    ) -> MediaCommandResult {

        reconcileWithServer()
        let requestID = "sim-native-\(control.rawValue)-\(UUID().uuidString.prefix(8))"
        guard hasEffectiveMediaControlGrant(for: pluginID) else {

            onNativeControlAudit(pluginID, "toggle.\(control.rawValue)", false)
            return MediaCommandResult(
                requestID: requestID,
                status: .rejected,
                reason: "Missing effective mediaControl grant."
            )

        }

        let state = pluginState(for: pluginID)
        guard let current = state.media.latestSnapshot else {

            onNativeControlAudit(pluginID, "toggle.\(control.rawValue)", false)
            return MediaCommandResult(
                requestID: requestID,
                status: .rejected,
                reason: "No active simulated media session."
            )

        }

        let updated: MediaPlaybackSnapshot
        switch control {
        case .favorite:
            guard current.canFavorite != false else {

                onNativeControlAudit(pluginID, "toggle.favorite", false)
                return MediaCommandResult(
                    requestID: requestID,
                    status: .rejected,
                    reason: "Current simulated track does not support favorite updates."
                )

            }
            updated = copyPlayback(current, isFavorite: desiredValue)

        case .shuffle:
            guard current.canShuffle != false else {

                onNativeControlAudit(pluginID, "toggle.shuffle", false)
                return MediaCommandResult(
                    requestID: requestID,
                    status: .rejected,
                    reason: "Current simulated session does not support shuffle updates."
                )

            }
            updated = copyPlayback(current, isShuffled: desiredValue)
        }

        let result = MediaCommandResult(
            requestID: requestID,
            status: .confirmed,
            activeTrackID: updated.trackID,
            confirmedSnapshot: updated
        )
        broadcastNativeMediaUpdate(updated, result: result, pluginID: pluginID)
        onNativeControlAudit(pluginID, "toggle.\(control.rawValue)", true)
        return result

    }

    // MARK: - Internal Session & Observation Management

    func pluginState(for pluginID: String) -> SimulatorPluginBindingState {

        if let existing = statesByPluginID[pluginID] { return existing }
        let created = SimulatorPluginBindingState()
        statesByPluginID[pluginID] = created
        return created

    }

    private func existingOrEmptyState(for pluginID: String) -> SimulatorPluginBindingState {

        statesByPluginID[pluginID] ?? unconnectedState

    }

    private func reconcileIfNeeded() {

        if needsReconcile || !isObservingServer {

            reconcileWithServer()

        }

    }

    func reconcileWithServer() {

        needsReconcile = false
        let connected = server.connectedPlugins
        let connectedIDs = Set(connected.map(\.pluginID))

        // Clear any plugin that disconnected or was evicted during hot-reload so zero data leaks.
        for existingID in Array(statesByPluginID.keys) where !connectedIDs.contains(existingID) {

            statesByPluginID[existingID]?.resetForNewSession(nil, grants: nil)
            statesByPluginID.removeValue(forKey: existingID)

        }

        for plugin in connected {

            let token = SimulatorPluginBindingState.SessionToken(
                connectedAt: plugin.connectedAt,
                launchGeneration: plugin.launchGeneration,
                processID: plugin.processID,
                clientVersion: plugin.clientVersion
            )
            let state = pluginState(for: plugin.pluginID)
            if state.sessionToken != token {

                state.resetForNewSession(token, grants: plugin.grantedPermissions)

            } else {

                state.reconcileGrants(plugin.grantedPermissions)

            }

        }

    }

    private func armConnectedPluginsObservation() {

        guard isObservingServer else { return }
        let token = observationGeneration
        withObservationTracking {
            _ = server.connectedPlugins
        } onChange: { [weak self] in
            // `onChange` fires synchronously inside `willSet` of `connectedPlugins`.
            // If an earlier mutation already flagged `needsReconcile`, reconcile the post-mutation
            // intermediate state right now so back-to-back revoke->regrant cannot skip wiping data.
            MainActor.assumeIsolated {
                guard let self, self.isObservingServer, self.observationGeneration == token else { return }
                if self.needsReconcile {

                    self.reconcileWithServer()

                }
                self.needsReconcile = true
                self.armConnectedPluginsObservation()
                Task { @MainActor [weak self] in
                    guard let self, self.isObservingServer, self.observationGeneration == token else { return }
                    self.reconcileIfNeeded()
                }
            }
        }

    }

    private func matchingPlugins(for targetPluginID: String?) -> [ConnectedIPCPlugin] {

        let connected = server.connectedPlugins
        guard let targetPluginID else { return connected }
        return connected.filter { $0.pluginID == targetPluginID }

    }

    private func broadcastNativeMediaUpdate(
        _ snapshot: MediaPlaybackSnapshot,
        result: MediaCommandResult,
        pluginID: String
    ) {

        // Target strictly `pluginID` so simulator-only transport controls never leak to sibling plugins.
        if let mediaEvent = try? HostEventPayload.encode(
            kind: .mediaPlayback,
            value: snapshot,
            targetPluginID: pluginID
        ) {

            onBroadcastEvent?(mediaEvent)

        }
        if let resultEvent = try? HostEventPayload.encode(
            kind: .mediaCommandResult,
            value: result,
            targetPluginID: pluginID
        ) {

            onBroadcastEvent?(resultEvent)

        }

    }

    private func copyPlayback(
        _ base: MediaPlaybackSnapshot,
        isPlaying: Bool? = nil,
        elapsed: TimeInterval? = nil,
        clockAnchorEpoch: Double? = nil,
        playbackRate: Double? = nil,
        discontinuitySequence: UInt64? = nil,
        isShuffled: Bool? = nil,
        isFavorite: Bool? = nil,
        queue: [MediaQueueItem]? = nil
    ) -> MediaPlaybackSnapshot {

        MediaPlaybackSnapshot(
            isPlaying: isPlaying ?? base.isPlaying,
            title: base.title,
            artist: base.artist,
            album: base.album,
            duration: base.duration,
            elapsed: elapsed ?? base.elapsed,
            artworkData: base.artworkData,
            artworkMotionReference: base.artworkMotionReference,
            trackID: base.trackID,
            clockAnchorEpoch: clockAnchorEpoch ?? base.clockAnchorEpoch,
            playbackRate: playbackRate ?? base.playbackRate,
            discontinuitySequence: discontinuitySequence ?? base.discontinuitySequence,
            isLossless: base.isLossless,
            isDolbyAtmos: base.isDolbyAtmos,
            repeatMode: base.repeatMode,
            isShuffled: isShuffled ?? base.isShuffled,
            isFavorite: isFavorite ?? base.isFavorite,
            volume: base.volume,
            activeOutputDeviceID: base.activeOutputDeviceID,
            queue: queue ?? base.queue,
            sessionID: base.sessionID,
            isHiResLossless: base.isHiResLossless,
            isExplicit: base.isExplicit,
            canSeek: base.canSeek,
            canFavorite: base.canFavorite,
            canRepeat: base.canRepeat,
            canShuffle: base.canShuffle
        )

    }

    // MARK: - Locale-Aware Formatting Helpers

    private static func formatPercentage(_ wholePercent: Int, locale: Locale) -> String {

        let clamped = max(0, min(100, wholePercent))
        return clamped.formatted(.percent.locale(locale))

    }

    private static func formatTemperature(_ value: Double, unit: UnitTemperature, locale: Locale) -> String {

        let clamped = min(max(value, -200), 200).rounded()
        return Measurement(value: clamped, unit: unit).formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
            .locale(locale)
        )

    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {

        let clamped = seconds.isFinite ? Int(min(max(0, seconds), 86_400)) : 0
        return String(format: "%d:%02d", clamped / 60, clamped % 60)

    }

    private static func deviceSymbol(for kind: String) -> String {

        switch kind.lowercased() {
        case "headphones", "earbuds", "audio": "headphones"
        case "keyboard": "keyboard"
        case "mouse": "computermouse"
        case "trackpad": "rectangle.and.hand.point.up.left"
        case "usb", "thunderbolt", "dock": "cable.connector"
        default: "desktopcomputer"
        }

    }

}

// MARK: - SwiftUI Environment Key

extension EnvironmentValues {

    @Entry var simulatorBindingStore: SimulatorBindingStore?

}
