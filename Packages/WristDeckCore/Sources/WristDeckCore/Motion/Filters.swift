import Foundation

public struct ExponentialMovingAverage: Sendable {
    public var alpha: Double
    public private(set) var value: Double?
    public init(alpha: Double) { self.alpha = alpha.clamped(0.001...1) }
    public mutating func update(_ x: Double) -> Double {
        let v = value.map { $0 + alpha * (x - $0) } ?? x
        value = v; return v
    }
    public mutating func reset() { value = nil }
}

/// One Euro filter: heavy smoothing when slow (steady aim), light smoothing when fast (low lag).
public struct OneEuroFilter: Sendable {
    public var minCutoff: Double, beta: Double, derivativeCutoff: Double
    private var x: Double?, dx = 0.0
    public init(minCutoff: Double = 1.5, beta: Double = 8, derivativeCutoff: Double = 1) {
        self.minCutoff = minCutoff; self.beta = beta; self.derivativeCutoff = derivativeCutoff
    }
    static func alpha(cutoff: Double, dt: Double) -> Double { let r = 2 * .pi * cutoff * dt; return r / (r + 1) }
    public mutating func update(_ value: Double, dt: Double) -> Double {
        guard let last = x, dt > 0 else { x = value; dx = 0; return value }
        dx += Self.alpha(cutoff: derivativeCutoff, dt: dt) * ((value - last) / dt - dx)
        let r = last + Self.alpha(cutoff: minCutoff + beta * abs(dx), dt: dt) * (value - last)
        x = r; return r
    }
    public mutating func reset() { x = nil; dx = 0 }
}

/// Soft dead zone: nothing below `radius`, then a linear ramp so motion starts without a jump.
public struct DeadZone: Sendable {
    public var radius: Double
    public init(radius: Double) { self.radius = max(0, radius) }
    public func gain(for magnitude: Double) -> Double {
        guard radius > 0 else { return 1 }
        return ((magnitude - radius) / radius).clamped(0...1)
    }
}

/// Speed-dependent gain. `acceleration` 0 is linear; higher values reward fast movement and calm slow movement.
public struct SensitivityCurve: Sendable {
    public var sensitivity: Double, acceleration: Double, pivot: Double
    public init(sensitivity: Double, acceleration: Double, pivot: Double) {
        self.sensitivity = sensitivity; self.acceleration = acceleration; self.pivot = pivot
    }
    public func gain(speed: Double) -> Double {
        guard acceleration > 0, pivot > 0 else { return sensitivity }
        return sensitivity * pow(max(speed, 1e-4) / pivot, acceleration * 0.6).clamped(0.35...3)
    }
}

/// Drops implausible samples and single-sample orientation jumps that the gyro does not explain.
public struct OutlierRejector: Sendable {
    private var last: MotionSample?
    private var consecutive = 0
    public private(set) var rejected = 0
    public init() {}
    public mutating func accept(_ s: MotionSample) -> Bool {
        guard s.isPlausible else { rejected += 1; return false }
        if let l = last {
            let dt = s.timestamp - l.timestamp
            guard dt > 0 else { rejected += 1; return false }
            if dt < 0.2 {
                let explained = max(s.rotationRate.length, l.rotationRate.length) * dt
                // Two in a row means the reference frame really moved, so accept it as the new truth.
                if s.attitude.angle(to: l.attitude) > explained * 3 + 0.25, consecutive < 2 {
                    consecutive += 1; rejected += 1; return false
                }
            }
        }
        consecutive = 0; last = s; return true
    }
    public mutating func reset() { last = nil; consecutive = 0 }
}
