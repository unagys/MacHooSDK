import Foundation

/// A single extension activation owns its derived streams. Raw MacHooSignal tokens keep their original lifetime.
@MainActor
public final class MacHooLifetime {

    private var tokens: [UUID: MacHooSubscription] = [:]
    private var relays: [ObjectIdentifier: AnyObject] = [:]
    private var domains: [PluginPermission: MacHooLifetime] = [:]
    private var permissionToken: MacHooSubscription?
    public private(set) var active = true
    public var subscriptionCount: Int {

        tokens.count + domains.values.reduce(0) { $0 + $1.subscriptionCount }

    }

    public init() {}

    func track(_ report: MacHooPermissionReport?) {

        permissionToken = report?.changes.connect { [weak self] allowed in

            guard let self else { return }
            for permission in domains.keys.filter({ !allowed.contains($0) }) {

                domains.removeValue(forKey: permission)?.disconnect()

            }

        }

    }

    func domain(_ permission: PluginPermission) -> MacHooLifetime {

        if let existing = domains[permission] { return existing }
        let scope = MacHooLifetime()
        if active { domains[permission] = scope } else { scope.disconnect() }
        return scope

    }

    func retain(_ token: MacHooSubscription) -> MacHooSubscription {

        guard active else { token.disconnect(); return token }
        let id = UUID()
        tokens[id] = token
        token.onFinish { [weak self] in self?.tokens[id] = nil }
        return token

    }

    public func disconnect() {

        active = false
        permissionToken?.disconnect()
        permissionToken = nil
        let scoped = domains
        domains.removeAll()
        for scope in scoped.values { scope.disconnect() }
        let pending = tokens
        tokens.removeAll()
        for token in pending.values { token.disconnect() }

    }

    public func events<Value>(_ source: MacHooSignal<Value>) -> MacHooEvents<Value> {

        MacHooEvents(owner: self) { handler in source.connect(handler) }

    }

    /// Share one service registration across projections without changing raw signal token semantics.
    func shared<Value>(_ source: MacHooSignal<Value>) -> MacHooEvents<Value> {

        MacHooEvents(owner: self) { [weak self] receive in

            guard let self, active else { return MacHooSubscription {} }
            let id = ObjectIdentifier(source)
            let relay = relays[id] as? EventRelay<Value> ?? EventRelay(source)
            relays[id] = relay
            let token = relay.events.connect(receive)
            token.onFinish { [weak self, weak relay] in

                guard let relay, relay.events.listenerCount == 0 else { return }
                relay.connection.disconnect()
                self?.relays[id] = nil

            }
            return token

        }

    }

}

@MainActor
private final class EventRelay<Value: Sendable> {

    let events = MacHooSignal<Value>()
    let connection: MacHooSubscription

    init(_ source: MacHooSignal<Value>) {

        connection = source.connect { [weak events] value in events?.emit(value) }

    }

}

public enum MacHooEventError: Error, Equatable { case timeout, inactive }

/// A lazy projection. Operators allocate work only after a terminal subscription.
@MainActor
public struct MacHooEvents<Value: Sendable> {

    typealias Sink = @MainActor (Value) -> Void
    weak var owner: MacHooLifetime?
    let subscribe: (@escaping Sink) -> MacHooSubscription

    /// Receives future values. The activation retains this token until explicit cancellation or teardown.
    @discardableResult
    public func connect(_ handler: @escaping @MainActor (Value) -> Void) -> MacHooSubscription {

        guard let owner, owner.active else { return MacHooSubscription {} }
        return owner.retain(subscribe(handler))

    }

    /// Disconnect before delivery, including for reentrant emissions.
    @discardableResult
    public func once(_ handler: @escaping @MainActor (Value) -> Void) -> MacHooSubscription {

        let slot = WeakToken()
        let token = connect { value in

            slot.token?.disconnect()
            handler(value)

        }
        slot.token = token
        return token

    }

    /// Serial async delivery with a single replaceable pending sample.
    @discardableResult
    public func connectAsync(_ handler: @escaping @MainActor (Value) async -> Void) -> MacHooSubscription {

        guard let owner, owner.active else { return MacHooSubscription {} }
        let delivery = Delivery<Value>()
        let upstream = subscribe { value in

            delivery.pending = .some(value)
            guard delivery.task == nil else { return }
            delivery.task = Task { @MainActor in

                defer { delivery.task = nil }
                while !Task.isCancelled, let next = delivery.pending {

                    delivery.pending = nil
                    await handler(next)

                }

            }

        }
        return owner.retain(MacHooSubscription { upstream.disconnect(); delivery.cancel() })

    }

    /// Wait for one future event. Cancellation, timeout and deactivation all remove the listener.
    public func wait(timeout: Duration? = nil, clock: MacHooEventClock = .continuous) async throws -> Value {

        try Task.checkCancellation()
        guard let owner, owner.active else { throw MacHooEventError.inactive }
        let pending = PendingEvent<Value>()
        return try await withTaskCancellationHandler {

            try await withCheckedThrowingContinuation { continuation in

                pending.continuation = continuation
                let token = connect { value in pending.finish(.success(value)) }
                pending.token = token
                token.onFinish { pending.finish(.failure(CancellationError())) }
                if let timeout {

                    pending.timer = clock.schedule(max(.zero, timeout)) {
                        pending.finish(.failure(MacHooEventError.timeout))

                    }

                }

            }

        } onCancel: {

            Task { @MainActor in pending.finish(.failure(CancellationError())) }

        }

    }

    public func map<Output>(_ transform: @escaping @MainActor (Value) -> Output) -> MacHooEvents<Output> {

        .init(owner: owner) { receive in subscribe { receive(transform($0)) } }

    }

    public func compactMap<Output>(_ transform: @escaping @MainActor (Value) -> Output?) -> MacHooEvents<Output> {

        .init(owner: owner) { receive in subscribe { if let output = transform($0) { receive(output) } } }

    }

    public func filter(_ predicate: @escaping @MainActor (Value) -> Bool) -> Self {

        .init(owner: owner) { receive in subscribe { if predicate($0) { receive($0) } } }

    }

    public func removeDuplicates(
        by equal: @escaping @MainActor (Value, Value) -> Bool
    ) -> Self {

        .init(owner: owner) { receive in

            var last: Value?
            return subscribe { value in

                if let last, equal(last, value) { return }
                last = .some(value)
                receive(value)

            }

        }

    }

    public func removeDuplicates() -> Self where Value: Equatable { removeDuplicates(by: { $0 == $1 }) }

    /// Deliver the most recent sample after the input has been quiet for the interval.
    public func debounce(_ interval: Duration, clock: MacHooEventClock = .continuous) -> Self {

        .init(owner: owner) { receive in

            var work: MacHooSubscription?
            let upstream = subscribe { value in

                work?.disconnect()
                work = clock.schedule(max(.zero, interval)) { receive(value) }

            }
            return MacHooSubscription { upstream.disconnect(); work?.disconnect() }

        }

    }

    /// Leading-edge throttle, with no queued timer or trailing callback.
    public func throttle(_ interval: Duration, clock: MacHooEventClock = .continuous) -> Self {

        .init(owner: owner) { receive in

            var next: Duration?
            return subscribe { value in

                let now = clock.now()
                if let next, now < next { return }
                next = now + max(.zero, interval)
                receive(value)

            }

        }

    }

}

@MainActor
private final class WeakToken {

    weak var token: MacHooSubscription?

}

@MainActor
private final class Delivery<Value: Sendable> {

    var task: Task<Void, Never>?
    var pending: Value?

    func cancel() {

        task?.cancel()
        pending = nil

    }

}

@MainActor
private final class PendingEvent<Value: Sendable> {

    var continuation: CheckedContinuation<Value, any Error>?
    weak var token: MacHooSubscription?
    var timer: MacHooSubscription?

    func finish(_ result: Result<Value, any Error>) {

        guard let continuation else { return }
        self.continuation = nil
        timer?.disconnect()
        timer = nil
        token?.disconnect()
        continuation.resume(with: result)

    }

}

/// Injectable monotonic time for debounce and throttle.
@MainActor
public struct MacHooEventClock {

    let now: @MainActor () -> Duration
    let schedule: @MainActor (Duration, @escaping @MainActor () -> Void) -> MacHooSubscription

    public init(
        now: @escaping @MainActor () -> Duration,
        schedule: @escaping @MainActor (Duration, @escaping @MainActor () -> Void) -> MacHooSubscription
    ) {

        self.now = now
        self.schedule = schedule

    }

    public static var continuous: Self {

        let origin = ContinuousClock.now
        return Self(now: { origin.duration(to: .now) }) { delay, action in

            let task = Task { @MainActor in

                do { try await Task.sleep(for: delay, tolerance: delay / 10) } catch { return }
                if !Task.isCancelled { action() }

            }
            return MacHooSubscription { task.cancel() }

        }

    }

}

/// Current state and changes share the main actor. Register before replay so a callback may safely write back.
@MainActor
public struct MacHooState<Value: Sendable & Equatable> {

    private let read: @MainActor () -> Value
    public let changes: MacHooEvents<Value>
    public var current: Value { read() }

    public init(current: @escaping @MainActor () -> Value, events: MacHooEvents<Value>) {

        read = current
        changes = MacHooEvents(owner: events.owner) { receive in

            var last = current()
            return events.subscribe { value in

                guard last != value else { return }
                last = value
                receive(value)

            }

        }

    }

    @discardableResult
    public func observe(_ handler: @escaping @MainActor (Value) -> Void) -> MacHooSubscription {

        let token = changes.connect(handler)
        if changes.owner?.active == true { handler(current) }
        return token

    }

    public func map<Output: Sendable & Equatable>(
        _ transform: @escaping @MainActor (Value) -> Output
    ) -> MacHooState<Output> {

        .init(current: { transform(read()) }, events: changes.map(transform))

    }

}
