import Foundation
import MacHooSDK

/// Controllable `HostCapabilities` test double recording every capability call made by a plugin.
@MainActor
public final class MockHostCapabilities: HostCapabilities {

    /// Underlying mutable capability implementation.
    public let backing = DefaultHostCapabilities()

    /// Recorded `(requestID, actionID)` pairs sent to `notifications.respond(...)`.
    public private(set) var notificationResponses: [(requestID: String, actionID: String)] = []

    /// Recorded `(requestID, instanceToken, actionID)` tuples sent to `notifications.respond(...)`.
    public private(set) var notificationResponseTokens: [(requestID: String, instanceToken: String?, actionID: String)] = []

    /// Recorded file URLs passed to `transfer.revealFile(at:)`.
    public private(set) var revealedFileURLs: [URL] = []

    /// Recorded media commands passed to `media.sendTransportCommand(_:)`.
    public private(set) var sentMediaCommands: [MediaTransportCommand] = []

    /// Recorded haptic feedback styles passed to `haptics.play(_:)`.
    public private(set) var playedHaptics: [HapticFeedbackStyle] = []

    /// Number of times `vpn.refreshVPNStatus()` was invoked.
    public private(set) var vpnRefreshCount = 0

    /// Recorded volume UUIDs passed to `drives.ejectDrive(...)`.
    public private(set) var ejectedVolumeUUIDs: [String] = []

    /// Recorded `(volumeUUID, connectionToken)` pairs passed to `drives.ejectDrive(...)`.
    public private(set) var ejectedDriveRequests: [(volumeUUID: String, connectionToken: String?)] = []

    /// Recorded sleep assertions acquired via `sleepAssertion.acquireAssertion(_:)`.
    public private(set) var acquiredSleepAssertions: [SleepAssertionState] = []

    /// Recorded sleep assertion IDs released via `sleepAssertion.releaseAssertion(id:)`.
    public private(set) var releasedSleepAssertionIDs: [String] = []

    /// Recorded overlay presentation calls `(descriptor, metadata)`.
    public private(set) var presentedOverlays: [(descriptor: OverlaySurfaceDescriptor, metadata: [String: String])] = []

    /// Recorded overlay surface IDs dismissed via `overlay.dismissOverlay(id:)`.
    public private(set) var dismissedOverlayIDs: [String] = []

    /// Recorded clipboard texts written via `clipboard.writeText(_:)`.
    public private(set) var writtenClipboardTexts: [String] = []

    /// Recorded shortcut invocations `(name, input)`.
    public private(set) var runShortcutCalls: [(name: String, input: String?)] = []

    /// Recorded declarative surfaces published via `surfaces.publishSurface(_:)`.
    public private(set) var publishedSurfaces: [SurfaceUpsertPayload] = []

    /// Recorded contribution syncs via `surfaces.syncContributions(_:)`.
    public private(set) var syncedContributions: [ContributionSyncPayload] = []

    /// Recorded MCP tool results submitted via `surfaces.submitMCPResult(_:)`.
    public private(set) var submittedMCPResults: [MCPToolResultPayload] = []

    public var system: any SystemEventsCapability { backing }
    public var notifications: any NotificationBridgeCapability { backing }
    public var transfer: any TransferCapability { backing }
    public var media: any MediaCapability { backing }
    public var weather: any WeatherCapability { backing }
    public var haptics: any HapticsCapability { backing }
    public var vpn: any VPNCapability { backing }
    public var network: any NetworkCapability { backing }
    public var drives: any DriveCapability { backing }
    public var sleepAssertion: any SleepAssertionCapability { backing }
    public var overlay: any OverlayCapability { backing }
    public var clipboard: any ClipboardCapability { backing }
    public var activeApp: any ActiveAppCapability { backing }
    public var systemStats: any SystemStatsCapability { backing }
    public var calendar: any CalendarCapability { backing }
    public var focus: any FocusCapability { backing }
    public var audioDevice: any AudioDeviceCapability { backing }
    public var urlRoutes: any URLRouteCapability { backing }
    public var shortcuts: any ShortcutsCapability { backing }
    public var surfaces: any SurfacePublishingCapability { backing }

    public init() {

        backing.onRespondToRequestWithToken = { [weak self] requestID, instanceToken, actionID in
            self?.notificationResponses.append((requestID: requestID, actionID: actionID))
            self?.notificationResponseTokens.append((requestID: requestID, instanceToken: instanceToken, actionID: actionID))
        }
        backing.onRevealFile = { [weak self] url in
            self?.revealedFileURLs.append(url)
        }
        backing.onMediaCommand = { [weak self] command in
            self?.sentMediaCommands.append(command)
        }
        backing.onHaptic = { [weak self] style in
            self?.playedHaptics.append(style)
        }
        backing.onRefreshVPN = { [weak self] in
            self?.vpnRefreshCount += 1
        }
        backing.onEjectDriveWithToken = { [weak self] uuid, connectionToken in
            self?.ejectedVolumeUUIDs.append(uuid)
            self?.ejectedDriveRequests.append((volumeUUID: uuid, connectionToken: connectionToken))
        }
        backing.onAcquireSleepAssertion = { [weak self] state in
            self?.acquiredSleepAssertions.append(state)
        }
        backing.onReleaseSleepAssertion = { [weak self] id in
            self?.releasedSleepAssertionIDs.append(id)
        }
        backing.onPresentOverlay = { [weak self] descriptor, metadata in
            self?.presentedOverlays.append((descriptor: descriptor, metadata: metadata))
        }
        backing.onDismissOverlay = { [weak self] id in
            self?.dismissedOverlayIDs.append(id)
        }
        backing.onWriteClipboard = { [weak self] text in
            self?.writtenClipboardTexts.append(text)
        }
        backing.onRunShortcut = { [weak self] name, input in
            self?.runShortcutCalls.append((name: name, input: input))
        }
        backing.onPublishSurface = { [weak self] surface in
            self?.publishedSurfaces.removeAll { $0.pluginID == surface.pluginID && $0.surfaceID == surface.surfaceID && $0.kind == surface.kind }
            self?.publishedSurfaces.append(surface)
        }
        backing.onDismissSurface = { [weak self] surfaceID, kind in
            self?.publishedSurfaces.removeAll { entry in
                (surfaceID == nil || entry.surfaceID == surfaceID) && (kind == nil || entry.kind == kind)
            }
        }
        backing.onSyncContributions = { [weak self] payload in
            self?.syncedContributions.removeAll { $0.pluginID == payload.pluginID }
            self?.syncedContributions.append(payload)
        }
        backing.onSubmitMCPResult = { [weak self] result in
            self?.submittedMCPResults.append(result)
        }

    }

    public func simulateCapsLock(_ isEnabled: Bool, at date: Date = Date()) {

        backing.pushCapsLock(CapsLockEvent(isEnabled: isEnabled, observedAt: date))

    }

    public func simulateScreenLock(_ locked: Bool) {

        backing.pushScreenLock(locked)

    }

    public func simulateDisplaySleep(_ asleep: Bool) {

        backing.pushDisplaySleep(asleep)

    }

    public func simulateBattery(_ snapshot: SystemBatterySnapshot) {

        backing.pushBattery(snapshot)

    }

    public func simulateNotificationRequest(_ event: NotificationRequestEvent) {

        backing.pushNotificationRequest(event)

    }

    public func simulateNotificationCode(_ event: NotificationCodeEvent) {

        backing.pushNotificationCode(event)

    }

    public func simulateOutgoingTransfer(_ event: TransferEvent) {

        backing.pushOutgoingTransfer(event)

    }

    public func simulateMediaPlayback(_ snapshot: MediaPlaybackSnapshot?) {

        backing.pushMediaPlayback(snapshot)

    }

    public func simulateWeather(_ snapshot: WeatherSnapshot?) {

        backing.pushWeather(snapshot)

    }

    public func simulateVPN(_ snapshot: VPNSnapshot?) {

        backing.pushVPN(snapshot)

    }

    public func simulateNetwork(_ snapshot: NetworkStatusSnapshot) {

        backing.pushNetwork(snapshot)

    }

    public func simulateDriveEvent(_ event: MountedDriveEvent) {

        backing.pushDriveEvent(event)

    }

    public func simulateClipboard(_ entry: ClipboardEntrySnapshot) {

        backing.pushClipboard(entry)

    }

    public func simulateActiveApp(_ app: ActiveAppSnapshot) {

        backing.pushActiveApp(app)

    }

    public func simulateSystemStats(_ stats: SystemStatsSnapshot) {

        backing.pushSystemStats(stats)

    }

    public func simulateCalendar(_ events: [CalendarEventSummary]) {

        backing.pushCalendarEvents(events)

    }

    public func simulateFocus(_ focus: FocusStateSnapshot) {

        backing.pushFocus(focus)

    }

    public func simulateAudioDevice(_ audio: AudioDeviceSnapshot) {

        backing.pushAudioDevice(audio)

    }

    public func simulateFileDrop(_ event: ShelfFileDropEvent) {

        backing.pushFileDrop(event)

    }

    public func simulateURLRoute(_ event: URLRouteEvent) {

        backing.pushURLRoute(event)

    }

    public func simulateMCPInvocation(_ event: MCPToolInvocationEvent) {

        backing.pushMCPInvocation(event)

    }

    public func resetRecordedCalls() {

        notificationResponses.removeAll()
        notificationResponseTokens.removeAll()
        revealedFileURLs.removeAll()
        sentMediaCommands.removeAll()
        playedHaptics.removeAll()
        vpnRefreshCount = 0
        ejectedVolumeUUIDs.removeAll()
        ejectedDriveRequests.removeAll()
        acquiredSleepAssertions.removeAll()
        releasedSleepAssertionIDs.removeAll()
        presentedOverlays.removeAll()
        dismissedOverlayIDs.removeAll()
        writtenClipboardTexts.removeAll()
        runShortcutCalls.removeAll()
        publishedSurfaces.removeAll()
        syncedContributions.removeAll()
        submittedMCPResults.removeAll()

    }

}
