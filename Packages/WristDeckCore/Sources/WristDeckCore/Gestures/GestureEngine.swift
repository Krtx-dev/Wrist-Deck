import Foundation

public struct GestureEvent: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var gestureID: UUID, kind: GestureKind, source: InputSource
    public var confidence: Double, timestamp: TimeInterval, isSimulated: Bool
}

/// Per-sample values that recognisers consume, expressed about the wearer's axes.
public struct MotionFeatures: Sendable {
    public var time: TimeInterval
    public var yawRate, pitchRate, rollRate: Double
    public var angles: Orientation          // relative to neutral
    public init(sample s: MotionSample, mount: Mount, neutral: Orientation) {
        time = s.timestamp
        let g = s.gravity.normalized, w = s.rotationRate
        yawRate = -w.dot(g)                                        // about true vertical
        let level = mount.forward.cross(-g)                        // horizontal right axis, in device frame
        pitchRate = level.length > 0.15 ? w.dot(level.normalized) : w.dot(mount.right)
        rollRate = w.dot(mount.forward)
        angles = Orientation(sample: s, mount: mount).relative(to: neutral)
    }
    func rate(_ a: GestureAxis) -> Double {
        switch a { case .yaw: yawRate; case .pitch: pitchRate; case .roll: rollRate; case .any: speed }
    }
    func angle(_ a: GestureAxis) -> Double {
        switch a { case .yaw: angles.yaw; case .pitch: angles.pitch; case .roll: angles.roll; case .any: 0 }
    }
    public var speed: Double { (yawRate * yawRate + pitchRate * pitchRate + rollRate * rollRate).squareRoot() }
    func dominance(_ a: GestureAxis) -> Double { let s = speed; return s > 1e-6 ? min(1, abs(rate(a)) / s) : 0 }
}

/// idle → stroke ⇄ gap → recognised → cooldown (strokes) or idle → holding → recognised → latched (holds).
public struct GestureRecognizer: Sendable {
    public enum Phase: String, Sendable { case idle, stroke, gap, holding, latched, cooldown }
    public let definition: GestureDefinition
    public private(set) var phase: Phase = .idle
    private var began: TimeInterval = 0, strokeBegan: TimeInterval = 0, until: TimeInterval = 0
    private var sign = 0.0, strokes = 0, peak = 0.0, dominance = 0.0, count = 0
    public init(_ d: GestureDefinition) { definition = d }
    public mutating func reset() { phase = .idle; strokes = 0; peak = 0; dominance = 0; count = 0 }
    public mutating func coolDown(until t: TimeInterval) { reset(); phase = .cooldown; until = t }

    /// Returns a confidence when the gesture completes on this sample.
    public mutating func update(_ f: MotionFeatures) -> Double? {
        let p = definition.parameters
        if phase == .cooldown { if f.time < until { return nil }; reset() }
        return definition.kind.pattern == .hold ? hold(f, p) : stroke(f, p)
    }

    private mutating func hold(_ f: MotionFeatures, _ p: GestureParameters) -> Double? {
        let k = definition.kind, th = p.effectiveThreshold
        let beyond: Bool, inside: Bool, strength: Double
        if k == .steadyHold {
            // Sensitivity raises the tolerated movement here, rather than lowering a threshold.
            let limit = p.threshold * p.sensitivity
            let near = max(abs(f.angles.pitch), abs(f.angles.roll)) < 25.0.radians
            beyond = f.speed < limit && near; inside = f.speed > limit * 1.5 || !near; strength = 1 - f.speed / max(limit, 1e-6) * 0.5
        } else {
            let a = f.angle(k.axis) * k.direction
            beyond = a > th; inside = a < th * 0.6; strength = (a / (th * 1.25)).clamped(0...1)
        }
        switch phase {
        case .latched: if inside { reset(); phase = .cooldown; until = f.time + p.cooldown }
        case .holding:
            if inside { reset(); return nil }
            peak = max(peak, strength)
            if f.time - began >= p.minimumDuration { phase = .latched; return emit(peak, p) }
        default: if beyond { phase = .holding; began = f.time; peak = strength }
        }
        return nil
    }

    private mutating func stroke(_ f: MotionFeatures, _ p: GestureParameters) -> Double? {
        let k = definition.kind, th = p.effectiveThreshold, r = f.rate(k.axis), mag = abs(r), s = r < 0 ? -1.0 : 1.0
        let needed: Int, alternates: Bool
        switch k.pattern { case .oscillation(let n): (needed, alternates) = (n, true); case .repeated(let n): (needed, alternates) = (n, false); default: (needed, alternates) = (1, false) }
        if phase != .idle, f.time - began > p.maximumDuration { reset() }
        func begin(_ me: inout Self) { me.phase = .stroke; me.sign = s; me.strokeBegan = f.time; me.peak = max(me.peak, mag); me.dominance += f.dominance(k.axis); me.count += 1 }
        switch phase {
        case .idle:
            guard mag > th, k.direction == 0 || s == k.direction else { return nil }
            began = f.time; peak = 0; begin(&self)
        case .stroke:
            if s == sign, mag > th * 0.45 { peak = max(peak, mag); if mag > th * 0.8 { dominance += f.dominance(k.axis); count += 1 }; return nil }
            strokes += 1; phase = .gap
            if strokes >= needed {
                let duration = f.time - began
                guard duration >= p.minimumDuration, duration <= p.maximumDuration else { reset(); return nil }
                let d = dominance / Double(max(1, count))
                let c = 0.45 * (peak / (th * 1.4)).clamped(0...1) + 0.55 * ((d - 0.5) / 0.45).clamped(0...1)
                let out = emit(c, p); if out == nil { reset() }
                return out
            }
            if alternates, s != sign, mag > th * 0.7 { begin(&self) }
        case .gap:
            guard mag > th * (alternates ? 0.7 : 1) else { return nil }
            if alternates ? s != sign : s == sign { begin(&self) }
        default: break
        }
        return nil
    }
    private mutating func emit(_ c: Double, _ p: GestureParameters) -> Double? { c >= p.minimumConfidence ? c : nil }
}

/// Runs every enabled recogniser for one source and lets at most one gesture out of each movement.
public struct GestureEngine: Sendable {
    public static let decisionWindow: TimeInterval = 0.06
    public static let ambiguityMargin = 0.04
    private struct Candidate { var event: GestureEvent; var due: TimeInterval; var strokes: Int }
    private var recognizers: [GestureRecognizer] = []
    private var pending: [Candidate] = []
    public private(set) var suppressedAmbiguous = 0
    public private(set) var lastConfidence = 0.0
    public init(_ definitions: [GestureDefinition] = []) { set(definitions) }
    public mutating func set(_ d: [GestureDefinition]) { recognizers = d.filter(\.isEnabled).map(GestureRecognizer.init); pending = [] }
    public mutating func reset() { for i in recognizers.indices { recognizers[i].reset() }; pending = [] }
    public var isTracking: Bool { recognizers.contains { $0.phase == .stroke || $0.phase == .holding || $0.phase == .gap } }

    private static func strokes(_ k: GestureKind) -> Int {
        switch k.pattern { case .pulse: 1; case .hold: 4; case .oscillation(let n), .repeated(let n): n }
    }
    public mutating func process(_ f: MotionFeatures, simulated: Bool) -> GestureEvent? {
        for i in recognizers.indices {
            guard let c = recognizers[i].update(f) else { continue }
            let d = recognizers[i].definition, n = Self.strokes(d.kind)
            lastConfidence = c
            // A stroke that could be the start of a longer enabled gesture waits for it.
            let longer = recognizers.contains {
                $0.definition.kind.axis == d.kind.axis && n < 4 && (n..<4).dropFirst().contains(Self.strokes($0.definition.kind))
                    && ($0.definition.kind.direction == 0 || $0.definition.kind.direction == d.kind.direction)
            }
            pending.append(Candidate(event: GestureEvent(gestureID: d.id, kind: d.kind, source: d.source, confidence: c, timestamp: f.time, isSimulated: simulated),
                                     due: f.time + (longer ? 0.5 : Self.decisionWindow), strokes: n))
        }
        guard !pending.isEmpty else { return nil }
        let most = pending.map(\.strokes).max()!
        let ready = pending.filter { $0.strokes == most }
        guard ready.contains(where: { f.time >= $0.due }) else { return nil }
        let ranked = ready.sorted { $0.event.confidence > $1.event.confidence }
        pending = []
        // The return stroke of this movement must not count as a gesture of its own.
        for i in recognizers.indices {
            let d = recognizers[i].definition
            if d.kind.pattern != .hold { recognizers[i].coolDown(until: f.time + (d.id == ranked[0].event.gestureID ? d.parameters.cooldown : max(0.35, d.parameters.cooldown * 0.7))) }
        }
        if ranked.count > 1, ranked[0].event.confidence - ranked[1].event.confidence < Self.ambiguityMargin { suppressedAmbiguous += 1; return nil }
        return ranked[0].event
    }
}

/// Suggests parameters from recorded examples. This is measured statistics, not machine learning.
public struct GestureTrainer: Sendable {
    public private(set) var peaks: [Double] = [], durations: [Double] = []
    public let kind: GestureKind
    public init(kind: GestureKind) { self.kind = kind }
    /// Records one example; returns false when the movement was too small to use.
    @discardableResult public mutating func addExample(_ samples: [MotionSample], mount: Mount, neutral: Orientation) -> Bool {
        let fs = samples.map { MotionFeatures(sample: $0, mount: mount, neutral: neutral) }
        let v = fs.map { kind.pattern == .hold && kind != .steadyHold ? $0.angle(kind.axis) : $0.rate(kind.axis) }
            .map { kind.direction == 0 || kind.pattern != .pulse && kind.pattern != .hold ? abs($0) : $0 * kind.direction }
        guard let peak = v.max(), peak > kind.defaults.threshold * 0.3 else { return false }
        let active = zip(fs, v).filter { $0.1 > peak * 0.45 }.map(\.0.time)
        peaks.append(peak); durations.append((active.last ?? 0) - (active.first ?? 0)); return true
    }
    public var suggestion: GestureParameters? {
        guard peaks.count >= 3 else { return nil }
        var p = kind.defaults
        p.threshold = (peaks.min()! * 0.7).clamped(p.threshold * 0.35...p.threshold * 2.5)
        if kind.pattern != .hold { p.maximumDuration = max(0.25, durations.max()! * 1.6) }
        return p
    }
}
