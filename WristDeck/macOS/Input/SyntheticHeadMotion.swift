import Foundation

/// Generates synthetic head-motion traces for tests and the development simulator.
/// Angles are degrees relative to neutral, matching `HeadMotionSample`.
enum SyntheticHeadMotion {
    enum Pattern: String, CaseIterable, Identifiable {
        case nod, shake, tiltLeft, tiltRight, lookUp, lookDown
        case glanceDown, turnToSide, slowLean, idleJitter, walkingBob, singleDip
        var id: String { rawValue }

        var title: String {
            switch self {
            case .nod: return "Nod"
            case .shake: return "Shake"
            case .tiltLeft: return "Tilt Left"
            case .tiltRight: return "Tilt Right"
            case .lookUp: return "Look Up & Hold"
            case .lookDown: return "Look Down & Hold"
            case .glanceDown: return "Ordinary: glance at keyboard"
            case .turnToSide: return "Ordinary: look at second screen"
            case .slowLean: return "Ordinary: slow lean"
            case .idleJitter: return "Ordinary: idle jitter"
            case .walkingBob: return "Ordinary: small rhythmic bob"
            case .singleDip: return "Ordinary: single quick dip"
            }
        }

        var isOrdinaryMovement: Bool {
            switch self {
            case .glanceDown, .turnToSide, .slowLean, .idleJitter, .walkingBob, .singleDip: return true
            default: return false
            }
        }
    }

    /// Deterministic pseudo-random noise (LCG) so tests are reproducible.
    struct Noise {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next(_ amplitude: Double) -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let unit = Double(state >> 11) / Double(1 << 53)
            return (unit * 2 - 1) * amplitude
        }
    }

    static func samples(_ pattern: Pattern, start: TimeInterval = 0, rate: Double = 50, noise: Double = 0.3, seed: UInt64 = 1) -> [HeadMotionSample] {
        var rng = Noise(seed: seed)
        var out: [HeadMotionSample] = []
        let dt = 1 / rate
        func emit(_ duration: TimeInterval, _ f: (Double) -> (Double, Double, Double)) {
            let n = Int(duration * rate)
            let base = (out.last?.timestamp ?? (start - dt)) + dt
            for i in 0..<n {
                let u = Double(i) / Double(max(n - 1, 1))
                let (p, y, r) = f(u)
                out.append(HeadMotionSample(timestamp: base + Double(i) * dt,
                                            pitch: p + rng.next(noise), yaw: y + rng.next(noise), roll: r + rng.next(noise)))
            }
        }
        let rest = { (_: Double) in (0.0, 0.0, 0.0) }
        emit(0.3, rest)
        switch pattern {
        case .nod:
            // Two down-up cycles, 15°, ~0.45 s per cycle.
            emit(0.9) { u in (-15 * (1 - cos(u * 2 * .pi * 2)) / 2, 1.5 * sin(u * .pi), 0.5) }
        case .shake:
            emit(0.9) { u in (0.8, 20 * sin(u * 2 * .pi * 2), 1.0 * sin(u * 2 * .pi)) }
        case .tiltLeft, .tiltRight:
            let s: Double = pattern == .tiltLeft ? -1 : 1
            emit(0.2) { u in (1, 0.5, s * 26 * u) }
            emit(0.45) { _ in (1, 0.5, s * 26) }
            emit(0.3) { u in (1, 0.5, s * 26 * (1 - u)) }
        case .lookUp, .lookDown:
            let s: Double = pattern == .lookUp ? 1 : -1
            emit(0.3) { u in (s * 30 * u, 0.5, 0.5) }
            emit(0.9) { _ in (s * 30, 0.5, 0.5) }
            emit(0.4) { u in (s * 30 * (1 - u), 0.5, 0.5) }
        case .glanceDown:
            // Look down at the keyboard, stay a while, look back up.
            emit(0.5) { u in (-25 * u, 2 * u, 1) }
            emit(1.2) { _ in (-25, 2, 1) }
            emit(0.6) { u in (-25 * (1 - u), 2 * (1 - u), 1) }
        case .turnToSide:
            emit(0.5) { u in (-2, 35 * u, 1) }
            emit(1.5) { _ in (-2, 35, 1) }
            emit(0.6) { u in (-2, 35 * (1 - u), 1) }
        case .slowLean:
            emit(2.5) { u in (0, 0, 28 * u) }
            emit(1.0) { _ in (0, 0, 28) }
        case .idleJitter:
            emit(3.0) { u in (2 * sin(u * 9), 2.5 * sin(u * 7), 1.5 * sin(u * 5)) }
        case .walkingBob:
            emit(3.0) { u in (4 * sin(u * 2 * .pi * 6), 2 * sin(u * 2 * .pi * 3), 1.5 * sin(u * 2 * .pi * 3)) }
        case .singleDip:
            emit(0.5) { u in (-16 * sin(u * .pi), 0.5, 0.5) }
        }
        emit(0.6, rest)
        return out
    }
}
