import Foundation

/// One head-orientation sample relative to the calibrated neutral pose, in degrees.
struct HeadMotionSample: Equatable, Sendable {
    var timestamp: TimeInterval
    var pitch: Double // + up (chin raised)
    var yaw: Double   // + left turn
    var roll: Double  // + tilt towards the right shoulder

    init(timestamp: TimeInterval, pitch: Double, yaw: Double, roll: Double) {
        self.timestamp = timestamp
        self.pitch = pitch
        self.yaw = yaw
        self.roll = roll
    }
}

/// Tunable thresholds. `sensitivity` scales the spatial and velocity thresholds
/// (higher sensitivity ⇒ smaller movements are accepted).
struct HeadGestureThresholds: Codable, Equatable, Sendable {
    var sensitivity: Double = 1.0
    /// Exponential smoothing factor (0 = none, 0.9 = heavy).
    var smoothing: Double = 0.35
    var cooldown: TimeInterval = 0.9

    // Oscillation gestures (nod, shake)
    var nodMinSwingDegrees: Double = 9
    var shakeMinSwingDegrees: Double = 12
    var minSwingVelocity: Double = 45 // deg/s
    var oscillationWindow: TimeInterval = 1.4
    var nodSwings: Int = 3   // down-up-down
    var shakeSwings: Int = 3 // left-right-left
    /// Primary axis range must exceed each other axis by this ratio.
    var dominanceRatio: Double = 1.8

    // Tilt gestures
    var tiltDegrees: Double = 18
    var tiltHold: TimeInterval = 0.18
    var tiltMaxOnset: TimeInterval = 0.7
    var tiltCrossAxisLimit: Double = 14

    // Look up/down (experimental)
    var lookDegrees: Double = 22
    var lookHold: TimeInterval = 0.6
    var lookMaxOnset: TimeInterval = 0.8
    var lookCrossAxisLimit: Double = 12

    // Orientation conventions — exposed because headphone axes must be verified on hardware.
    var invertPitch: Bool = false
    var swapTiltDirection: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HeadGestureThresholds()
        func v<T: Decodable>(_ k: CodingKeys, _ f: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? f }
        sensitivity = v(.sensitivity, d.sensitivity)
        smoothing = v(.smoothing, d.smoothing)
        cooldown = v(.cooldown, d.cooldown)
        nodMinSwingDegrees = v(.nodMinSwingDegrees, d.nodMinSwingDegrees)
        shakeMinSwingDegrees = v(.shakeMinSwingDegrees, d.shakeMinSwingDegrees)
        minSwingVelocity = v(.minSwingVelocity, d.minSwingVelocity)
        oscillationWindow = v(.oscillationWindow, d.oscillationWindow)
        nodSwings = v(.nodSwings, d.nodSwings)
        shakeSwings = v(.shakeSwings, d.shakeSwings)
        dominanceRatio = v(.dominanceRatio, d.dominanceRatio)
        tiltDegrees = v(.tiltDegrees, d.tiltDegrees)
        tiltHold = v(.tiltHold, d.tiltHold)
        tiltMaxOnset = v(.tiltMaxOnset, d.tiltMaxOnset)
        tiltCrossAxisLimit = v(.tiltCrossAxisLimit, d.tiltCrossAxisLimit)
        lookDegrees = v(.lookDegrees, d.lookDegrees)
        lookHold = v(.lookHold, d.lookHold)
        lookMaxOnset = v(.lookMaxOnset, d.lookMaxOnset)
        lookCrossAxisLimit = v(.lookCrossAxisLimit, d.lookCrossAxisLimit)
        invertPitch = v(.invertPitch, d.invertPitch)
        swapTiltDirection = v(.swapTiltDirection, d.swapTiltDirection)
    }

    var scale: Double { 1 / sensitivity.clamped(0.4, 2.5) }
}

struct RecognizedHeadGesture: Equatable, Sendable {
    var gesture: HeadGesture
    var confidence: Double
    var timestamp: TimeInterval
}

/// Tracks reversals of a 1-D signal using a hysteresis threshold ("zig-zag"), producing
/// legs (monotonic movements of at least `minSwing`). Small jitter never registers.
struct SwingTracker: Sendable {
    struct Point: Equatable, Sendable { var value: Double; var time: TimeInterval }
    struct Leg: Equatable, Sendable {
        var from: Point
        var to: Point
        var amplitude: Double { abs(to.value - from.value) }
        var duration: TimeInterval { max(to.time - from.time, 1e-3) }
        var velocity: Double { amplitude / duration }
        var direction: Int { to.value >= from.value ? 1 : -1 }
    }

    var minSwing: Double
    private(set) var confirmed: [Leg] = []
    private var pivot: Point?
    private var extreme: Point?
    private var lowSeen: Point?
    private var highSeen: Point?
    private var direction = 0

    init(minSwing: Double) { self.minSwing = minSwing }

    mutating func reset() {
        confirmed.removeAll()
        pivot = nil; extreme = nil; lowSeen = nil; highSeen = nil
        direction = 0
    }

    mutating func add(_ value: Double, at time: TimeInterval) {
        let p = Point(value: value, time: time)
        if direction == 0 {
            if lowSeen == nil || value < lowSeen!.value { lowSeen = p }
            if highSeen == nil || value > highSeen!.value { highSeen = p }
            guard let lo = lowSeen, let hi = highSeen, hi.value - lo.value >= minSwing else { return }
            if hi.time > lo.time { direction = 1; pivot = lo; extreme = hi } else { direction = -1; pivot = hi; extreme = lo }
            return
        }
        guard let ext = extreme, let piv = pivot else { return }
        if direction == 1 {
            if value > ext.value { extreme = p }
            else if ext.value - value >= minSwing {
                confirmed.append(Leg(from: piv, to: ext))
                pivot = ext; extreme = p; direction = -1
            }
        } else {
            if value < ext.value { extreme = p }
            else if value - ext.value >= minSwing {
                confirmed.append(Leg(from: piv, to: ext))
                pivot = ext; extreme = p; direction = 1
            }
        }
    }

    /// Confirmed legs plus the in-progress leg if it already exceeds `minSwing`.
    func legs(since start: TimeInterval) -> [Leg] {
        var out = confirmed.filter { $0.from.time >= start }
        if let piv = pivot, let ext = extreme, abs(ext.value - piv.value) >= minSwing, piv.time >= start {
            out.append(Leg(from: piv, to: ext))
        }
        return out
    }

    mutating func prune(before time: TimeInterval) {
        confirmed.removeAll { $0.to.time < time }
    }
}

/// Classifies deliberate head gestures from relative orientation samples.
///
/// Design goals:
/// - **Nod / shake** are oscillations: they need several alternating fast legs on the primary
///   axis within a short window, with the primary axis clearly dominating the others. Simply
///   looking down, or turning to look at another screen, produces a single leg and is rejected.
/// - **Tilts** need a fast onset beyond the threshold, a short hold, little pitch/yaw, and are
///   re-armed only after returning near neutral (hysteresis), so holding a tilt fires once.
/// - **Look up/down** (experimental) need a fast onset and a longer hold without oscillation.
/// - After any recognition a cooldown suppresses further gestures, and all trackers reset, so a
///   single physical gesture can never trigger twice (debouncing).
struct HeadGestureRecognizer: Sendable {
    var thresholds: HeadGestureThresholds {
        didSet { configureTrackers() }
    }
    var enabledGestures: Set<HeadGesture>

    private var pitchSwings: SwingTracker
    private var yawSwings: SwingTracker
    private var smoothed: HeadMotionSample?
    private var history: [HeadMotionSample] = []
    private var cooldownUntil: TimeInterval = -.infinity
    private var tiltArmed = true
    private var lookArmed = true
    private var tiltCandidate: (gesture: HeadGesture, since: TimeInterval, onset: TimeInterval)?
    private var lookCandidate: (gesture: HeadGesture, since: TimeInterval, onset: TimeInterval)?
    private var lastNeutralRollTime: TimeInterval = -.infinity
    private var lastNeutralPitchTime: TimeInterval = -.infinity
    private(set) var lastSample: HeadMotionSample?

    init(thresholds: HeadGestureThresholds = HeadGestureThresholds(),
         enabledGestures: Set<HeadGesture> = Set(HeadGesture.allCases.filter(\.enabledByDefault))) {
        self.thresholds = thresholds
        self.enabledGestures = enabledGestures
        pitchSwings = SwingTracker(minSwing: thresholds.nodMinSwingDegrees * thresholds.scale)
        yawSwings = SwingTracker(minSwing: thresholds.shakeMinSwingDegrees * thresholds.scale)
    }

    private mutating func configureTrackers() {
        pitchSwings.minSwing = thresholds.nodMinSwingDegrees * thresholds.scale
        yawSwings.minSwing = thresholds.shakeMinSwingDegrees * thresholds.scale
    }

    mutating func reset() {
        pitchSwings.reset()
        yawSwings.reset()
        smoothed = nil
        history.removeAll()
        tiltCandidate = nil
        lookCandidate = nil
        tiltArmed = true
        lookArmed = true
        lastNeutralRollTime = -.infinity
        lastNeutralPitchTime = -.infinity
        lastSample = nil
    }

    func isCoolingDown(at t: TimeInterval) -> Bool { t < cooldownUntil }

    /// Feeds one sample; returns a gesture when one is recognised.
    mutating func process(_ raw: HeadMotionSample) -> RecognizedHeadGesture? {
        guard raw.pitch.isFinite, raw.yaw.isFinite, raw.roll.isFinite else { return nil }
        var input = raw
        if thresholds.invertPitch { input.pitch = -input.pitch }
        if thresholds.swapTiltDirection { input.roll = -input.roll }

        // Reject out-of-order or duplicate timestamps; reset on large gaps (e.g. reconnection).
        if let last = lastSample {
            if input.timestamp <= last.timestamp { return nil }
            if input.timestamp - last.timestamp > 0.5 { reset() }
        }

        let alpha = 1 - thresholds.smoothing.clamped(0, 0.9)
        let s: HeadMotionSample
        if let prev = smoothed {
            s = HeadMotionSample(timestamp: input.timestamp,
                                 pitch: prev.pitch + alpha * (input.pitch - prev.pitch),
                                 yaw: prev.yaw + alpha * (input.yaw - prev.yaw),
                                 roll: prev.roll + alpha * (input.roll - prev.roll))
        } else {
            s = input
        }
        smoothed = s
        lastSample = s
        let t = s.timestamp

        history.append(s)
        let windowStart = t - max(thresholds.oscillationWindow, thresholds.lookHold + thresholds.lookMaxOnset) - 0.2
        if let idx = history.firstIndex(where: { $0.timestamp >= windowStart }), idx > 0 { history.removeFirst(idx) }

        pitchSwings.add(s.pitch, at: t)
        yawSwings.add(s.yaw, at: t)
        pitchSwings.prune(before: t - thresholds.oscillationWindow)
        yawSwings.prune(before: t - thresholds.oscillationWindow)

        let scale = thresholds.scale
        if abs(s.roll) < thresholds.tiltDegrees * scale * 0.5 {
            lastNeutralRollTime = t
            tiltArmed = true
            tiltCandidate = nil
        }
        if abs(s.pitch) < thresholds.lookDegrees * scale * 0.5 {
            lastNeutralPitchTime = t
            lookArmed = true
            lookCandidate = nil
        }

        guard t >= cooldownUntil else { return nil }

        if let g = detectOscillation(at: t) { return fire(g) }
        if let g = detectTilt(s) { return fire(g) }
        if let g = detectLook(s) { return fire(g) }
        return nil
    }

    private mutating func fire(_ g: RecognizedHeadGesture) -> RecognizedHeadGesture {
        cooldownUntil = g.timestamp + thresholds.cooldown
        pitchSwings.reset()
        yawSwings.reset()
        tiltCandidate = nil
        lookCandidate = nil
        if g.gesture == .tiltLeft || g.gesture == .tiltRight { tiltArmed = false }
        if g.gesture == .lookUp || g.gesture == .lookDown { lookArmed = false }
        if g.gesture == .nod || g.gesture == .shake {
            // Do not let the end of an oscillation count as a look/tilt.
            lookArmed = abs(smoothed?.pitch ?? 0) < thresholds.lookDegrees * thresholds.scale * 0.5
        }
        return g
    }

    private func range(_ key: KeyPath<HeadMotionSample, Double>, since start: TimeInterval) -> Double {
        let vals = history.filter { $0.timestamp >= start }.map { $0[keyPath: key] }
        guard let lo = vals.min(), let hi = vals.max() else { return 0 }
        return hi - lo
    }

    private func detectOscillation(at t: TimeInterval) -> RecognizedHeadGesture? {
        // Movement that happened during a cooldown never counts towards a new gesture.
        let start = max(t - thresholds.oscillationWindow, cooldownUntil)
        let minVel = thresholds.minSwingVelocity * thresholds.scale
        var best: RecognizedHeadGesture?

        func evaluate(_ gesture: HeadGesture, legs: [SwingTracker.Leg], required: Int, minSwing: Double,
                      primary: KeyPath<HeadMotionSample, Double>, others: [KeyPath<HeadMotionSample, Double>]) {
            guard enabledGestures.contains(gesture) else { return }
            // Use the most recent run of qualifying legs.
            let qualifying = legs.suffix(required)
            guard qualifying.count >= required, qualifying.allSatisfy({ $0.velocity >= minVel && $0.amplitude >= minSwing }) else { return }
            let since = qualifying.first!.from.time
            let primaryRange = range(primary, since: since)
            let otherRange = others.map { range($0, since: since) }.max() ?? 0
            let ratio = primaryRange / max(otherRange, 1.0)
            guard ratio >= thresholds.dominanceRatio else { return }
            // Later legs should be comparable to the first, i.e. a back-and-forth, not one big move plus a twitch.
            let amps = qualifying.map(\.amplitude)
            guard (amps.min() ?? 0) >= 0.35 * (amps.max() ?? 0) else { return }

            let meanAmp = amps.reduce(0, +) / Double(amps.count)
            let meanVel = qualifying.map(\.velocity).reduce(0, +) / Double(qualifying.count)
            let ampScore = min(meanAmp / (minSwing * 2), 1)
            let velScore = min(meanVel / (minVel * 2), 1)
            let purity = min(ratio / (thresholds.dominanceRatio * 2), 1)
            let confidence = (0.35 * ampScore + 0.25 * velScore + 0.4 * purity).clamped(0, 1)
            let candidate = RecognizedHeadGesture(gesture: gesture, confidence: confidence, timestamp: t)
            if best == nil || candidate.confidence > best!.confidence { best = candidate }
        }

        evaluate(.nod, legs: pitchSwings.legs(since: start), required: max(thresholds.nodSwings, 2),
                 minSwing: thresholds.nodMinSwingDegrees * thresholds.scale, primary: \.pitch, others: [\.yaw, \.roll])
        evaluate(.shake, legs: yawSwings.legs(since: start), required: max(thresholds.shakeSwings, 2),
                 minSwing: thresholds.shakeMinSwingDegrees * thresholds.scale, primary: \.yaw, others: [\.pitch, \.roll])
        return best
    }

    private mutating func detectTilt(_ s: HeadMotionSample) -> RecognizedHeadGesture? {
        guard tiltArmed, enabledGestures.contains(.tiltLeft) || enabledGestures.contains(.tiltRight) else { return nil }
        let scale = thresholds.scale
        let threshold = thresholds.tiltDegrees * scale
        let cross = thresholds.tiltCrossAxisLimit
        guard abs(s.roll) >= threshold else { tiltCandidate = nil; return nil }
        let gesture: HeadGesture = s.roll < 0 ? .tiltLeft : .tiltRight
        guard enabledGestures.contains(gesture) else { return nil }
        // Pitch/yaw must stay near neutral and the head must not be oscillating.
        guard abs(s.pitch) <= cross, abs(s.yaw) <= cross * 1.5 else { tiltCandidate = nil; return nil }
        if tiltCandidate?.gesture != gesture {
            let onset = s.timestamp - lastNeutralRollTime
            tiltCandidate = (gesture, s.timestamp, onset)
        }
        guard let c = tiltCandidate else { return nil }
        // Deliberate: reached threshold quickly from neutral. Slow leaning is ignored.
        guard c.onset <= thresholds.tiltMaxOnset else { return nil }
        guard s.timestamp - c.since >= thresholds.tiltHold else { return nil }
        let margin = min((abs(s.roll) - threshold) / threshold, 1)
        let onsetScore = 1 - min(c.onset / thresholds.tiltMaxOnset, 1)
        let purity = 1 - min(max(abs(s.pitch), abs(s.yaw) / 1.5) / cross, 1)
        let confidence = (0.5 + 0.2 * margin + 0.15 * onsetScore + 0.15 * purity).clamped(0, 1)
        return RecognizedHeadGesture(gesture: gesture, confidence: confidence, timestamp: s.timestamp)
    }

    private mutating func detectLook(_ s: HeadMotionSample) -> RecognizedHeadGesture? {
        guard lookArmed, enabledGestures.contains(.lookUp) || enabledGestures.contains(.lookDown) else { return nil }
        let threshold = thresholds.lookDegrees * thresholds.scale
        guard abs(s.pitch) >= threshold else { lookCandidate = nil; return nil }
        let gesture: HeadGesture = s.pitch > 0 ? .lookUp : .lookDown
        guard enabledGestures.contains(gesture) else { return nil }
        guard abs(s.roll) <= thresholds.lookCrossAxisLimit, abs(s.yaw) <= thresholds.lookCrossAxisLimit * 1.5 else { lookCandidate = nil; return nil }
        if lookCandidate?.gesture != gesture {
            lookCandidate = (gesture, s.timestamp, s.timestamp - lastNeutralPitchTime)
        }
        guard let c = lookCandidate, c.onset <= thresholds.lookMaxOnset, s.timestamp - c.since >= thresholds.lookHold else { return nil }
        // Holding still: the pitch range during the hold must be small (not a nod).
        guard range(\.pitch, since: c.since) <= threshold * 0.5 else { return nil }
        let margin = min((abs(s.pitch) - threshold) / threshold, 1)
        let confidence = (0.5 + 0.3 * margin + 0.2 * (1 - min(c.onset / thresholds.lookMaxOnset, 1))).clamped(0, 1)
        return RecognizedHeadGesture(gesture: gesture, confidence: confidence, timestamp: s.timestamp)
    }
}

/// Captures the neutral head pose. Requires the head to be held still for the capture window.
struct HeadCalibrator: Sendable {
    enum Failure: Error, Equatable { case notEnoughSamples, unstable(maxDeviationDegrees: Double) }

    var duration: TimeInterval = 1.0
    var maxDeviationDegrees: Double = 4
    var minSamples = 10
    private(set) var samples: [(time: TimeInterval, q: Quaternion)] = []

    init(duration: TimeInterval = 1.0, maxDeviationDegrees: Double = 4, minSamples: Int = 10) {
        self.duration = duration
        self.maxDeviationDegrees = maxDeviationDegrees
        self.minSamples = minSamples
    }

    mutating func reset() { samples.removeAll() }

    var progress: Double {
        guard let first = samples.first, let last = samples.last else { return 0 }
        return min((last.time - first.time) / duration, 1)
    }

    /// Adds a sample; returns a result once the window is complete.
    mutating func add(_ q: Quaternion, at time: TimeInterval) -> Result<Quaternion, Failure>? {
        samples.append((time, q))
        guard let first = samples.first, time - first.time >= duration else { return nil }
        return finish()
    }

    func finish() -> Result<Quaternion, Failure> {
        guard samples.count >= minSamples, let mean = Quaternion.average(samples.map(\.q)) else { return .failure(.notEnoughSamples) }
        let maxDev = samples.map { $0.q.angle(to: mean).degrees }.max() ?? 0
        guard maxDev <= maxDeviationDegrees else { return .failure(.unstable(maxDeviationDegrees: maxDev)) }
        return .success(mean)
    }
}
