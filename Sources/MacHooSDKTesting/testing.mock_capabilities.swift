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

    /// Recorded continuous system control updates `(kind, value)`.
    public private(set) var setSystemControlLevels: [(kind: SystemControlKind, value: Double)] = []

    /// Recorded discrete system control steps `(kind, delta)`.
    public private(set) var steppedSystemControls: [(kind: SystemControlKind, delta: Int)] = []

    /// Number of `systemControls.toggleMute()` calls recorded.
    public private(set) var toggleMuteCount = 0

    /// Recorded native capture triggers via `systemControls.triggerCapture(_:)`.
    public private(set) var triggeredCaptures: [SystemCaptureMode] = []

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
    public var systemControls: any SystemControlCapability { backing }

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
        backing.onSetSystemControlLevel = { [weak self] kind, value in
            self?.setSystemControlLevels.append((kind: kind, value: value))
        }
        backing.onStepSystemControl = { [weak self] kind, delta in
            self?.steppedSystemControls.append((kind: kind, delta: delta))
        }
        backing.onToggleMute = { [weak self] in
            self?.toggleMuteCount += 1
        }
        backing.onTriggerCapture = { [weak self] mode in
            self?.triggeredCaptures.append(mode)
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

    public func simulateSystemControlLevels(_ levels: SystemControlLevels) {

        backing.pushSystemControlLevels(levels)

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
        setSystemControlLevels.removeAll()
        steppedSystemControls.removeAll()
        toggleMuteCount = 0
        triggeredCaptures.removeAll()

    }

}
