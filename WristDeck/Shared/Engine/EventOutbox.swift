import Foundation

/// Bounded, coalescing queue of outgoing input on the Watch.
///
/// - Consecutive Crown deltas are summed and consecutive pointer moves are merged, so a burst
///   of high-frequency updates becomes a single small request.
/// - The queue is bounded; when full, continuous events are dropped first.
/// - Discrete events older than `maxDiscreteAge` are discarded rather than executed late.
struct EventOutbox: Sendable {
    struct Pending: Equatable, Sendable {
        var payload: InputPayload
        var createdAt: Date
    }

    let capacity: Int
    var maxDiscreteAge: TimeInterval
    var maxContinuousAge: TimeInterval
    private(set) var items: [Pending] = []
    private(set) var droppedCount = 0

    init(capacity: Int = 48, maxDiscreteAge: TimeInterval = 2.0, maxContinuousAge: TimeInterval = 0.5) {
        self.capacity = max(capacity, 2)
        self.maxDiscreteAge = maxDiscreteAge
        self.maxContinuousAge = maxContinuousAge
    }

    var isEmpty: Bool { items.isEmpty }
    var count: Int { items.count }

    mutating func enqueue(_ payload: InputPayload, at now: Date) {
        if let last = items.last {
            switch (last.payload, payload) {
            case let (.crown(d1, v1), .crown(d2, v2)):
                items[items.count - 1].payload = .crown(delta: d1 + d2, velocity: abs(v2) > abs(v1) ? v2 : v1)
                items[items.count - 1].createdAt = now
                return
            case let (.pointerMove(x1, y1), .pointerMove(x2, y2)):
                items[items.count - 1].payload = .pointerMove(dx: x1 + x2, dy: y1 + y2)
                items[items.count - 1].createdAt = now
                return
            default:
                break
            }
        }
        items.append(Pending(payload: payload, createdAt: now))
        while items.count > capacity {
            if let idx = items.firstIndex(where: { $0.payload.isContinuous }) {
                items.remove(at: idx)
            } else {
                items.removeFirst()
            }
            droppedCount += 1
        }
    }

    /// Removes and returns up to `max` fresh items, discarding stale ones.
    mutating func takeBatch(max: Int, now: Date) -> [Pending] {
        let before = items.count
        items.removeAll { item in
            let age = now.timeIntervalSince(item.createdAt)
            return age > (item.payload.isContinuous ? maxContinuousAge : maxDiscreteAge)
        }
        droppedCount += before - items.count
        let n = Swift.min(max, items.count)
        let batch = Array(items.prefix(n))
        items.removeFirst(n)
        return batch
    }

    /// Puts discrete events from a failed batch back at the front so they may be retried
    /// while still fresh. Continuous events are deliberately not retried.
    mutating func requeueDiscrete(_ batch: [Pending]) {
        let discrete = batch.filter { !$0.payload.isContinuous }
        items.insert(contentsOf: discrete, at: 0)
        droppedCount += batch.count - discrete.count
        while items.count > capacity { items.removeLast(); droppedCount += 1 }
    }

    mutating func dropContinuous() {
        let before = items.count
        items.removeAll { $0.payload.isContinuous }
        droppedCount += before - items.count
    }

    mutating func clear() {
        droppedCount += items.count
        items.removeAll()
    }
}
