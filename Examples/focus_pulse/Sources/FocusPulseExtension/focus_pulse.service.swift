import Foundation
import MacHooSDK

// MARK: - Service Errors

/// Represents structured permission and runtime failures surfaced by host capability calls.
public enum FocusPulseServiceError: Error, Sendable, Hashable, LocalizedError {

    /// The host denied or revoked a required capability permission.
    case permissionDenied(permission: PluginPermission, reason: String)

    /// A capability command failed transiently or due to unavailable host backing.
    case capabilityUnavailable(capability: String, reason: String)

    /// Returns a clear user-facing diagnostic message.
    public var errorDescription: String? {

        switch self {
        case .permissionDenied(let permission, let reason):
            return "\(permission.displayName) permission denied: \(reason)"
        case .capabilityUnavailable(let capability, let reason):
            return "\(capability) unavailable: \(reason)"
        }

    }

}

// MARK: - Typed Push Service Client

/// Bridges host-mediated `MacHooSDK` typed capabilities onto `FocusPulseState` using push-only
/// `MacHooSignal` subscriptions with explicit cancellation on teardown.
///
/// Zero polling timers or per-frame loops are allocated; initial state is read synchronously on
/// `connect(in:state:onTelemetryUpdated:)`, and subsequent updates arrive only when host signals emit.
@MainActor
public final class FocusPulseServiceClient {

    // MARK: - Constants

    /// Identifier used when acquiring and releasing host-managed stay-awake assertions.
    public static let stayAwakeAssertionID = "dev.machoo.example.focus-pulse.session"

    // MARK: - Properties

    /// Owned `MacHooSubscription` tokens cancelled explicitly on `disconnectAll()`.
    private var subscriptions: [MacHooSubscription] = []

    /// Active host capabilities reference used during teardown cleanup.
    private weak var boundCapabilities: (any HostCapabilities)?

    /// Tracks whether this client currently owns a stay-awake assertion that must be released on teardown.
    private var holdsStayAwakeAssertion = false

    /// Number of live push subscriptions currently connected.
    public var activeSubscriptionCount: Int {

        subscriptions.count

    }

    // MARK: - Lifecycle

    /// Creates an idle service client with no active subscriptions.
    public init() {}

    // MARK: - Connection & Initial Snapshot

    /// Reads the initial capability snapshots and subscribes to live push updates.
    ///
    /// Calling `connect(...)` disconnects any prior subscriptions first so re-activation never
    /// leaves duplicate listeners behind.
    ///
    /// - Parameters:
    ///   - context: Scoped `MacHooHostContext` supplying typed `capabilities`.
    ///   - state: Shared observable state updated on initial read and each subsequent push event.
    ///   - onTelemetryUpdated: Callback invoked whenever a push update mutates telemetry so the plugin can republish.
    public func connect(
        in context: any MacHooHostContext,
        state: FocusPulseState,
        adoptHostAssertion: Bool = true,
        onTelemetryUpdated: @escaping @MainActor () -> Void
    ) {

        disconnectAll(state: state)

        let capabilities = context.capabilities
        boundCapabilities = capabilities

        var initial = FocusServiceTelemetry(hasInitialSnapshot: true)

        if let focus = capabilities.focus.currentFocus {

            apply(focus, to: &initial)

        }

        if let app = capabilities.activeApp.currentApp {

            apply(app, to: &initial)

        }

        if let battery = capabilities.system.battery {

            apply(battery, to: &initial)

        }

        initial.isDisplayAsleep = capabilities.system.isDisplayAsleep

        if adoptHostAssertion,
           let assertion = capabilities.sleepAssertion.activeAssertion,
           assertion.assertionID == Self.stayAwakeAssertionID
        {

            initial.stayAwakeActive = true
            holdsStayAwakeAssertion = true

        } else {

            initial.stayAwakeActive = holdsStayAwakeAssertion

        }

        state.telemetry                        = initial
        state.didCancelSubscriptionsOnTeardown = false

        let focusSub = capabilities.focus.onFocusChanged.connect { [weak state] snapshot in
            guard let state else { return }
            Self.apply(snapshot, to: &state.telemetry)
            state.telemetry.receivedUpdateCount += 1
            onTelemetryUpdated()
        }

        let appSub = capabilities.activeApp.onActiveAppChanged.connect { [weak state] snapshot in
            guard let state else { return }
            Self.apply(snapshot, to: &state.telemetry)
            state.telemetry.receivedUpdateCount += 1
            onTelemetryUpdated()
        }

        let batterySub = capabilities.system.onBatteryChanged.connect { [weak state] snapshot in
            guard let state else { return }
            Self.apply(snapshot, to: &state.telemetry)
            state.telemetry.receivedUpdateCount += 1

            if state.settings.autoPauseOnLowPower && snapshot.isLowPowerMode && state.phase == .pulsing {

                state.phase = .paused
                state.recordFeedback(
                    actionID: "lowPowerAutoPause",
                    outcome: .info,
                    message: "Paused automatically in Low Power Mode (\(snapshot.percentage)%)"
                )

            }

            onTelemetryUpdated()
        }

        let sleepSub = capabilities.system.onDisplaySleepChanged.connect { [weak state] isAsleep in
            guard let state else { return }
            state.telemetry.isDisplayAsleep = isAsleep
            state.telemetry.receivedUpdateCount += 1

            if isAsleep {

                // Immediately halt any in-flight Core Animation transactions when displays sleep.
                state.motionInspector.cancelAllAnimations()
                state.recordFeedback(
                    actionID: "displaySleep",
                    outcome: .info,
                    message: "Display asleep — layer animations paused"
                )

            } else {

                state.recordFeedback(
                    actionID: "displayWake",
                    outcome: .info,
                    message: "Display awake — Core Animation ready"
                )

            }

            onTelemetryUpdated()
        }

        subscriptions                 = [focusSub, appSub, batterySub, sleepSub]
        state.activeSubscriptionCount = subscriptions.count

    }

    // MARK: - Typed Capability Actions

    /// Requests or releases a host-mediated stay-awake assertion and updates `state.telemetry`.
    ///
    /// - Parameters:
    ///   - enabled: `true` to acquire a display stay-awake assertion; `false` to release it.
    ///   - reason: Human-readable reason surfaced in host power diagnostics.
    ///   - context: Active host context mediating the capability call.
    ///   - state: Shared observable state updated upon confirmed completion.
    ///
    /// - Throws: `FocusPulseServiceError` or any error thrown by the host capability provider.
    public func setStayAwake(
        enabled: Bool,
        reason: String,
        in context: any MacHooHostContext,
        state: FocusPulseState
    ) async throws {

        if enabled {

            let assertion = SleepAssertionState(
                assertionID: Self.stayAwakeAssertionID,
                mode: .display,
                reason: reason
            )
            try await context.capabilities.sleepAssertion.acquireAssertion(assertion)
            holdsStayAwakeAssertion        = true
            state.telemetry.stayAwakeActive = true

        } else {

            try await context.capabilities.sleepAssertion.releaseAssertion(id: Self.stayAwakeAssertionID)
            holdsStayAwakeAssertion        = false
            state.telemetry.stayAwakeActive = false

        }

    }

    /// Plays a tactile feedback pattern when `state.settings.hapticsEnabled` is `true`.
    ///
    /// - Parameters:
    ///   - style: Semantic haptic feedback pattern to request.
    ///   - context: Active host context supplying `capabilities.haptics`.
    ///   - state: Shared observable state supplying the haptics preference.
    /// - Returns: The haptic style that was played, or `nil` when haptics are disabled.
    @discardableResult
    public func playHapticIfEnabled(
        _ style: HapticFeedbackStyle,
        in context: any MacHooHostContext,
        state: FocusPulseState
    ) -> HapticFeedbackStyle? {

        guard state.settings.hapticsEnabled else { return nil }
        context.capabilities.haptics.play(style)
        return style

    }

    // MARK: - Teardown & Cancellation

    /// Disconnects every active `MacHooSubscription` synchronously, cancels active Core Animation
    /// transactions on mounted layers, and releases any held stay-awake assertion.
    ///
    /// - Parameter state: Optional observable state updated to reflect zero remaining subscriptions.
    public func tearDown(state: FocusPulseState?) async {

        disconnectAll(state: state)
        state?.motionInspector.cancelAllAnimations()

        if holdsStayAwakeAssertion, let capabilities = boundCapabilities {

            holdsStayAwakeAssertion = false
            // Best-effort release during teardown so a failing host transport never aborts cleanup.
            try? await capabilities.sleepAssertion.releaseAssertion(id: Self.stayAwakeAssertionID)

        }

        state?.telemetry.stayAwakeActive = false
        boundCapabilities                = nil

    }

    /// Synchronously disconnects every owned `MacHooSubscription` token.
    ///
    /// - Parameter state: Optional observable state updated to reflect zero connected subscriptions.
    public func disconnectAll(state: FocusPulseState?) {

        for subscription in subscriptions {

            subscription.disconnect()

        }

        subscriptions.removeAll()
        state?.activeSubscriptionCount          = 0
        state?.didCancelSubscriptionsOnTeardown = true

    }

    // MARK: - Private Snapshot Projection

    private func apply(_ snapshot: FocusStateSnapshot, to telemetry: inout FocusServiceTelemetry) {

        Self.apply(snapshot, to: &telemetry)

    }

    private func apply(_ snapshot: ActiveAppSnapshot, to telemetry: inout FocusServiceTelemetry) {

        Self.apply(snapshot, to: &telemetry)

    }

    private func apply(_ snapshot: SystemBatterySnapshot, to telemetry: inout FocusServiceTelemetry) {

        Self.apply(snapshot, to: &telemetry)

    }

    private static func apply(_ snapshot: FocusStateSnapshot, to telemetry: inout FocusServiceTelemetry) {

        telemetry.focusActive     = snapshot.isActive
        telemetry.focusName       = snapshot.isActive ? (snapshot.name ?? "Focus") : "Off"
        telemetry.focusSymbolName = snapshot.symbolName ?? (snapshot.isActive ? "moon.fill" : "moon")

    }

    private static func apply(_ snapshot: ActiveAppSnapshot, to telemetry: inout FocusServiceTelemetry) {

        telemetry.activeAppName     = snapshot.localizedName
        telemetry.activeAppBundleID = snapshot.bundleID

    }

    private static func apply(_ snapshot: SystemBatterySnapshot, to telemetry: inout FocusServiceTelemetry) {

        telemetry.batteryPercentage = snapshot.percentage
        telemetry.isCharging        = snapshot.isCharging
        telemetry.isLowPowerMode    = snapshot.isLowPowerMode

    }

}
