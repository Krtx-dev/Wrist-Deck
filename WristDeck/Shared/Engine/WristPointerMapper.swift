import Foundation

/// Experimental wrist-tilt pointer: maps the Watch's orientation relative to a calibrated
/// neutral pose to a cursor *velocity* (joystick-style), rather than trying to map absolute
/// wrist angles to absolute screen coordinates, which is not reliable.
struct WristPointerSettings: Codable, Equatable, Sendable {
    /// Pixels per second per degree beyond the dead zone.
    var sensitivity: Double = 1.0
    /// Degrees of tilt ignored around neutral.
    var deadZoneDegrees: Double = 4
    /// 0 (none) ... 0.95 (heavy) exponential smoothing.
    var smoothing: Double = 0.6
    /// Rate at which the neutral pose follows the wrist while it rests inside the dead zone.
    var driftCorrection: Double = 0.15
    var invertX: Bool = false
    var invertY: Bool = false
}

struct WristPointerMapper: Sendable {
    static let gain: Double = 18        // px/s per degree at sensitivity 1
    static let exponent: Double = 1.35  // >1 gives fine control near the centre
    static let maxSpeed: Double = 2400  // px/s

    var settings: WristPointerSettings
    /// Neutral offsets (degrees) adjusted by drift correction.
    private(set) var neutralPitch: Double = 0
    private(set) var neutralRoll: Double = 0
    private var smoothedVX: Double = 0
    private var smoothedVY: Double = 0
    private var restingTime: TimeInterval = 0

    init(settings: WristPointerSettings) { self.settings = settings }

    mutating func recenter(pitch: Double = 0, roll: Double = 0) {
        neutralPitch = pitch
        neutralRoll = roll
        smoothedVX = 0
        smoothedVY = 0
        restingTime = 0
    }

    private func axisVelocity(_ degrees: Double) -> Double {
        let dz = max(settings.deadZoneDegrees, 0)
        let mag = abs(degrees) - dz
        guard mag > 0 else { return 0 }
        let v = pow(mag, Self.exponent) * Self.gain * settings.sensitivity.clamped(0.1, 5)
        return min(v, Self.maxSpeed) * (degrees < 0 ? -1 : 1)
    }

    /// - Parameters:
    ///   - pitch: wrist pitch (degrees) relative to calibration; positive tilts the top of the Watch away.
    ///   - roll: wrist roll (degrees) relative to calibration.
    ///   - dt: seconds since the previous sample.
    /// - Returns: cursor delta in points for this interval.
    mutating func update(pitch: Double, roll: Double, dt: TimeInterval) -> (dx: Double, dy: Double) {
        guard dt > 0, dt < 0.5, pitch.isFinite, roll.isFinite else { return (0, 0) }
        let p = pitch - neutralPitch
        let r = roll - neutralRoll

        var vx = axisVelocity(r)
        var vy = axisVelocity(p)
        if settings.invertX { vx = -vx }
        if settings.invertY { vy = -vy }

        let alpha = 1 - settings.smoothing.clamped(0, 0.95)
        smoothedVX += alpha * (vx - smoothedVX)
        smoothedVY += alpha * (vy - smoothedVY)

        // Drift correction: while the wrist rests inside the dead zone, let neutral follow slowly.
        if vx == 0 && vy == 0 {
            restingTime += dt
            if restingTime > 0.75 {
                let k = settings.driftCorrection.clamped(0, 1) * dt
                neutralPitch += (pitch - neutralPitch) * k
                neutralRoll += (roll - neutralRoll) * k
            }
            if abs(smoothedVX) < 1 { smoothedVX = 0 }
            if abs(smoothedVY) < 1 { smoothedVY = 0 }
        } else {
            restingTime = 0
        }
        return (smoothedVX * dt, smoothedVY * dt)
    }
}

/// Experimental wrist flick detection from gyroscope rotation rate about the X axis.
struct WatchGestureRecognizer: Sendable {
    var thresholdRadPerSec: Double = 7
    var cooldown: TimeInterval = 0.7
    private var lastFire: TimeInterval = -.infinity
    private var armed = true

    init(thresholdRadPerSec: Double = 7, cooldown: TimeInterval = 0.7) {
        self.thresholdRadPerSec = thresholdRadPerSec
        self.cooldown = cooldown
    }

    mutating func process(rotationRateX: Double, timestamp: TimeInterval) -> WristGesture? {
        let mag = abs(rotationRateX)
        if !armed {
            if mag < thresholdRadPerSec * 0.3 { armed = true }
            return nil
        }
        guard mag >= thresholdRadPerSec, timestamp - lastFire >= cooldown else { return nil }
        armed = false
        lastFire = timestamp
        return rotationRateX > 0 ? .flickUp : .flickDown
    }
}
