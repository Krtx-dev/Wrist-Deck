import Testing
import Foundation

@Suite("Digital Crown interpretation")
struct CrownInterpreterTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Scroll mode turns positive Crown deltas into downward pixel scrolling")
    func scroll() {
        var c = CrownInterpreter(settings: CrownSettings())
        guard case .scroll(let dx, let dy) = c.interpret(delta: 0.1, velocity: 0, mode: .verticalScroll, now: t0) else {
            Issue.record("expected scroll"); return
        }
        #expect(dx == 0)
        #expect(dy < 0)
        #expect(abs(dy) == 0.1 * CrownInterpreter.basePixelsPerUnit)
    }

    @Test("Reversal flips scroll direction")
    func reversed() {
        var s = CrownSettings(); s.reversed = true
        var c = CrownInterpreter(settings: s)
        if case .scroll(_, let dy) = c.interpret(delta: 0.1, velocity: 0, mode: .verticalScroll, now: t0) { #expect(dy > 0) }
        else { Issue.record("expected scroll") }
    }

    @Test("Horizontal mode scrolls on the X axis")
    func horizontal() {
        var c = CrownInterpreter(settings: CrownSettings())
        if case .scroll(let dx, let dy) = c.interpret(delta: 0.1, velocity: 0, mode: .horizontalScroll, now: t0) {
            #expect(dy == 0); #expect(dx != 0)
        } else { Issue.record("expected scroll") }
    }

    @Test("Acceleration increases scroll distance at high velocity")
    func acceleration() {
        var c = CrownInterpreter(settings: CrownSettings())
        guard case .scroll(_, let slow) = c.interpret(delta: 0.1, velocity: 0, mode: .verticalScroll, now: t0),
              case .scroll(_, let fast) = c.interpret(delta: 0.1, velocity: 8, mode: .verticalScroll, now: t0) else {
            Issue.record("expected scroll"); return
        }
        #expect(abs(fast) > abs(slow) * 2)
    }

    @Test("Line mode accumulates fractional movement")
    func lineMode() {
        var s = CrownSettings(); s.continuousScroll = false
        var c = CrownInterpreter(settings: s)
        var lines = 0
        for _ in 0..<10 {
            if case .scrollLines(_, let dy) = c.interpret(delta: 0.02, velocity: 0, mode: .verticalScroll, now: t0) { lines += dy }
        }
        #expect(lines == -1) // 10 × 0.02 × 320 px ÷ 40 px/line ≈ 1.6 lines → 1 whole line
    }

    @Test("Discrete modes aggregate deltas into steps")
    func steps() {
        var c = CrownInterpreter(settings: CrownSettings()) // step 0.12
        #expect(c.interpret(delta: 0.05, velocity: 0, mode: .volume, now: t0) == .none)
        #expect(c.interpret(delta: 0.05, velocity: 0, mode: .volume, now: t0.addingTimeInterval(0.1)) == .none)
        #expect(c.interpret(delta: 0.05, velocity: 0, mode: .volume, now: t0.addingTimeInterval(0.2)) == .steps(1))
    }

    @Test("Reversing direction resets accumulated travel")
    func directionChange() {
        var c = CrownInterpreter(settings: CrownSettings())
        _ = c.interpret(delta: 0.1, velocity: 0, mode: .browserTabs, now: t0)
        #expect(c.interpret(delta: -0.13, velocity: 0, mode: .browserTabs, now: t0.addingTimeInterval(0.2)) == .steps(-1))
    }

    @Test("Step cooldown limits step rate and caps bursts")
    func cooldown() {
        var s = CrownSettings(); s.cooldownMs = 200
        var c = CrownInterpreter(settings: s)
        #expect(c.interpret(delta: 0.12, velocity: 0, mode: .slides, now: t0) == .steps(1))
        #expect(c.interpret(delta: 0.12, velocity: 0, mode: .slides, now: t0.addingTimeInterval(0.05)) == .none)
        // A huge burst during cooldown is capped.
        _ = c.interpret(delta: 50, velocity: 0, mode: .slides, now: t0.addingTimeInterval(0.1))
        #expect(c.interpret(delta: 0.001, velocity: 0, mode: .slides, now: t0.addingTimeInterval(0.5)) == .steps(CrownInterpreter.maxStepsPerEvent))
    }

    @Test("Non-finite and zero deltas are ignored")
    func invalid() {
        var c = CrownInterpreter(settings: CrownSettings())
        #expect(c.interpret(delta: .nan, velocity: 0, mode: .verticalScroll, now: t0) == .none)
        #expect(c.interpret(delta: 0, velocity: 0, mode: .verticalScroll, now: t0) == .none)
        #expect(c.interpret(delta: 1, velocity: .infinity, mode: .verticalScroll, now: t0) == .none)
    }
}

@Suite("Event outbox (coalescing and bounded queue)")
struct EventOutboxTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Consecutive Crown deltas are summed into one event")
    func coalesceCrown() {
        var o = EventOutbox()
        for _ in 0..<50 { o.enqueue(.crown(delta: 0.01, velocity: 1), at: t0) }
        #expect(o.count == 1)
        guard case .crown(let d, _) = o.items[0].payload else { Issue.record("expected crown"); return }
        #expect(abs(d - 0.5) < 1e-9)
    }

    @Test("Coalescing preserves ordering relative to discrete events")
    func ordering() {
        var o = EventOutbox()
        let id = UUID()
        o.enqueue(.crown(delta: 0.1, velocity: 0), at: t0)
        o.enqueue(.button(id: id), at: t0)
        o.enqueue(.crown(delta: 0.1, velocity: 0), at: t0)
        #expect(o.count == 3)
        o.enqueue(.pointerMove(dx: 1, dy: 1), at: t0)
        o.enqueue(.pointerMove(dx: 2, dy: 3), at: t0)
        #expect(o.items.last?.payload == .pointerMove(dx: 3, dy: 4))
    }

    @Test("Queue is bounded and drops continuous events first")
    func bounded() {
        var o = EventOutbox(capacity: 4)
        o.enqueue(.crown(delta: 1, velocity: 0), at: t0)
        for _ in 0..<6 { o.enqueue(.button(id: UUID()), at: t0) }
        #expect(o.count == 4)
        #expect(!o.items.contains { $0.payload.isContinuous })
        #expect(o.droppedCount == 3)
    }

    @Test("Stale events are discarded instead of being sent late")
    func stale() {
        var o = EventOutbox()
        o.enqueue(.crown(delta: 1, velocity: 0), at: t0)
        o.enqueue(.button(id: UUID()), at: t0)
        let batch = o.takeBatch(max: 10, now: t0.addingTimeInterval(1))
        #expect(batch.count == 1) // crown older than 0.5 s dropped, button kept
        #expect(o.takeBatch(max: 10, now: t0.addingTimeInterval(5)).isEmpty)
    }

    @Test("Only discrete events are re-queued after a failure")
    func requeue() {
        var o = EventOutbox()
        let failed = [EventOutbox.Pending(payload: .crown(delta: 1, velocity: 0), createdAt: t0),
                      EventOutbox.Pending(payload: .click(.left), createdAt: t0)]
        o.requeueDiscrete(failed)
        #expect(o.items.map(\.payload) == [.click(.left)])
    }
}

@Suite("Wrist pointer mapping")
struct WristPointerTests {
    @Test("Tilt inside the dead zone does not move the pointer")
    func deadZone() {
        var m = WristPointerMapper(settings: WristPointerSettings())
        var total = 0.0
        for _ in 0..<50 { let d = m.update(pitch: 3, roll: -3, dt: 0.02); total += abs(d.dx) + abs(d.dy) }
        #expect(total == 0)
    }

    @Test("Tilt beyond the dead zone moves the pointer in the tilt direction")
    func moves() {
        var m = WristPointerMapper(settings: WristPointerSettings())
        var dx = 0.0, dy = 0.0
        for _ in 0..<50 { let d = m.update(pitch: -15, roll: 20, dt: 0.02); dx += d.dx; dy += d.dy }
        #expect(dx > 0)
        #expect(dy < 0)
    }

    @Test("Higher sensitivity moves further")
    func sensitivity() {
        var a = WristPointerMapper(settings: WristPointerSettings())
        var s = WristPointerSettings(); s.sensitivity = 2
        var b = WristPointerMapper(settings: s)
        var da = 0.0, db = 0.0
        for _ in 0..<50 { da += a.update(pitch: 0, roll: 15, dt: 0.02).dx; db += b.update(pitch: 0, roll: 15, dt: 0.02).dx }
        #expect(db > da * 1.8)
    }

    @Test("Drift correction adapts neutral while resting")
    func drift() {
        var m = WristPointerMapper(settings: WristPointerSettings())
        for _ in 0..<500 { _ = m.update(pitch: 3, roll: 3, dt: 0.02) } // resting slightly off-centre for 10 s
        #expect(m.neutralRoll > 1)
        #expect(m.neutralPitch > 1)
    }

    @Test("Recenter resets neutral and velocity")
    func recenter() {
        var m = WristPointerMapper(settings: WristPointerSettings())
        _ = m.update(pitch: 0, roll: 30, dt: 0.02)
        m.recenter(pitch: 0, roll: 30)
        #expect(m.update(pitch: 0, roll: 30, dt: 0.02).dx == 0)
    }

    @Test("Wrist flick fires once per flick with cooldown")
    func flick() {
        var g = WatchGestureRecognizer()
        var out: [WristGesture] = []
        let rates: [Double] = [0, 2, 9, 10, 4, 0, -1, 0, 9, 0, 0]
        for (i, r) in rates.enumerated() { if let x = g.process(rotationRateX: r, timestamp: Double(i) * 0.05) { out.append(x) } }
        #expect(out == [.flickUp]) // second spike is inside the 0.7 s cooldown
        if let x = g.process(rotationRateX: -9, timestamp: 2) { out.append(x) }
        #expect(out == [.flickUp, .flickDown])
    }
}
