import Foundation

/// Minimal unit quaternion used for orientation normalisation, independent of Core Motion so
/// the maths can be unit tested with synthetic data.
///
/// Euler conventions follow Core Motion's `CMAttitude`:
/// pitch = rotation about X, roll = rotation about Y, yaw = rotation about Z,
/// composed as R = Rz(yaw) · Rx(pitch) · Ry(roll).
struct Quaternion: Equatable, Sendable {
    var x: Double, y: Double, z: Double, w: Double

    static let identity = Quaternion(x: 0, y: 0, z: 0, w: 1)

    init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x; self.y = y; self.z = z; self.w = w
    }

    init(axisX angle: Double) { self.init(x: sin(angle / 2), y: 0, z: 0, w: cos(angle / 2)) }
    init(axisY angle: Double) { self.init(x: 0, y: sin(angle / 2), z: 0, w: cos(angle / 2)) }
    init(axisZ angle: Double) { self.init(x: 0, y: 0, z: sin(angle / 2), w: cos(angle / 2)) }

    /// Builds an orientation from Euler angles in radians.
    init(pitch: Double, roll: Double, yaw: Double) {
        self = Quaternion(axisZ: yaw) * Quaternion(axisX: pitch) * Quaternion(axisY: roll)
    }

    static func * (a: Quaternion, b: Quaternion) -> Quaternion {
        Quaternion(
            x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
            y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
            z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
            w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
        )
    }

    var conjugate: Quaternion { Quaternion(x: -x, y: -y, z: -z, w: w) }
    var norm: Double { (x * x + y * y + z * z + w * w).squareRoot() }

    var normalized: Quaternion {
        let n = norm
        guard n > 1e-12 else { return .identity }
        return Quaternion(x: x / n, y: y / n, z: z / n, w: w / n)
    }

    func dot(_ o: Quaternion) -> Double { x * o.x + y * o.y + z * o.z + w * o.w }

    /// Orientation of `self` expressed relative to `reference` (reference⁻¹ · self).
    func relative(to reference: Quaternion) -> Quaternion {
        (reference.conjugate * self).normalized
    }

    /// Angle in radians between two orientations.
    func angle(to other: Quaternion) -> Double {
        let d = min(1, abs(self.normalized.dot(other.normalized)))
        return 2 * acos(d)
    }

    /// Euler angles in radians using the CMAttitude convention.
    var euler: (pitch: Double, roll: Double, yaw: Double) {
        let q = normalized
        let sinPitch = (2 * (q.w * q.x + q.y * q.z)).clamped(-1, 1)
        let pitch = asin(sinPitch)
        let roll = atan2(2 * (q.w * q.y - q.x * q.z), 1 - 2 * (q.x * q.x + q.y * q.y))
        let yaw = atan2(2 * (q.w * q.z - q.x * q.y), 1 - 2 * (q.x * q.x + q.z * q.z))
        return (pitch, roll, yaw)
    }

    /// Sign-aligned average of nearby orientations (adequate for calibration windows
    /// where samples are within a few degrees of each other).
    static func average(_ qs: [Quaternion]) -> Quaternion? {
        guard let first = qs.first else { return nil }
        var acc = Quaternion(x: 0, y: 0, z: 0, w: 0)
        for q in qs {
            let s: Double = q.dot(first) < 0 ? -1 : 1
            acc.x += s * q.x; acc.y += s * q.y; acc.z += s * q.z; acc.w += s * q.w
        }
        return acc.normalized
    }
}

extension Double {
    var degrees: Double { self * 180 / .pi }
    var radians: Double { self * .pi / 180 }
}
