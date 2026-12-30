import Foundation
import MacHooSDK

/// Controllable `HostCapabilities` test double recording every capability call made by a plugin.
@MainActor
public final class MockHostCapabilities: HostCapabilities {

    /// Underlying mutable capability implementation.
    public let backing = DefaultHostCapabilities()

    /// Recorded `(requestID, actionID)` pairs sent to `notifications.respond(to:actionID:)`.
    public private(set) var notificationResponses: [(requestID: String, actionID: String)] = []

    /// Recorded file URLs passed to `transfer.revealFile(at:)`.
    public private(set) var revealedFileURLs: [URL] = []

    /// Recorded media commands passed to `media.sendTransportCommand(_:)`.
    public private(set) var sentMediaCommands: [MediaTransportCommand] = []

    /// Recorded haptic feedback styles passed to `haptics.play(_:)`.
    public private(set) var playedHaptics: [HapticFeedbackStyle] = []

    public var system: any SystemEventsCapability { backing }
    public var notifications: any NotificationBridgeCapability { backing }
    public var transfer: any TransferCapability { backing }
    public var media: any MediaCapability { backing }
    public var weather: any WeatherCapability { backing }
    public var haptics: any HapticsCapability { backing }

    public init() {

        backing.onRespondToRequest = { [weak self] requestID, actionID in
            self?.notificationResponses.append((requestID: requestID, actionID: actionID))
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

    public func resetRecordedCalls() {

        notificationResponses.removeAll()
        revealedFileURLs.removeAll()
        sentMediaCommands.removeAll()
        playedHaptics.removeAll()

    }

}
