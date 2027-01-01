import Foundation

// MARK: - Transitions & Event Operators

/// Pairs the prior observed value with a newly emitted value across an event transition.
public struct MacHooTransition<Value: Sendable>: Sendable {

    // MARK: - Properties

    /// The previously observed value, or `nil` when no prior value existed.
    public let previous: Value?

    /// The newly observed value.
    public let current: Value

    // MARK: - Lifecycle

    /// Creates a transition pairing a prior value with a newly observed value.
    ///
    /// - Parameters:
    ///   - previous: The prior value, or `nil` when unobserved.
    ///   - current: The newly emitted value.
    public init(previous: Value?, current: Value) {

        self.previous = previous
        self.current  = current

    }

}

extension MacHooTransition: Equatable where Value: Equatable {}
extension MacHooTransition: Hashable where Value: Hashable {}

public extension MacHooEvents {

    /// Pairs each future value with the immediately preceding value observed on this stream.
    ///
    /// - Parameter initial: An optional seed value used as `previous` for the first emission.
    ///
    /// - Returns: A lazy stream of `MacHooTransition` values.
    func transitions(initial: Value? = nil) -> MacHooEvents<MacHooTransition<Value>> {

        let upstream = self
        return MacHooEvents<MacHooTransition<Value>>(owner: upstream.owner) { receive in

            var prior = initial
            return upstream.subscribe { next in

                // Update state before delivering so reentrant emissions observe the latest value.
                let old = prior
                prior = .some(next)
                receive(MacHooTransition(previous: old, current: next))

            }

        }

    }

    /// Emits a value whenever `predicate` transitions from `false` to `true` across future events.
    ///
    /// - Parameters:
    ///   - initial: Whether the condition is already satisfied before subscription; defaults to `false`.
    ///   - predicate: Condition evaluated for each incoming event.
    ///
    /// - Returns: A lazy edge-triggered event stream.
    func crossing(
        initial: Bool = false,
        where predicate: @escaping @MainActor (Value) -> Bool
    ) -> MacHooEvents<Value> {

        let upstream = self
        return MacHooEvents(owner: upstream.owner) { receive in

            var wasMatching = initial
            return upstream.subscribe { next in

                let previouslyMatched = wasMatching
                let nowMatches        = predicate(next)
                wasMatching           = nowMatches
                guard !previouslyMatched, nowMatches else { return }
                receive(next)

            }

        }

    }

    /// Emits a value whenever `predicate` transitions from `true` to `false` across future events.
    ///
    /// - Parameters:
    ///   - initial: Whether the condition is already satisfied before subscription; defaults to `false`.
    ///   - predicate: Condition evaluated for each incoming event.
    ///
    /// - Returns: A lazy edge-triggered event stream.
    func leaving(
        initial: Bool = false,
        where predicate: @escaping @MainActor (Value) -> Bool
    ) -> MacHooEvents<Value> {

        let upstream = self
        return MacHooEvents(owner: upstream.owner) { receive in

            var wasMatching = initial
            return upstream.subscribe { next in

                let previouslyMatched = wasMatching
                let nowMatches        = predicate(next)
                wasMatching           = nowMatches
                guard previouslyMatched, !nowMatches else { return }
                receive(next)

            }

        }

    }

}

extension MacHooEvents {

    /// Returns a disconnected inert stream that attaches zero upstream listeners and fails waits immediately.
    static var inert: MacHooEvents<Value> {

        MacHooEvents(owner: nil) { _ in

            let token = MacHooSubscription {}
            token.disconnect()
            return token

        }

    }

}

public extension MacHooEvents where Value == SystemBatterySnapshot {

    /// Emits a battery snapshot when charge crosses strictly below `threshold` percent (`1...100`).
    ///
    /// - Parameters:
    ///   - threshold: Percentage threshold in `1...100`. Out-of-range values return an inert stream.
    ///   - onlyWhileDischarging: When `true`, ignores readings while connected to external power.
    ///
    /// - Returns: A lazy edge-triggered stream of `SystemBatterySnapshot` values.
    func below(
        _ threshold: Int,
        onlyWhileDischarging: Bool = false
    ) -> MacHooEvents<SystemBatterySnapshot> {

        guard (1...100).contains(threshold) else { return .inert }
        return crossing(initial: false) { snapshot in

            if onlyWhileDischarging && snapshot.isOnExternalPower { return false }
            return snapshot.percentage < threshold

        }

    }

}

public extension MacHooEvents where Value == SystemBatterySnapshot? {

    /// Emits a battery snapshot when charge crosses strictly below `threshold` percent (`1...100`).
    ///
    /// - Parameters:
    ///   - threshold: Percentage threshold in `1...100`. Out-of-range values return an inert stream.
    ///   - onlyWhileDischarging: When `true`, ignores readings while connected to external power.
    ///
    /// - Returns: A lazy edge-triggered stream of `SystemBatterySnapshot` values.
    func below(
        _ threshold: Int,
        onlyWhileDischarging: Bool = false
    ) -> MacHooEvents<SystemBatterySnapshot> {

        guard (1...100).contains(threshold) else { return .inert }
        return crossing(initial: false) { snapshot in

            guard let snapshot else { return false }
            if onlyWhileDischarging && snapshot.isOnExternalPower { return false }
            return snapshot.percentage < threshold

        }
        .compactMap { $0 }

    }

}

// MARK: - State Edge-Crossing Operators

public extension MacHooState {

    /// Emits future state transitions pairing the previous value with the newly observed value.
    var transitions: MacHooEvents<MacHooTransition<Value>> {

        let read   = { self.current }
        let source = changes
        return MacHooEvents(owner: source.owner) { receive in

            var prior = read()
            return source.subscribe { next in

                let old = prior
                prior = next
                receive(MacHooTransition(previous: old, current: next))

            }

        }

    }

    /// Emits future values when `predicate` transitions from `false` to `true`, seeded from `current`.
    ///
    /// If `current` already satisfies `predicate` at subscription time, the stream does not replay the
    /// initial state and waits until `predicate` becomes `false` before firing again.
    ///
    /// - Parameter predicate: Condition evaluated against current and future state values.
    ///
    /// - Returns: A lazy edge-triggered event stream.
    func entering(
        where predicate: @escaping @MainActor (Value) -> Bool
    ) -> MacHooEvents<Value> {

        let read   = { self.current }
        let source = changes
        return MacHooEvents(owner: source.owner) { receive in

            var wasMatching = predicate(read())
            return source.subscribe { next in

                let previouslyMatched = wasMatching
                let nowMatches        = predicate(next)
                wasMatching           = nowMatches
                guard !previouslyMatched, nowMatches else { return }
                receive(next)

            }

        }

    }

    /// Emits future values when `predicate` transitions from `true` to `false`, seeded from `current`.
    ///
    /// - Parameter predicate: Condition evaluated against current and future state values.
    ///
    /// - Returns: A lazy edge-triggered event stream.
    func exiting(
        where predicate: @escaping @MainActor (Value) -> Bool
    ) -> MacHooEvents<Value> {

        let read   = { self.current }
        let source = changes
        return MacHooEvents(owner: source.owner) { receive in

            var wasMatching = predicate(read())
            return source.subscribe { next in

                let previouslyMatched = wasMatching
                let nowMatches        = predicate(next)
                wasMatching           = nowMatches
                guard previouslyMatched, !nowMatches else { return }
                receive(next)

            }

        }

    }

}

// MARK: - Battery State Helpers

public extension MacHooState where Value == SystemBatterySnapshot? {

    /// Emits when battery charge crosses strictly below `threshold` percent (`1...100`).
    ///
    /// If battery charge is already below `threshold` when subscribed, the stream stays quiet until
    /// charge recovers to at least `threshold` (or external power connects when `onlyWhileDischarging`
    /// is `true`) and later crosses below `threshold` again. When the initial reading is `nil`, the
    /// first snapshot received below `threshold` emits once.
    ///
    /// - Parameters:
    ///   - threshold: Percentage threshold in `1...100`. Out-of-range values return an inert stream.
    ///   - onlyWhileDischarging: When `true`, suppresses triggers while external power is connected.
    ///
    /// - Returns: A lazy edge-triggered stream of `SystemBatterySnapshot` values.
    func below(
        _ threshold: Int,
        onlyWhileDischarging: Bool = false
    ) -> MacHooEvents<SystemBatterySnapshot> {

        guard (1...100).contains(threshold) else { return .inert }
        return entering { snapshot in

            guard let snapshot else { return false }
            if onlyWhileDischarging && snapshot.isOnExternalPower { return false }
            return snapshot.percentage < threshold

        }
        .compactMap { $0 }

    }

    /// Emits when battery charge reaches or exceeds `threshold` percent (`0...100`).
    ///
    /// - Parameter threshold: Percentage threshold in `0...100`. Out-of-range values return an inert stream.
    ///
    /// - Returns: A lazy edge-triggered stream of `SystemBatterySnapshot` values.
    func atOrAbove(_ threshold: Int) -> MacHooEvents<SystemBatterySnapshot> {

        guard (0...100).contains(threshold) else { return .inert }
        return entering { snapshot in

            guard let snapshot else { return false }
            return snapshot.percentage >= threshold

        }
        .compactMap { $0 }

    }

    /// Emits whenever the battery charging state changes.
    var chargingChanged: MacHooEvents<Bool> {

        map { $0?.isCharging }.changes.compactMap { $0 }

    }

    /// Emits adapter connection changes when the host reports them independently of charging.
    var pluggedChanged: MacHooEvents<Bool> {

        map { $0?.isPlugged }.changes.compactMap { $0 }

    }

    /// Emits whenever macOS Low Power Mode toggles.
    var lowPowerModeChanged: MacHooEvents<Bool> {

        map { $0?.isLowPowerMode }.changes.compactMap { $0 }

    }

}

// MARK: - Connected Devices State Helpers

private func normalizeDeviceSnapshotList(
    _ devices: [ConnectedDeviceSnapshot]
) -> (
    connectedOrder: [String],
    connectedByID: [String: ConnectedDeviceSnapshot],
    allByID: [String: ConnectedDeviceSnapshot]
) {

    // Deduplicate by `id` in a loop rather than `Dictionary(uniqueKeysWithValues:)` so a duplicate
    // entry from an untrusted or malformed snapshot never traps the extension process.
    var allByID: [String: ConnectedDeviceSnapshot] = [:]
    var order: [String] = []

    for device in devices {

        if allByID[device.id] == nil { order.append(device.id) }
        allByID[device.id] = device

    }

    var connectedOrder: [String] = []
    var connectedByID: [String: ConnectedDeviceSnapshot] = [:]

    for id in order {

        guard let device = allByID[id], device.isConnected else { continue }
        connectedOrder.append(id)
        connectedByID[id] = device

    }

    return (connectedOrder, connectedByID, allByID)

}

private func normalizedDeviceKind(_ raw: String) -> String {

    raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

}

public extension MacHooState where Value == [ConnectedDeviceSnapshot] {

    /// Emits each device that transitions into a connected state on future updates.
    ///
    /// Devices already connected at subscription time are not replayed.
    var connected: MacHooEvents<ConnectedDeviceSnapshot> {

        let read   = { self.current }
        let source = changes
        return MacHooEvents(owner: source.owner) { receive in

            var previousByID = normalizeDeviceSnapshotList(read()).connectedByID
            return source.subscribe { nextList in

                let next = normalizeDeviceSnapshotList(nextList)
                let old  = previousByID
                previousByID = next.connectedByID

                for id in next.connectedOrder where old[id] == nil {

                    if let device = next.connectedByID[id] { receive(device) }

                }

            }

        }

    }

    /// Emits each device that disconnects on future updates, either by removal or `isConnected == false`.
    var disconnected: MacHooEvents<ConnectedDeviceSnapshot> {

        let read   = { self.current }
        let source = changes
        return MacHooEvents(owner: source.owner) { receive in

            let initial       = normalizeDeviceSnapshotList(read())
            var previousOrder = initial.connectedOrder
            var previousByID  = initial.connectedByID

            return source.subscribe { nextList in

                let next     = normalizeDeviceSnapshotList(nextList)
                let oldOrder = previousOrder
                let oldByID  = previousByID
                previousOrder = next.connectedOrder
                previousByID  = next.connectedByID

                for id in oldOrder where next.connectedByID[id] == nil {

                    if let explicit = next.allByID[id] {

                        receive(explicit)

                    } else if let prior = oldByID[id] {

                        receive(
                            ConnectedDeviceSnapshot(
                                id: prior.id,
                                name: prior.name,
                                kind: prior.kind,
                                batteryPercentage: prior.batteryPercentage,
                                isCharging: prior.isCharging,
                                isConnected: false
                            )
                        )

                    }

                }

            }

        }

    }

    /// Emits newly connected devices matching `predicate`.
    ///
    /// - Parameter predicate: Filter evaluated against each newly connected `ConnectedDeviceSnapshot`.
    ///
    /// - Returns: A lazy filtered stream of newly connected devices.
    func connected(
        where predicate: @escaping @MainActor (ConnectedDeviceSnapshot) -> Bool
    ) -> MacHooEvents<ConnectedDeviceSnapshot> {

        connected.filter(predicate)

    }

    /// Emits newly disconnected devices matching `predicate`.
    ///
    /// - Parameter predicate: Filter evaluated against each newly disconnected `ConnectedDeviceSnapshot`.
    ///
    /// - Returns: A lazy filtered stream of newly disconnected devices.
    func disconnected(
        where predicate: @escaping @MainActor (ConnectedDeviceSnapshot) -> Bool
    ) -> MacHooEvents<ConnectedDeviceSnapshot> {

        disconnected.filter(predicate)

    }

    /// Emits newly connected devices whose `kind` matches `kind` (trimmed, case-insensitive).
    ///
    /// - Parameter kind: Device kind label reported by the host (for example `"headphones"` or `"keyboard"`).
    ///
    /// - Returns: A lazy filtered stream, or an inert stream when `kind` is blank.
    func connected(kind: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        let target = normalizedDeviceKind(kind)
        guard !target.isEmpty else { return .inert }
        return connected.filter { normalizedDeviceKind($0.kind) == target }

    }

    /// Emits newly disconnected devices whose `kind` matches `kind` (trimmed, case-insensitive).
    ///
    /// - Parameter kind: Device kind label reported by the host.
    ///
    /// - Returns: A lazy filtered stream, or an inert stream when `kind` is blank.
    func disconnected(kind: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        let target = normalizedDeviceKind(kind)
        guard !target.isEmpty else { return .inert }
        return disconnected.filter { normalizedDeviceKind($0.kind) == target }

    }

    /// Emits newly connected devices whose `kind` matches any label in `kinds` (trimmed, case-insensitive).
    ///
    /// - Parameter kinds: Set of host-reported kind labels to match.
    ///
    /// - Returns: A lazy filtered stream, or an inert stream when `kinds` contains no non-empty labels.
    func connected(kinds: Set<String>) -> MacHooEvents<ConnectedDeviceSnapshot> {

        let normalized = Set(kinds.map(normalizedDeviceKind).filter { !$0.isEmpty })
        guard !normalized.isEmpty else { return .inert }
        return connected.filter { normalized.contains(normalizedDeviceKind($0.kind)) }

    }

    /// Emits newly disconnected devices whose `kind` matches any label in `kinds` (trimmed, case-insensitive).
    ///
    /// - Parameter kinds: Set of host-reported kind labels to match.
    ///
    /// - Returns: A lazy filtered stream, or an inert stream when `kinds` contains no non-empty labels.
    func disconnected(kinds: Set<String>) -> MacHooEvents<ConnectedDeviceSnapshot> {

        let normalized = Set(kinds.map(normalizedDeviceKind).filter { !$0.isEmpty })
        guard !normalized.isEmpty else { return .inert }
        return disconnected.filter { normalized.contains(normalizedDeviceKind($0.kind)) }

    }

    /// Emits when the device matching `id` transitions into a connected state.
    ///
    /// - Parameter id: Exact host-assigned device identifier.
    ///
    /// - Returns: A lazy filtered stream, or an inert stream when `id` is empty.
    func connected(id: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        guard !id.isEmpty else { return .inert }
        return connected.filter { $0.id == id }

    }

    /// Emits when the device matching `id` transitions into a disconnected state.
    ///
    /// - Parameter id: Exact host-assigned device identifier.
    ///
    /// - Returns: A lazy filtered stream, or an inert stream when `id` is empty.
    func disconnected(id: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        guard !id.isEmpty else { return .inert }
        return disconnected.filter { $0.id == id }

    }

    /// Emits whenever a connected device's reported battery percentage crosses strictly below `threshold`.
    ///
    /// Devices without a reported `batteryPercentage` are ignored, and disconnected device identifiers
    /// are pruned so tracked state stays bounded to active devices.
    ///
    /// - Parameters:
    ///   - threshold: Percentage threshold in `1...100`. Out-of-range values return an inert stream.
    ///   - onlyWhileDischarging: When `true`, suppresses triggers while the device is charging.
    ///
    /// - Returns: A lazy per-device edge-triggered stream of `ConnectedDeviceSnapshot` values.
    func batteryBelow(
        _ threshold: Int,
        onlyWhileDischarging: Bool = false
    ) -> MacHooEvents<ConnectedDeviceSnapshot> {

        guard (1...100).contains(threshold) else { return .inert }
        let read   = { self.current }
        let source = changes
        return MacHooEvents(owner: source.owner) { receive in

            func isLow(_ device: ConnectedDeviceSnapshot) -> Bool {

                guard device.isConnected, let level = device.batteryPercentage else { return false }
                if onlyWhileDischarging && device.isCharging { return false }
                return level < threshold

            }

            var belowIDs = Set(normalizeDeviceSnapshotList(read()).connectedByID.values.filter(isLow).map(\.id))

            return source.subscribe { nextList in

                let next          = normalizeDeviceSnapshotList(nextList)
                let previousBelow = belowIDs
                var nextBelow: Set<String> = []
                var triggered: [ConnectedDeviceSnapshot] = []

                for id in next.connectedOrder {

                    guard let device = next.connectedByID[id], isLow(device) else { continue }
                    nextBelow.insert(id)
                    if !previousBelow.contains(id) { triggered.append(device) }

                }

                // Update state before delivery so reentrant updates cannot double-fire and dropped devices stay pruned.
                belowIDs = nextBelow
                for device in triggered { receive(device) }

            }

        }

    }

}

// MARK: - Internal Guard Helpers on MacHooServices

extension MacHooServices {

    func requireAny(_ required: [PluginPermission]) throws {

        guard lifetime.active else { throw MacHooServiceError.inactive }
        var denied: PluginPermission?
        for permission in required {

            if (try? require(permission)) != nil { return }
            if status(for: permission) == .denied { denied = permission }

        }
        if let denied { throw MacHooServiceError.denied(denied) }
        guard let primary = required.first else { throw MacHooServiceError.unavailable }
        throw MacHooServiceError.undeclared(primary)

    }

    func canRequest(_ permission: PluginPermission) -> Bool {

        (try? require(permission)) != nil

    }

    func guardedEvents<Value: Sendable>(
        requiring permission: PluginPermission,
        from source: MacHooSignal<Value>
    ) -> MacHooEvents<Value> {

        guard canRequest(permission) else { return .inert }
        return lifetime.domain(permission).shared(source)

    }

    func guardedState<Value: Sendable & Equatable>(
        requiring permission: PluginPermission,
        fallback: Value,
        current readValue: @escaping @MainActor () -> Value,
        events source: MacHooSignal<Value>
    ) -> MacHooState<Value> {

        let guarded = guardedEvents(requiring: permission, from: source)
        return MacHooState(
            current: { [weak scope = guarded.owner] in
                guard scope?.active == true else { return fallback }
                return readValue()
            },
            events: guarded
        )

    }

    func guardedOptionalState<Value: Sendable & Equatable>(
        requiring permission: PluginPermission,
        current readValue: @escaping @MainActor () -> Value?,
        events source: MacHooSignal<Value>
    ) -> MacHooState<Value?> {

        let guarded = guardedEvents(requiring: permission, from: source).map { Optional.some($0) }
        return MacHooState(
            current: { [weak scope = guarded.owner] in
                guard scope?.active == true else { return nil }
                return readValue()
            },
            events: guarded
        )

    }

    func guardedOptionalSignalState<Value: Sendable & Equatable>(
        requiring permission: PluginPermission,
        current readValue: @escaping @MainActor () -> Value?,
        events source: MacHooSignal<Value?>
    ) -> MacHooState<Value?> {

        let guarded = guardedEvents(requiring: permission, from: source)
        return MacHooState(
            current: { [weak scope = guarded.owner] in
                guard scope?.active == true else { return nil }
                return readValue()
            },
            events: guarded
        )

    }

    func runCommand<Result>(
        requiring permission: PluginPermission,
        _ operation: @MainActor () async throws -> Result
    ) async throws -> Result {

        try require(permission)
        try Task.checkCancellation()
        let scope = lifetime.domain(permission)
        let result = try await operation()
        try Task.checkCancellation()
        try require(permission)
        guard scope.active else { throw MacHooServiceError.inactive }
        return result

    }

}

// MARK: - MacHooServices System Domain Accessors

public extension MacHooServices {

    /// Exposes typed battery, power, session state, and stay-awake assertion APIs.
    var power: MacHooPower { MacHooPower(services: self) }

    /// Exposes typed CPU, memory, and thermal telemetry APIs.
    var stats: MacHooSystemStats { MacHooSystemStats(services: self) }

    /// Exposes typed connected-accessory state, connection diffs, and battery alerts.
    var accessories: MacHooDevices { MacHooDevices(services: self) }

    /// Exposes typed network reachability, interface, and path-cost state and transitions.
    var connectivity: MacHooNetwork { MacHooNetwork(services: self) }

    /// Exposes typed VPN tunnel state, lifecycle transitions, and refresh requests.
    var vpnConnection: MacHooVPN { MacHooVPN(services: self) }

    /// Exposes typed external volume lifecycle streams and mount-epoch ejection requests.
    var volumes: MacHooDrives { MacHooDrives(services: self) }

}

// MARK: - Power & System Session Service

/// Provides declaration- and lifetime-scoped battery, power, session, and stay-awake APIs.
///
/// Manifest declarations are client-side guards only; the host still authorizes every live event
/// and sleep assertion against the active session.
@MainActor
public struct MacHooPower {

    // MARK: - Properties

    let services: MacHooServices

    private var systemProvider: any SystemEventsCapability { services.context.capabilities.system }
    private var sleepProvider: any SleepAssertionCapability { services.context.capabilities.sleepAssertion }

    // MARK: - Battery & Power State

    /// Exposes the declaration- and lifetime-guarded battery snapshot state (`.systemEvents`).
    public var battery: MacHooState<SystemBatterySnapshot?> {

        let provider = systemProvider
        return services.guardedOptionalState(
            requiring: .systemEvents,
            current: { provider.battery },
            events: provider.onBatteryChanged
        )

    }

    /// Returns the latest battery snapshot when active and `.systemEvents` is declared, or `nil`.
    public var currentBattery: SystemBatterySnapshot? { battery.current }

    /// Returns the latest battery charge percentage (`0...100`), or `nil` when unavailable or unauthorized.
    public var percentage: Int? { currentBattery?.percentage }

    /// Returns whether the battery is actively charging, or nil when unavailable or unauthorized.
    public var isCharging: Bool? { currentBattery?.isCharging }

    /// Returns the adapter connection state, or nil when the host cannot report it.
    public var isPlugged: Bool? { currentBattery?.isPlugged }

    /// Estimated time remaining on battery in seconds, when reported.
    public var timeRemainingSeconds: TimeInterval? { currentBattery?.timeRemainingSeconds }

    /// Emits changes in external power without treating paused charging as an unplug.
    public var pluggedChanged: MacHooEvents<Bool> { battery.pluggedChanged }

    /// Returns whether macOS Low Power Mode is enabled, or `nil` when unavailable or unauthorized.
    public var isLowPowerMode: Bool? { currentBattery?.isLowPowerMode }

    /// Emits whenever the external power charging state changes.
    public var chargingChanged: MacHooEvents<Bool> { battery.chargingChanged }

    /// Emits whenever macOS Low Power Mode toggles.
    public var lowPowerModeChanged: MacHooEvents<Bool> { battery.lowPowerModeChanged }

    // MARK: - Session & Input Lock State

    /// Exposes the guarded Caps Lock state (`.systemEvents`).
    public var capsLock: MacHooState<Bool?> {

        let provider = systemProvider
        let events   = services.guardedEvents(requiring: .systemEvents, from: provider.onCapsLockChanged)
            .map { Optional.some($0.isEnabled) }
        return MacHooState(
            current: { [weak scope = events.owner] in
                guard scope?.active == true else { return nil }
                return provider.isCapsLockEnabled
            },
            events: events
        )

    }

    /// Emits timestamped Caps Lock transitions when `.systemEvents` is declared.
    public var capsLockEvents: MacHooEvents<CapsLockEvent> {

        services.guardedEvents(requiring: .systemEvents, from: systemProvider.onCapsLockChanged)

    }

    /// Exposes the guarded session lock state (`.systemEvents`), returning `nil` when inactive or undeclared.
    public var screenLocked: MacHooState<Bool?> {

        let provider = systemProvider
        return services.guardedOptionalState(
            requiring: .systemEvents,
            current: { provider.isScreenLocked },
            events: provider.onScreenLockChanged
        )

    }

    /// Exposes the guarded display sleep state (`.systemEvents`), returning `nil` when inactive or undeclared.
    public var displayAsleep: MacHooState<Bool?> {

        let provider = systemProvider
        return services.guardedOptionalState(
            requiring: .systemEvents,
            current: { provider.isDisplayAsleep },
            events: provider.onDisplaySleepChanged
        )

    }

    // MARK: - Stay-Awake Sleep Assertions

    /// Exposes the declaration- and lifetime-guarded stay-awake sleep assertion state (`.sleepAssertion`).
    public var sleepAssertion: MacHooState<SleepAssertionState?> {

        let provider = sleepProvider
        return services.guardedOptionalSignalState(
            requiring: .sleepAssertion,
            current: { provider.activeAssertion },
            events: provider.onAssertionChanged
        )

    }

    /// Returns the currently held sleep assertion when active and `.sleepAssertion` is declared, or `nil`.
    public var activeSleepAssertion: SleepAssertionState? {

        sleepAssertion.current

    }

    /// Acquires or replaces a host-managed stay-awake sleep assertion (`.sleepAssertion`).
    ///
    /// - Parameters:
    ///   - id: Non-empty plugin-local assertion identifier (`<= 128` characters, no control newlines or NULs).
    ///   - mode: Sleep tier to suppress (`.display` or `.system`).
    ///   - reason: Non-empty human-readable diagnostic reason (`<= 128` characters).
    ///   - expiresAt: Optional future expiration timestamp. Past or current timestamps throw `.invalidValue`.
    ///   - now: Reference timestamp used to validate `expiresAt`; defaults to `Date()`.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func preventSleep(
        id: String,
        mode: SleepAssertionMode = .display,
        reason: String,
        expiresAt: Date? = nil,
        now: Date = Date()
    ) async throws {

        try await acquireSleep(id: id, mode: mode, reason: reason, expiresAt: expiresAt, now: now, owner: UUID())

    }

    private func acquireSleep(
        id: String, mode: SleepAssertionMode, reason: String, expiresAt: Date?, now: Date, owner: UUID
    ) async throws {

        try services.require(.sleepAssertion)
        try Task.checkCancellation()

        let trimmedID     = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty,
            trimmedID.count <= 128,
            !trimmedID.contains("\0"),
            !trimmedID.contains("\n"),
            !trimmedID.contains("\r"),
            !trimmedReason.isEmpty,
            trimmedReason.count <= 128
        else {

            throw MacHooServiceError.invalidValue

        }
        if let expiresAt, expiresAt <= now {

            throw MacHooServiceError.invalidValue

        }

        let state    = SleepAssertionState(assertionID: trimmedID, mode: mode, reason: trimmedReason, expiresAt: expiresAt)
        let provider = sleepProvider
        let scope = services.lifetime.domain(.sleepAssertion)
        if let host = provider as? DefaultHostCapabilities {

            try await host.acquireAssertion(state, owner: owner)

        } else {

            try await provider.acquireAssertion(state)

        }

        // Revocation releases the lease in the host. Never release an identically named successor.
        if !scope.active && services.lifetime.active {

            try services.require(.sleepAssertion)
            throw MacHooServiceError.inactive

        }
        if Task.isCancelled || !services.lifetime.active {

            try? await releaseOwnedSleep(id: trimmedID, owner: owner, provider: provider, scope: scope)
            try Task.checkCancellation()
            throw MacHooServiceError.inactive

        }

    }

    // The transport checks cancellation before sending. Await a fresh task and recheck ownership inside it.
    private func releaseOwnedSleep(
        id: String, owner: UUID, provider: any SleepAssertionCapability, scope: MacHooLifetime
    ) async throws {

        try await Task { @MainActor in

            guard scope.active || !services.lifetime.active else { return }
            if let host = provider as? DefaultHostCapabilities {

                try await host.releaseOwnedAssertion(id: id, owner: owner)
                return

            } else if provider.activeAssertion?.assertionID != id {

                return

            }
            try await provider.releaseAssertion(id: id)

        }.value

    }

    /// Releases a previously acquired host-managed sleep assertion (`.sleepAssertion`).
    ///
    /// - Parameter id: Non-empty identifier of the assertion to release.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func allowSleep(id: String) async throws {

        try services.require(.sleepAssertion)
        try Task.checkCancellation()
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty,
            trimmedID.count <= 128,
            !trimmedID.contains("\0"),
            !trimmedID.contains("\n"),
            !trimmedID.contains("\r")
        else {

            throw MacHooServiceError.invalidValue

        }
        let provider = sleepProvider
        try await services.runCommand(requiring: .sleepAssertion) {

            try await provider.releaseAssertion(id: trimmedID)

        }

    }

    /// Holds a stay-awake assertion for the duration of `operation` and releases it on exit or failure.
    ///
    /// - Parameters:
    ///   - id: Non-empty plugin-local assertion identifier.
    ///   - mode: Sleep tier to suppress while `operation` runs.
    ///   - reason: Human-readable diagnostic reason.
    ///   - expiresAt: Optional future safety expiration timestamp.
    ///   - operation: Async body executed while the assertion is held.
    ///
    /// - Returns: The value produced by `operation`.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any error thrown by `operation` or the host.
    public func withSleepAssertion<Result>(
        id: String,
        mode: SleepAssertionMode = .display,
        reason: String,
        expiresAt: Date? = nil,
        operation: @MainActor () async throws -> Result
    ) async throws -> Result {

        let owner = UUID()
        try await acquireSleep(id: id, mode: mode, reason: reason, expiresAt: expiresAt, now: Date(), owner: owner)
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider  = sleepProvider
        let scope     = services.lifetime.domain(.sleepAssertion)

        let value: Result
        do {

            value = try await operation()

        } catch {

            try? await releaseOwnedSleep(id: trimmedID, owner: owner, provider: provider, scope: scope)
            throw error

        }

        if !scope.active && services.lifetime.active {

            try services.require(.sleepAssertion)
            throw MacHooServiceError.inactive

        }
        try await releaseOwnedSleep(id: trimmedID, owner: owner, provider: provider, scope: scope)
        try Task.checkCancellation()
        try services.require(.sleepAssertion)
        guard scope.active else { throw MacHooServiceError.inactive }
        return value

    }

}

// MARK: - System Stats Service

/// Represents the parsed thermal pressure tier reported in `SystemStatsSnapshot.thermalState`.
public enum MacHooThermalState: Sendable, Hashable {

    /// Normal thermal operating range.
    case nominal

    /// Moderately elevated thermal pressure.
    case fair

    /// High thermal pressure where macOS may throttle performance.
    case serious

    /// Severe thermal pressure.
    case critical

    /// Forward-compatible container preserving unrecognized host thermal descriptors verbatim.
    case unknown(String)

    // MARK: - Lifecycle

    /// Parses a host-reported thermal pressure string without discarding unknown labels.
    ///
    /// - Parameter rawValue: Raw thermal descriptor from `SystemStatsSnapshot.thermalState`.
    public init(rawValue: String) {

        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {

        case "nominal":  self = .nominal
        case "fair":     self = .fair
        case "serious":  self = .serious
        case "critical": self = .critical
        default:         self = .unknown(rawValue)

        }

    }

    // MARK: - Queries

    /// Indicates whether thermal pressure is `.serious` or `.critical`.
    public var isElevated: Bool {

        self == .serious || self == .critical

    }

}

public extension SystemStatsSnapshot {

    /// Returns memory usage as a clamped ratio in `0.0...1.0`, or `nil` when values are non-finite or total is `<= 0`.
    var memoryUsageRatio: Double? {

        guard memoryUsedMB.isFinite, memoryTotalMB.isFinite, memoryTotalMB > 0, memoryUsedMB >= 0 else {

            return nil

        }
        return min(1.0, memoryUsedMB / memoryTotalMB)

    }

    /// Returns the parsed `MacHooThermalState` for `thermalState`.
    var parsedThermalState: MacHooThermalState {

        MacHooThermalState(rawValue: thermalState)

    }

}

/// Provides declaration- and lifetime-scoped CPU, memory, and thermal telemetry APIs (`.systemStats`).
@MainActor
public struct MacHooSystemStats {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any SystemStatsCapability { services.context.capabilities.systemStats }

    /// Exposes the guarded system statistics state (`.systemStats`).
    public var snapshot: MacHooState<SystemStatsSnapshot?> {

        let stats = provider
        return services.guardedOptionalState(
            requiring: .systemStats,
            current: { stats.currentStats },
            events: stats.onStatsChanged
        )

    }

    /// Returns the latest telemetry sample when active and `.systemStats` is declared, or `nil`.
    public var current: SystemStatsSnapshot? { snapshot.current }

    /// Returns finite aggregate CPU utilization percentage, or `nil` when absent, non-finite, or unauthorized.
    public var cpuPercent: Double? {

        guard let value = current?.cpuPercent, value.isFinite, value >= 0 else { return nil }
        return value

    }

    /// Returns finite used physical memory in megabytes, or `nil` when unavailable or unauthorized.
    public var memoryUsedMB: Double? {

        guard let value = current?.memoryUsedMB, value.isFinite, value >= 0 else { return nil }
        return value

    }

    /// Returns finite total physical memory in megabytes, or `nil` when unavailable or unauthorized.
    public var memoryTotalMB: Double? {

        guard let value = current?.memoryTotalMB, value.isFinite, value > 0 else { return nil }
        return value

    }

    /// Returns normalized memory usage in `0.0...1.0`, or `nil` when unavailable or invalid.
    public var memoryUsageRatio: Double? { current?.memoryUsageRatio }

    /// Returns the parsed thermal state for the latest sample, or `nil` when unavailable or unauthorized.
    public var thermalState: MacHooThermalState? { current?.parsedThermalState }

    /// Emits whenever the parsed thermal pressure tier changes.
    public var thermalStateChanged: MacHooEvents<MacHooThermalState> {

        snapshot.map { $0?.parsedThermalState }.changes.compactMap { $0 }

    }

    // MARK: - Threshold Projections

    /// Emits when aggregate CPU utilization crosses strictly above `threshold` percent.
    ///
    /// - Parameter threshold: Non-negative finite percentage threshold. Invalid values return an inert stream.
    ///
    /// - Returns: A lazy edge-triggered stream of `SystemStatsSnapshot` values.
    public func cpuAbove(_ threshold: Double) -> MacHooEvents<SystemStatsSnapshot> {

        guard threshold.isFinite, threshold >= 0 else { return .inert }
        return snapshot.entering { sample in

            guard let sample, sample.cpuPercent.isFinite, sample.cpuPercent >= 0 else { return false }
            return sample.cpuPercent > threshold

        }
        .compactMap { $0 }

    }

    /// Emits when memory utilization ratio crosses strictly above `ratio` (`0.0..<1.0`).
    ///
    /// - Parameter ratio: Threshold in `0.0..<1.0`. Out-of-range or non-finite values return an inert stream.
    ///
    /// - Returns: A lazy edge-triggered stream of `SystemStatsSnapshot` values.
    public func memoryUsageAbove(_ ratio: Double) -> MacHooEvents<SystemStatsSnapshot> {

        guard ratio.isFinite, ratio >= 0, ratio < 1 else { return .inert }
        return snapshot.entering { sample in

            guard let usedRatio = sample?.memoryUsageRatio else { return false }
            return usedRatio > ratio

        }
        .compactMap { $0 }

    }

}

// MARK: - Connected Devices Service

/// Provides declaration- and lifetime-scoped accessory state, connection diffs, and battery alerts (`.devices`).
///
/// Filtering operates strictly on host-reported fields (`id`, `name`, `kind`, `batteryPercentage`,
/// `isCharging`, `isConnected`) without synthesizing transport metadata absent from the wire schema.
@MainActor
public struct MacHooDevices {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any DevicesCapability { services.context.capabilities.devices }

    /// Exposes the guarded connected-device list state (`.devices`).
    public var all: MacHooState<[ConnectedDeviceSnapshot]> {

        let devices = provider
        return services.guardedState(
            requiring: .devices,
            fallback: [],
            current: { devices.connectedDevices },
            events: devices.onDevicesChanged
        )

    }

    /// Returns currently connected devices (`isConnected == true`), deduplicated by `id`.
    public var current: [ConnectedDeviceSnapshot] {

        let normalized = normalizeDeviceSnapshotList(all.current)
        return normalized.connectedOrder.compactMap { normalized.connectedByID[$0] }

    }

    // MARK: - Point-in-Time Queries

    /// Returns the currently connected device matching `id`, or `nil` when absent or unauthorized.
    ///
    /// - Parameter id: Exact host-assigned device identifier.
    public func device(id: String) -> ConnectedDeviceSnapshot? {

        guard !id.isEmpty else { return nil }
        return normalizeDeviceSnapshotList(all.current).connectedByID[id]

    }

    /// Returns currently connected devices whose `kind` matches `kind` (trimmed, case-insensitive).
    ///
    /// - Parameter kind: Host-reported device kind label.
    public func devices(kind: String) -> [ConnectedDeviceSnapshot] {

        let target = normalizedDeviceKind(kind)
        guard !target.isEmpty else { return [] }
        return current.filter { normalizedDeviceKind($0.kind) == target }

    }

    /// Returns currently connected devices matching `predicate`.
    ///
    /// - Parameter predicate: Filter evaluated over currently connected devices.
    public func devices(where predicate: (ConnectedDeviceSnapshot) -> Bool) -> [ConnectedDeviceSnapshot] {

        current.filter(predicate)

    }

    // MARK: - Connection & Battery Streams

    /// Emits each device that transitions into a connected state on future updates.
    public var connected: MacHooEvents<ConnectedDeviceSnapshot> { all.connected }

    /// Emits each device that transitions into a disconnected state on future updates.
    public var disconnected: MacHooEvents<ConnectedDeviceSnapshot> { all.disconnected }

    /// Emits newly connected devices matching `predicate`.
    public func connected(
        where predicate: @escaping @MainActor (ConnectedDeviceSnapshot) -> Bool
    ) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.connected(where: predicate)

    }

    /// Emits newly disconnected devices matching `predicate`.
    public func disconnected(
        where predicate: @escaping @MainActor (ConnectedDeviceSnapshot) -> Bool
    ) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.disconnected(where: predicate)

    }

    /// Emits newly connected devices matching `kind` (trimmed, case-insensitive).
    public func connected(kind: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.connected(kind: kind)

    }

    /// Emits newly disconnected devices matching `kind` (trimmed, case-insensitive).
    public func disconnected(kind: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.disconnected(kind: kind)

    }

    /// Emits newly connected devices whose `kind` matches any label in `kinds` (trimmed, case-insensitive).
    public func connected(kinds: Set<String>) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.connected(kinds: kinds)

    }

    /// Emits newly disconnected devices whose `kind` matches any label in `kinds` (trimmed, case-insensitive).
    public func disconnected(kinds: Set<String>) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.disconnected(kinds: kinds)

    }

    /// Emits when the device matching `id` connects.
    public func connected(id: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.connected(id: id)

    }

    /// Emits when the device matching `id` disconnects.
    public func disconnected(id: String) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.disconnected(id: id)

    }

    /// Emits when a connected device's reported battery crosses strictly below `threshold` (`1...100`).
    public func batteryBelow(
        _ threshold: Int,
        onlyWhileDischarging: Bool = false
    ) -> MacHooEvents<ConnectedDeviceSnapshot> {

        all.batteryBelow(threshold, onlyWhileDischarging: onlyWhileDischarging)

    }

}

// MARK: - Network Service

/// Provides declaration- and lifetime-scoped network reachability and interface APIs (`.network`).
@MainActor
public struct MacHooNetwork {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any NetworkCapability { services.context.capabilities.network }

    /// Exposes the guarded network status state (`.network`).
    public var state: MacHooState<NetworkStatusSnapshot?> {

        let network = provider
        return services.guardedOptionalState(
            requiring: .network,
            current: { network.currentNetwork },
            events: network.onNetworkChanged
        )

    }

    /// Returns the latest network snapshot when active and `.network` is declared, or `nil`.
    public var current: NetworkStatusSnapshot? { state.current }

    /// Returns whether a local network link is active, or `nil` when unobserved or unauthorized.
    public var isOnline: Bool? { current?.isOnline }

    /// Returns the active primary interface kind, or `nil` when unobserved or unauthorized.
    public var interfaceKind: NetworkInterfaceKind? { current?.interfaceKind }

    /// Returns the network name (such as an SSID) when reported by the host, or `nil` when redacted or absent.
    public var networkName: String? { current?.networkName }

    /// Returns whether external internet reachability is confirmed, or `nil` when unobserved or unauthorized.
    public var hasInternetReachability: Bool? { current?.hasInternetReachability }

    /// Returns whether the active path is marked expensive (for example a hotspot), or `nil` when unknown.
    public var isExpensive: Bool? { current?.isExpensive }

    // MARK: - Transitions

    /// Emits whenever the host publishes a changed network snapshot.
    public var changes: MacHooEvents<NetworkStatusSnapshot> { state.changes.compactMap { $0 } }

    /// Emits when network status transitions into `isOnline == true`.
    public var becameOnline: MacHooEvents<NetworkStatusSnapshot> {

        state.entering { $0?.isOnline == true }.compactMap { $0 }

    }

    /// Emits when network status transitions into `isOnline == false`.
    public var becameOffline: MacHooEvents<NetworkStatusSnapshot> {

        state.entering { $0?.isOnline == false }.compactMap { $0 }

    }

    /// Emits whenever the active primary interface kind changes.
    public var interfaceChanged: MacHooEvents<NetworkInterfaceKind> {

        state.map { $0?.interfaceKind }.changes.compactMap { $0 }

    }

    /// Emits whenever external internet reachability changes.
    public var internetReachabilityChanged: MacHooEvents<Bool> {

        state.map { $0?.hasInternetReachability }.changes.compactMap { $0 }

    }

    /// Emits whenever the active path's expensive flag changes.
    public var expensiveChanged: MacHooEvents<Bool> {

        state.map { $0?.isExpensive }.changes.compactMap { $0 }

    }

}

// MARK: - VPN Service

/// Provides declaration- and lifetime-scoped VPN status, lifecycle edges, and refresh requests (`.vpn`).
@MainActor
public struct MacHooVPN {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any VPNCapability { services.context.capabilities.vpn }

    /// Exposes the guarded VPN snapshot state (`.vpn`).
    public var state: MacHooState<VPNSnapshot?> {

        let vpn = provider
        return services.guardedOptionalSignalState(
            requiring: .vpn,
            current: { vpn.currentVPN },
            events: vpn.onVPNChanged
        )

    }

    /// Returns the latest VPN snapshot when active and `.vpn` is declared, or `nil`.
    public var current: VPNSnapshot? { state.current }

    /// Returns the current VPN connection lifecycle state, or `nil` when unobserved or unauthorized.
    public var connectionState: VPNConnectionState? { current?.state }

    /// Returns `true` when connected, `false` when observed in another state, or `nil` when unobserved/unauthorized.
    public var isConnected: Bool? { current.map { $0.state == .connected } }

    /// Computes elapsed connection duration from `connectedSince` without running a timer.
    ///
    /// - Parameter date: Reference timestamp; defaults to `.now`.
    ///
    /// - Returns: Non-negative elapsed seconds when connected with a known `connectedSince`, or `nil`.
    public func connectedDuration(at date: Date = .now) -> TimeInterval? {

        guard let snapshot = current, snapshot.state == .connected, let since = snapshot.connectedSince else {

            return nil

        }
        return max(0, date.timeIntervalSince(since))

    }

    // MARK: - Lifecycle Streams

    /// Emits whenever the VPN snapshot updates or clears.
    public var changes: MacHooEvents<VPNSnapshot?> { state.changes }

    /// Emits whenever the VPN connection state changes.
    public var stateChanged: MacHooEvents<VPNConnectionState?> { state.map { $0?.state }.changes }

    /// Emits when a VPN tunnel enters `.connected` (including switching directly to another connected tunnel ID).
    public var connected: MacHooEvents<VPNSnapshot> {

        let state  = self.state
        let source = state.changes
        return MacHooEvents(owner: source.owner) { receive in

            var prior = state.current
            return source.subscribe { next in

                let old = prior
                prior = next
                guard let next, next.state == .connected else { return }
                if let old, old.state == .connected, old.id == next.id { return }
                receive(next)

            }

        }

    }

    /// Emits when a non-disconnected VPN tunnel transitions to `.disconnected` or `nil`.
    public var disconnected: MacHooEvents<VPNSnapshot?> {

        let state  = self.state
        let source = state.changes
        return MacHooEvents(owner: source.owner) { receive in

            var prior = state.current
            return source.subscribe { next in

                let old = prior
                prior = next
                let wasActive = old.map { $0.state != .disconnected } ?? false
                let isNowDown = next == nil || next?.state == .disconnected
                guard wasActive, isNowDown else { return }
                receive(next)

            }

        }

    }

    /// Emits when a VPN tunnel enters `.dropped`.
    public var dropped: MacHooEvents<VPNSnapshot> {

        let state  = self.state
        let source = state.changes
        return MacHooEvents(owner: source.owner) { receive in

            var prior = state.current
            return source.subscribe { next in

                let old = prior
                prior = next
                guard let next, next.state == .dropped else { return }
                if let old, old.state == .dropped, old.id == next.id { return }
                receive(next)

            }

        }

    }

    // MARK: - Actions

    /// Requests that the host re-query its VPN state (`.vpn`).
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func refresh() async throws {

        let vpn = provider
        try await services.runCommand(requiring: .vpn) {

            try await vpn.refreshVPNStatus()

        }

    }

}

// MARK: - External Drives Service

/// Provides declaration- and lifetime-scoped external volume lifecycle streams and safe ejection (`.drives`).
@MainActor
public struct MacHooDrives {

    // MARK: - Properties

    let services: MacHooServices

    private var provider: any DriveCapability { services.context.capabilities.drives }

    /// Emits every external drive lifecycle event when `.drives` is declared.
    public var events: MacHooEvents<MountedDriveEvent> {

        services.guardedEvents(requiring: .drives, from: provider.onDriveEvent)

    }

    /// Emits when an external volume mounts.
    public var mounted: MacHooEvents<MountedDriveEvent> { events(kind: .mounted) }

    /// Emits when the host begins ejecting an external volume.
    public var ejecting: MacHooEvents<MountedDriveEvent> { events(kind: .ejecting) }

    /// Emits when an external volume finishes ejecting cleanly.
    public var ejected: MacHooEvents<MountedDriveEvent> { events(kind: .ejected) }

    /// Emits when ejection fails (for example because open files block unmount).
    public var ejectFailed: MacHooEvents<MountedDriveEvent> { events(kind: .ejectFailed) }

    /// Emits when an external volume disappears without a clean ejection.
    public var unmountedUnexpectedly: MacHooEvents<MountedDriveEvent> { events(kind: .unmountedUnexpectedly) }

    /// Emits external drive events matching `kind`.
    ///
    /// - Parameter kind: Lifecycle transition kind to filter for.
    public func events(kind: DriveEventKind) -> MacHooEvents<MountedDriveEvent> {

        events.filter { $0.kind == kind }

    }

    /// Emits external drive events targeting `volumeUUID`.
    ///
    /// - Parameter volumeUUID: Exact volume UUID to match. Blank values return an inert stream.
    public func events(volumeUUID: String) -> MacHooEvents<MountedDriveEvent> {

        let target = volumeUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .inert }
        return events.filter { $0.volumeUUID == target }

    }

    // MARK: - Actions

    /// Requests ejection for the volume represented by `event`, preserving its mount-epoch `connectionToken`.
    ///
    /// Rejects events whose lifecycle is already `.ejected` or `.unmountedUnexpectedly`.
    ///
    /// - Parameter event: Active drive event carrying `volumeUUID` and optional `connectionToken`.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func eject(_ event: MountedDriveEvent) async throws {

        try services.require(.drives)
        try Task.checkCancellation()
        guard event.kind != .ejected, event.kind != .unmountedUnexpectedly else {

            throw MacHooServiceError.unavailable

        }
        try await eject(volumeUUID: event.volumeUUID, connectionToken: event.connectionToken)

    }

    /// Requests ejection for `volumeUUID` with an optional mount-epoch `connectionToken` (`.drives`).
    ///
    /// Strict hosts require the exact non-empty `connectionToken` from a live `MountedDriveEvent`.
    ///
    /// - Parameters:
    ///   - volumeUUID: Non-empty volume UUID to eject.
    ///   - connectionToken: Optional mount-epoch token forwarded verbatim to the host.
    ///
    /// - Throws: `MacHooServiceError`, `CancellationError`, or any host capability error.
    public func eject(volumeUUID: String, connectionToken: String?) async throws {

        try services.require(.drives)
        try Task.checkCancellation()
        let trimmedUUID = volumeUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUUID.isEmpty,
            trimmedUUID.count <= 128,
            !trimmedUUID.contains("\0"),
            !trimmedUUID.contains("\n"),
            !trimmedUUID.contains("\r")
        else {

            throw MacHooServiceError.invalidValue

        }
        if let connectionToken {

            let trimmedToken = connectionToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedToken.isEmpty,
                trimmedToken.count <= 128,
                !connectionToken.contains("\0"),
                !connectionToken.contains("\n"),
                !connectionToken.contains("\r")
            else {

                throw MacHooServiceError.invalidValue

            }

        }
        let drives = provider
        try await services.runCommand(requiring: .drives) {

            try await drives.ejectDrive(volumeUUID: trimmedUUID, connectionToken: connectionToken)

        }

    }

}
