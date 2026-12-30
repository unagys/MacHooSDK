import Foundation

/// Deterministic manual clock for testing plugin timers, debounces, and auto-dismiss schedules
/// without real wall-clock sleeps.
@MainActor
public final class MockClock {

    private struct ScheduledItem {

        let id: UInt64
        let fireAt: Date
        let action: @MainActor () -> Void

    }

    /// Current simulated time.
    public private(set) var now: Date

    private var nextID: UInt64 = 0
    private var scheduled: [ScheduledItem] = []

    public init(start: Date = Date(timeIntervalSince1970: 1_760_000_000)) {

        self.now = start

    }

    /// Schedules `action` to fire after `delay` seconds of simulated time. Returns a cancellation closure.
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

    /// Advances simulated time by `interval` seconds and fires every due scheduled callback in order.
    public func advance(by interval: TimeInterval) {

        guard interval >= 0 else { return }
        let target = now.addingTimeInterval(interval)

        while let next = scheduled
            .filter({ $0.fireAt <= target })
            .sorted(by: { lhs, rhs in
                if lhs.fireAt != rhs.fireAt { return lhs.fireAt < rhs.fireAt }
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

    /// Number of pending scheduled callbacks.
    public var pendingCount: Int { scheduled.count }

    /// Cancels all pending callbacks.
    public func cancelAll() {

        scheduled.removeAll()

    }

}
