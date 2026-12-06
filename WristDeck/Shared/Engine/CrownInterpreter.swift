import Foundation

/// Converts Crown deltas into Mac-side outputs. Runs on the Mac so that sensitivity,
/// acceleration and step sizes are configured in one place.
///
/// Only relative deltas are used — never the absolute Crown position — so the Crown can be
/// turned indefinitely without hitting limits or producing jumps.
struct CrownInterpreter: Sendable {
    enum Output: Equatable, Sendable {
        case none
        /// Pixel scroll amounts using the CGEvent convention (positive dy scrolls content up).
        case scroll(dx: Double, dy: Double)
        /// Line-based scroll (non-continuous mode); positive = up.
        case scrollLines(dx: Int, dy: Int)
        /// Discrete steps: positive = clockwise action, negative = counter-clockwise action.
        case steps(Int)
    }

    /// Pixels per Crown unit before multipliers.
    static let basePixelsPerUnit: Double = 320
    /// Velocity (Crown units per second) at which acceleration saturates.
    static let referenceVelocity: Double = 4
    static let maxStepsPerEvent = 6

    var settings: CrownSettings
    private var stepAccumulator: Double = 0
    private var lineAccumulator: Double = 0
    private var lastStepTime: Date?

    init(settings: CrownSettings) { self.settings = settings }

    mutating func reset() {
        stepAccumulator = 0
        lineAccumulator = 0
        lastStepTime = nil
    }

    func accelerationFactor(velocity: Double) -> Double {
        let a = settings.acceleration.clamped(0, 1)
        let v = min(abs(velocity) / Self.referenceVelocity, 1)
        // Smooth curve: 1× at rest up to (1 + 3a)× at reference velocity.
        return 1 + 3 * a * v * v
    }

    mutating func interpret(delta rawDelta: Double, velocity: Double, mode: CrownMode, now: Date) -> Output {
        guard rawDelta.isFinite, velocity.isFinite, rawDelta != 0 else { return .none }
        let sign: Double = settings.reversed ? -1 : 1
        let delta = rawDelta * sign * settings.sensitivity.clamped(0.1, 5)

        if mode.isScroll {
            let pixels = delta * Self.basePixelsPerUnit * settings.scrollMultiplier.clamped(0.25, 8) * accelerationFactor(velocity: velocity)
            // Rotating the Crown upward (positive) moves down the document, like a scroll wheel.
            let amount = -pixels
            if settings.continuousScroll {
                return mode == .verticalScroll ? .scroll(dx: 0, dy: amount) : .scroll(dx: amount, dy: 0)
            }
            lineAccumulator += amount / 40 // ~40 px per line
            let lines = Int(lineAccumulator.rounded(.towardZero))
            guard lines != 0 else { return .none }
            lineAccumulator -= Double(lines)
            return mode == .verticalScroll ? .scrollLines(dx: 0, dy: lines) : .scrollLines(dx: lines, dy: 0)
        }

        // Discrete: reverse direction resets accumulated travel so steps feel immediate.
        if stepAccumulator != 0, (stepAccumulator > 0) != (delta > 0) { stepAccumulator = 0 }
        stepAccumulator += delta
        let step = max(settings.stepSize, 0.01)
        // Cap stored travel so a long burst during cooldown cannot unleash many steps later.
        stepAccumulator = stepAccumulator.clamped(-step * Double(Self.maxStepsPerEvent), step * Double(Self.maxStepsPerEvent))

        var count = Int((abs(stepAccumulator) / step).rounded(.towardZero))
        guard count > 0 else { return .none }
        if let last = lastStepTime, now.timeIntervalSince(last) * 1000 < settings.cooldownMs {
            return .none
        }
        count = min(count, Self.maxStepsPerEvent)
        let signed = stepAccumulator > 0 ? count : -count
        stepAccumulator -= Double(signed) * step
        lastStepTime = now
        return .steps(signed)
    }
}
