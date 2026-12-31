import Foundation
import MacHooSDK

/// Drives plugin timers, debounces, and auto-dismiss schedules deterministically without real wall-clock sleeps.
@MainActor
public final class MockClock {

    // MARK: - Nested Types

    private struct ScheduledItem {

        let id: UInt64
        let fireAt: Date
        let action: @MainActor () -> Void

    }

    // MARK: - Properties

    /// Current simulated timestamp reported by the clock.
    public private(set) var now: Date

    private var nextID: UInt64 = 0
    private var scheduled: [ScheduledItem] = []

    // MARK: - Lifecycle

    /// Creates a deterministic mock clock anchored at a fixed starting timestamp.
    ///
    /// - Parameters:
    ///   - start: Initial simulated timestamp (defaults to a fixed epoch value for reproducible tests).
    public init(start: Date = Date(timeIntervalSince1970: 1_760_000_000)) {

        self.now = start

    }

    /// Drives the same scheduler used by scoped SDK events, without sleeping in tests.
    public var eventClock: MacHooEventClock {

        MacHooEventClock(now: { .seconds(self.now.timeIntervalSinceReferenceDate) }) { delay, action in

            let parts = delay.components
            let interval = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            let cancel = self.schedule(after: interval, action: action)
            return MacHooSubscription { cancel() }

        }

    }

    // MARK: - Scheduling & Time Control

    /// Schedules a callback to fire after the specified simulated delay and returns a cancellation closure.
    ///
    /// Negative delays are clamped to `0` so callbacks never schedule behind `now`.
    ///
    /// - Parameters:
    ///   - delay: Simulated time interval in seconds before `action` fires.
    ///   - action: Main-actor closure executed when `now` reaches or passes the target timestamp.
    ///
    /// - Returns: An idempotent closure that removes the pending callback if it has not yet fired.
    @discardableResult
    public func schedule(
        after delay: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> (@MainActor () -> Void) {

        nextID &+= 1
        let id     = nextID
        let target = now.addingTimeInterval(max(0, delay))
        scheduled.append(ScheduledItem(id: id, fireAt: target, action: action))

        return { [weak self] in
            self?.scheduled.removeAll { $0.id == id }
        }

    }

    /// Advances simulated time by `interval` seconds and fires every due callback in chronological order.
    ///
    /// Non-positive intervals are ignored when negative; a zero interval still flushes callbacks
    /// scheduled at `now`. Callbacks with identical fire timestamps execute in FIFO registration order.
    ///
    /// - Parameters:
    ///   - interval: Non-negative number of simulated seconds to advance.
    public func advance(by interval: TimeInterval) {

        guard interval >= 0 else { return }
        let target = now.addingTimeInterval(interval)

        // Re-query and re-sort `scheduled` on every iteration rather than taking an upfront snapshot:
        // a firing callback can legitimately cancel a sibling timer or schedule a new nested timer
        // that is also due before `target` (e.g. a 1 s repeating tick across a 5 s advance).
        //
        // WARNING: A callback that unconditionally reschedules itself with `delay <= 0` will spin
        // this loop forever because `now + 0 <= target` stays true indefinitely.
        while let next = scheduled
            .filter({ $0.fireAt <= target })
            .sorted(by: { lhs, rhs in
                if lhs.fireAt != rhs.fireAt { return lhs.fireAt < rhs.fireAt }
                // Monotonic `id` tie-breaker keeps same-instant timers strictly FIFO.
                return lhs.id < rhs.id
            })
            .first
        {

            now = next.fireAt
            scheduled.removeAll { $0.id == next.id }
            next.action()

        }

        now = target

    }

    /// Returns the number of scheduled callbacks awaiting execution.
    public var pendingCount: Int { scheduled.count }

    /// Removes all pending callbacks without firing them.
    public func cancelAll() {

        scheduled.removeAll()

    }

}
