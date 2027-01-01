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

// MARK: - Stay-Awake Operation Serializer & Confirmed-Grant Ledger

/// Serializes stay-awake acquire/release operations per `(provider, assertionID)` in FIFO order
/// and tracks only confirmed non-throwing grants.
///
/// Serialization prevents a stale session's late compensating release from cancelling a newer
/// session's assertion sharing the same identifier. Tracking confirmed grants separately prevents
/// adopting an optimistic `activeAssertion` left behind by a throwing hook on pinned `MacHooSDK`.
@MainActor
internal final class FocusPulseStayAwakeCoordinator {

    // MARK: - Nested Types

    fileprivate struct Key: Hashable {

        let providerID: ObjectIdentifier
        let assertionID: String

    }

    internal struct OperationToken {

        fileprivate let key: Key

    }

    private struct WeakProviderRef {

        weak var value: (any SleepAssertionCapability)?

    }

    // MARK: - Shared Instance

    static let shared = FocusPulseStayAwakeCoordinator()

    // MARK: - Properties

    private var lockedKeys: Set<Key> = []
    private var waiters: [Key: [CheckedContinuation<Void, Never>]] = [:]
    private var confirmedGrants: [Key: WeakProviderRef] = [:]

    // MARK: - Serialization

    /// Acquires exclusive FIFO ownership for `(provider, assertionID)` until `endOperation(_:)` is called.
    func beginOperation(
        for provider: any SleepAssertionCapability,
        assertionID: String
    ) async -> OperationToken {

        let key = Key(providerID: ObjectIdentifier(provider), assertionID: assertionID)

        if lockedKeys.contains(key) {

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                waiters[key, default: []].append(continuation)
            }

        } else {

            lockedKeys.insert(key)

        }

        return OperationToken(key: key)

    }

    /// Releases exclusive FIFO ownership for `token` and wakes the next queued operation, if any.
    func endOperation(_ token: OperationToken) {

        let key = token.key

        if var queue = waiters[key], !queue.isEmpty {

            let next = queue.removeFirst()
            if queue.isEmpty {

                waiters.removeValue(forKey: key)

            } else {

                waiters[key] = queue

            }
            // Keep `key` in `lockedKeys` while handing the slot directly to the next FIFO waiter.
            next.resume()

        } else {

            lockedKeys.remove(key)

        }

    }

    // MARK: - Confirmed Grant Tracking

    /// Records that `acquireAssertion` returned successfully for `(provider, assertionID)`.
    func markConfirmedGrant(for provider: any SleepAssertionCapability, assertionID: String) {

        pruneDeadProviders()
        let key = Key(providerID: ObjectIdentifier(provider), assertionID: assertionID)
        confirmedGrants[key] = WeakProviderRef(value: provider)

    }

    /// Clears any confirmed grant record for `(provider, assertionID)` on denial, error, or release.
    func clearConfirmedGrant(for provider: any SleepAssertionCapability, assertionID: String) {

        let key = Key(providerID: ObjectIdentifier(provider), assertionID: assertionID)
        confirmedGrants.removeValue(forKey: key)
        pruneDeadProviders()

    }

    /// Returns `true` only when a previous `acquireAssertion` completed without throwing and has not been released.
    func hasConfirmedGrant(for provider: any SleepAssertionCapability, assertionID: String) -> Bool {

        pruneDeadProviders()
        let key = Key(providerID: ObjectIdentifier(provider), assertionID: assertionID)
        guard let ref = confirmedGrants[key], let liveProvider = ref.value else {

            return false

        }

        return liveProvider === provider

    }

    private func pruneDeadProviders() {

        confirmedGrants = confirmedGrants.filter { $0.value.value != nil }

    }

}

// MARK: - Typed Push Service Client

/// Bridges host-mediated `MacHooSDK` typed capabilities onto `FocusPulseState` using push-only
/// `MacHooSignal` subscriptions with explicit cancellation and late-acquire compensation on teardown.
///
/// Zero polling timers or per-frame loops are allocated; initial state is read synchronously on
/// `connect(in:state:adoptHostAssertion:onTelemetryUpdated:)`, and subsequent updates arrive only
/// when host signals emit.
@MainActor
public final class FocusPulseServiceClient {

    // MARK: - Constants

    /// Identifier used when acquiring and releasing host-managed stay-awake assertions.
    public static let stayAwakeAssertionID = "dev.machoo.example.focus-pulse.session"

    // MARK: - Properties

    /// Owned `MacHooSubscription` tokens cancelled explicitly on `disconnectAll(state:)`.
    private var subscriptions: [MacHooSubscription] = []

    /// Active host capabilities reference used during teardown cleanup.
    private weak var boundCapabilities: (any HostCapabilities)?

    /// Tracks whether this client currently holds a confirmed stay-awake assertion.
    private var holdsStayAwakeAssertion = false

    /// Monotonic generation incremented on every connect and teardown to detect stale async completions.
    private var sessionGeneration: UInt64 = 0

    /// Indicates whether the current session is active and eligible to publish or retain assertions.
    private var isSessionActive = false

    /// Counts currently suspended `acquireAssertion` calls belonging to this client.
    private var pendingAcquireCount = 0

    private let stayAwakeCoordinator = FocusPulseStayAwakeCoordinator.shared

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
    /// leaves duplicate listeners behind. Only a confirmed stay-awake grant is ever adopted.
    ///
    /// - Parameters:
    ///   - context: Scoped `MacHooHostContext` supplying typed `capabilities`.
    ///   - state: Shared observable state updated on initial read and each subsequent push event.
    ///   - adoptHostAssertion: Pass `true` to adopt an already confirmed host assertion matching `stayAwakeAssertionID`.
    ///   - onTelemetryUpdated: Callback invoked whenever a push update mutates telemetry so the plugin can republish.
    public func connect(
        in context: any MacHooHostContext,
        state: FocusPulseState,
        adoptHostAssertion: Bool = true,
        onTelemetryUpdated: @escaping @MainActor () -> Void
    ) {

        disconnectAll(state: state)

        sessionGeneration &+= 1
        let activeGeneration = sessionGeneration
        isSessionActive      = true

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

        // Pinned MacHooSDK sets `activeAssertion` before awaiting `onAcquireSleepAssertion`, so a
        // denied or throwing hook leaves `activeAssertion` populated. Require a confirmed grant
        // receipt before adopting it across reconnect, enable, or hot swap.
        let confirmedOnHost = stayAwakeCoordinator.hasConfirmedGrant(
            for: capabilities.sleepAssertion,
            assertionID: Self.stayAwakeAssertionID
        )
        if adoptHostAssertion,
           confirmedOnHost,
           let assertion = capabilities.sleepAssertion.activeAssertion,
           assertion.assertionID == Self.stayAwakeAssertionID
        {

            initial.stayAwakeActive = true
            holdsStayAwakeAssertion = true

        } else {

            initial.stayAwakeActive = false
            holdsStayAwakeAssertion = false

        }

        state.telemetry                        = initial
        state.didCancelSubscriptionsOnTeardown = false

        let focusSub = capabilities.focus.onFocusChanged.connect { [weak self, weak state] snapshot in
            guard let self, let state, self.isSessionActive, self.sessionGeneration == activeGeneration else { return }
            Self.apply(snapshot, to: &state.telemetry)
            state.telemetry.focusUpdateCount    += 1
            state.telemetry.receivedUpdateCount += 1
            onTelemetryUpdated()
        }

        let appSub = capabilities.activeApp.onActiveAppChanged.connect { [weak self, weak state] snapshot in
            guard let self, let state, self.isSessionActive, self.sessionGeneration == activeGeneration else { return }
            Self.apply(snapshot, to: &state.telemetry)
            state.telemetry.activeAppUpdateCount += 1
            state.telemetry.receivedUpdateCount  += 1
            onTelemetryUpdated()
        }

        let batterySub = capabilities.system.onBatteryChanged.connect { [weak self, weak state] snapshot in
            guard let self, let state, self.isSessionActive, self.sessionGeneration == activeGeneration else { return }
            Self.apply(snapshot, to: &state.telemetry)
            state.telemetry.batteryUpdateCount  += 1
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

        let sleepSub = capabilities.system.onDisplaySleepChanged.connect { [weak self, weak state] isAsleep in
            guard let self, let state, self.isSessionActive, self.sessionGeneration == activeGeneration else { return }
            state.telemetry.isDisplayAsleep         = isAsleep
            state.telemetry.displaySleepUpdateCount += 1
            state.telemetry.receivedUpdateCount     += 1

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
    /// Operations targeting the same `(provider, assertionID)` execute in strict FIFO order. If
    /// `tearDown(state:)` runs while an acquisition is suspended, a late success is compensated
    /// immediately against its original provider before releasing the FIFO turn so a newer session's
    /// assertion can never be released by stale cleanup.
    ///
    /// - Parameters:
    ///   - enabled: `true` to acquire a display stay-awake assertion; `false` to release it.
    ///   - reason: Human-readable reason surfaced in host power diagnostics.
    ///   - context: Active host context mediating the capability call.
    ///   - state: Shared observable state updated upon confirmed completion.
    ///
    /// - Returns: `true` when the transition committed to the still-active session; `false` when the
    ///   session was deactivated before completion and the call was ignored or compensated.
    ///
    /// - Throws: `FocusPulseServiceError` or any error thrown by the host capability provider while active.
    @discardableResult
    public func setStayAwake(
        enabled: Bool,
        reason: String,
        in context: any MacHooHostContext,
        state: FocusPulseState
    ) async throws -> Bool {

        let expectedGeneration = sessionGeneration
        guard isSessionActive else { return false }

        // Capture the original provider strongly across `await` so late compensation still reaches
        // the exact provider even after `tearDown(state:)` drops `boundCapabilities`.
        let originalProvider = context.capabilities.sleepAssertion
        let assertionID      = Self.stayAwakeAssertionID

        let token = await stayAwakeCoordinator.beginOperation(for: originalProvider, assertionID: assertionID)
        defer { stayAwakeCoordinator.endOperation(token) }

        guard isSessionActive, sessionGeneration == expectedGeneration else {

            return false

        }

        if enabled {

            let assertion = SleepAssertionState(
                assertionID: assertionID,
                mode: .display,
                reason: reason
            )

            pendingAcquireCount += 1
            defer { pendingAcquireCount -= 1 }

            do {

                try await originalProvider.acquireAssertion(assertion)

            } catch {

                // Clear any confirmed receipt because pinned MacHooSDK writes `activeAssertion`
                // optimistically before awaiting the throwing hook.
                stayAwakeCoordinator.clearConfirmedGrant(for: originalProvider, assertionID: assertionID)
                if isSessionActive, sessionGeneration == expectedGeneration {

                    holdsStayAwakeAssertion         = false
                    state.telemetry.stayAwakeActive = false
                    throw error

                }
                return false

            }

            guard isSessionActive, sessionGeneration == expectedGeneration else {

                // Session was deactivated while `acquireAssertion` was suspended: compensate
                // immediately against the original provider while still holding the FIFO slot.
                stayAwakeCoordinator.clearConfirmedGrant(for: originalProvider, assertionID: assertionID)
                try? await originalProvider.releaseAssertion(id: assertionID)
                return false

            }

            stayAwakeCoordinator.markConfirmedGrant(for: originalProvider, assertionID: assertionID)
            holdsStayAwakeAssertion         = true
            state.telemetry.stayAwakeActive = true
            return true

        } else {

            stayAwakeCoordinator.clearConfirmedGrant(for: originalProvider, assertionID: assertionID)
            try await originalProvider.releaseAssertion(id: assertionID)

            guard isSessionActive, sessionGeneration == expectedGeneration else {

                holdsStayAwakeAssertion = false
                return false

            }

            holdsStayAwakeAssertion         = false
            state.telemetry.stayAwakeActive = false
            return true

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
    /// transactions on mounted layers, and releases any confirmed stay-awake assertion.
    ///
    /// If an acquisition is currently suspended in flight, `tearDown(state:)` invalidates the
    /// session generation immediately without deadlocking; the suspended acquisition holds the FIFO
    /// slot and compensates against its original provider as soon as it resumes.
    ///
    /// - Parameter state: Optional observable state updated to reflect zero remaining subscriptions.
    public func tearDown(state: FocusPulseState?) async {

        sessionGeneration &+= 1
        isSessionActive     = false

        disconnectAll(state: state)
        state?.motionInspector.cancelAllAnimations()

        let providerToRelease = boundCapabilities?.sleepAssertion
        let shouldReleaseNow  = holdsStayAwakeAssertion && pendingAcquireCount == 0

        holdsStayAwakeAssertion          = false
        boundCapabilities                = nil
        state?.telemetry.stayAwakeActive = false

        if shouldReleaseNow, let providerToRelease {

            let assertionID = Self.stayAwakeAssertionID
            let token       = await stayAwakeCoordinator.beginOperation(
                for: providerToRelease,
                assertionID: assertionID
            )
            defer { stayAwakeCoordinator.endOperation(token) }

            stayAwakeCoordinator.clearConfirmedGrant(for: providerToRelease, assertionID: assertionID)
            // Best-effort release during teardown so a failing host transport never aborts cleanup.
            try? await providerToRelease.releaseAssertion(id: assertionID)

        }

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
