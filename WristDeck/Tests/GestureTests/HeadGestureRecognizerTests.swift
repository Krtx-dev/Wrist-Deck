import Testing
import Foundation

@Suite("Head gesture recognition")
struct HeadGestureRecognizerTests {
    private func run(_ samples: [HeadMotionSample], recognizer: inout HeadGestureRecognizer) -> [RecognizedHeadGesture] {
        samples.compactMap { recognizer.process($0) }
    }

    private func detect(_ pattern: SyntheticHeadMotion.Pattern, enabled: Set<HeadGesture>? = nil, seed: UInt64 = 7,
                        thresholds: HeadGestureThresholds = HeadGestureThresholds()) -> [RecognizedHeadGesture] {
        var r = HeadGestureRecognizer(thresholds: thresholds)
        if let enabled { r.enabledGestures = enabled }
        return run(SyntheticHeadMotion.samples(pattern, seed: seed), recognizer: &r)
    }

    @Test("A deliberate nod is recognised exactly once")
    func nod() {
        for seed in UInt64(1)...10 {
            let g = detect(.nod, seed: seed)
            #expect(g.map(\.gesture) == [.nod], "seed \(seed)")
            #expect((g.first?.confidence ?? 0) >= 0.55)
        }
    }

    @Test("A deliberate head shake is recognised exactly once")
    func shake() {
        for seed in UInt64(1)...10 {
            #expect(detect(.shake, seed: seed).map(\.gesture) == [.shake], "seed \(seed)")
        }
    }

    @Test("Left and right tilts are classified by direction")
    func tilts() {
        #expect(detect(.tiltLeft).map(\.gesture) == [.tiltLeft])
        #expect(detect(.tiltRight).map(\.gesture) == [.tiltRight])
    }

    @Test("Swapping tilt direction mirrors the classification")
    func swappedTilt() {
        var t = HeadGestureThresholds()
        t.swapTiltDirection = true
        #expect(detect(.tiltLeft, thresholds: t).map(\.gesture) == [.tiltRight])
    }

    @Test("Ordinary head movement does not trigger any default gesture",
          arguments: SyntheticHeadMotion.Pattern.allCases.filter(\.isOrdinaryMovement))
    func ordinaryMovementRejected(_ pattern: SyntheticHeadMotion.Pattern) {
        for seed in UInt64(1)...5 {
            #expect(detect(pattern, seed: seed).isEmpty, "\(pattern.title) seed \(seed)")
        }
    }

    @Test("Look up/down are disabled by default and work when enabled")
    func lookGestures() {
        #expect(detect(.lookUp).isEmpty)
        #expect(detect(.lookDown).isEmpty)
        let all = Set(HeadGesture.allCases)
        #expect(detect(.lookUp, enabled: all).map(\.gesture) == [.lookUp])
        #expect(detect(.lookDown, enabled: all).map(\.gesture) == [.lookDown])
        #expect(HeadGesture.lookUp.isExperimental && HeadGesture.lookDown.isExperimental)
    }

    @Test("A nod does not also produce a look-down when look gestures are enabled")
    func nodIsNotLook() {
        let g = detect(.nod, enabled: Set(HeadGesture.allCases))
        #expect(g.map(\.gesture) == [.nod])
    }

    @Test("Disabled gestures are never reported")
    func disabledGesture() {
        #expect(detect(.nod, enabled: [.shake]).isEmpty)
    }

    @Test("Cooldown suppresses a second gesture immediately after the first")
    func cooldown() {
        var t = HeadGestureThresholds()
        t.cooldown = 5
        var r = HeadGestureRecognizer(thresholds: t)
        let first = SyntheticHeadMotion.samples(.nod, start: 0)
        let second = SyntheticHeadMotion.samples(.shake, start: (first.last?.timestamp ?? 0) + 0.02)
        let out = run(first + second, recognizer: &r)
        #expect(out.map(\.gesture) == [.nod])
    }

    @Test("After the cooldown a new gesture is recognised")
    func afterCooldown() {
        var r = HeadGestureRecognizer()
        let first = SyntheticHeadMotion.samples(.nod, start: 0)
        // Bridge with neutral samples so there is no gap reset, then a shake.
        let bridgeStart = (first.last?.timestamp ?? 0) + 0.02
        let bridge = (0..<50).map { HeadMotionSample(timestamp: bridgeStart + Double($0) * 0.02, pitch: 0, yaw: 0, roll: 0) }
        let second = SyntheticHeadMotion.samples(.shake, start: (bridge.last?.timestamp ?? 0) + 0.02)
        #expect(run(first + bridge + second, recognizer: &r).map(\.gesture) == [.nod, .shake])
    }

    @Test("Holding a tilt fires once (hysteresis) until the head returns to neutral")
    func tiltHoldFiresOnce() {
        var r = HeadGestureRecognizer()
        var samples: [HeadMotionSample] = []
        var t = 0.0
        for _ in 0..<20 { samples.append(.init(timestamp: t, pitch: 0, yaw: 0, roll: 0)); t += 0.02 }
        for i in 0..<10 { samples.append(.init(timestamp: t, pitch: 0, yaw: 0, roll: Double(i) * 3)); t += 0.02 }
        for _ in 0..<200 { samples.append(.init(timestamp: t, pitch: 0, yaw: 0, roll: 28)); t += 0.02 } // 4 s hold
        #expect(run(samples, recognizer: &r).map(\.gesture) == [.tiltRight])
    }

    @Test("Small movements below threshold are ignored even if fast")
    func smallFastMovement() {
        var r = HeadGestureRecognizer()
        let samples = (0..<150).map { i -> HeadMotionSample in
            let t = Double(i) * 0.02
            return HeadMotionSample(timestamp: t, pitch: 3 * sin(t * 30), yaw: 3 * sin(t * 25), roll: 0)
        }
        #expect(run(samples, recognizer: &r).isEmpty)
    }

    @Test("Out-of-order and non-finite samples are rejected")
    func badSamples() {
        var r = HeadGestureRecognizer()
        #expect(r.process(.init(timestamp: 1, pitch: 0, yaw: 0, roll: 0)) == nil)
        #expect(r.process(.init(timestamp: 0.5, pitch: 40, yaw: 0, roll: 0)) == nil)
        #expect(r.process(.init(timestamp: 2, pitch: .nan, yaw: 0, roll: 0)) == nil)
        #expect(r.lastSample?.timestamp == 1)
    }

    @Test("A gap in samples (disconnection) resets partial gesture state")
    func gapResets() {
        var r = HeadGestureRecognizer()
        let nod = SyntheticHeadMotion.samples(.nod, start: 0)
        // First down-up of a nod (0.3 s rest + 0.4 s), a 2 s gap, then the rest: must not combine.
        let half = 35
        let firstHalf = Array(nod.prefix(half))
        let secondHalf = nod.suffix(from: half).map { s -> HeadMotionSample in var c = s; c.timestamp += 2; return c }
        #expect(run(firstHalf + secondHalf, recognizer: &r).isEmpty)
    }

    @Test("Higher sensitivity accepts smaller nods")
    func sensitivity() {
        // A 9° nod (smaller than the 15° synthetic default).
        let small = SyntheticHeadMotion.samples(.nod).map { s -> HeadMotionSample in var c = s; c.pitch *= 0.5; return c }
        var normal = HeadGestureRecognizer()
        #expect(run(small, recognizer: &normal).isEmpty)
        var t = HeadGestureThresholds()
        t.sensitivity = 2
        var sensitive = HeadGestureRecognizer(thresholds: t)
        #expect(run(small, recognizer: &sensitive).map(\.gesture) == [.nod])
    }
}

@Suite("Orientation and calibration")
struct CalibrationTests {
    @Test("Quaternion Euler conversion round-trips (CMAttitude convention)")
    func eulerRoundTrip() {
        for (p, r, y) in [(10.0, 0.0, 0.0), (0, 20, 0), (0, 0, 30), (12, -15, 40), (-30, 25, -60)] {
            let q = Quaternion(pitch: p.radians, roll: r.radians, yaw: y.radians)
            let e = q.euler
            #expect(abs(e.pitch.degrees - p) < 1e-6)
            #expect(abs(e.roll.degrees - r) < 1e-6)
            #expect(abs(e.yaw.degrees - y) < 1e-6)
        }
    }

    @Test("Relative orientation removes the neutral pose")
    func relativeOrientation() {
        let neutral = Quaternion(pitch: (-12.0).radians, roll: 4.0.radians, yaw: 70.0.radians)
        // Looking 15° further down from the neutral pose.
        let current = neutral * Quaternion(axisX: (-15.0).radians)
        let rel = current.relative(to: neutral).euler
        #expect(abs(rel.pitch.degrees + 15) < 1e-6)
        #expect(abs(rel.yaw.degrees) < 1e-6)
        #expect(abs(rel.roll.degrees) < 1e-6)
    }

    @Test("Calibration succeeds when the head is still")
    func calibrationStill() {
        var c = HeadCalibrator()
        let base = Quaternion(pitch: 0.1, roll: -0.05, yaw: 1.2)
        var result: Result<Quaternion, HeadCalibrator.Failure>?
        var t = 0.0
        while result == nil {
            let jitter = Quaternion(pitch: 0.003 * sin(t * 10), roll: 0.002, yaw: 0.001)
            result = c.add(base * jitter, at: t)
            t += 0.04
        }
        guard case .success(let q) = result else { Issue.record("calibration failed: \(String(describing: result))"); return }
        #expect(q.angle(to: base).degrees < 1)
    }

    @Test("Calibration fails when the head moves")
    func calibrationMoving() {
        var c = HeadCalibrator()
        var result: Result<Quaternion, HeadCalibrator.Failure>?
        var t = 0.0
        while result == nil {
            result = c.add(Quaternion(pitch: 0, roll: 0, yaw: t * 0.5), at: t)
            t += 0.04
        }
        if case .failure(.unstable) = result {} else { Issue.record("expected unstable, got \(String(describing: result))") }
    }

    @Test("Calibration needs enough samples")
    func calibrationSparse() {
        var c = HeadCalibrator()
        _ = c.add(.identity, at: 0)
        let r = c.add(.identity, at: 1.5)
        #expect(r == .failure(.notEnoughSamples))
    }
}
