import Foundation

/// Generates labelled synthetic motion for tests and for the app's simulation mode. Never real sensor data.
public struct SyntheticMotion: Sendable {
    public var mount: Mount, rate: Double
    public private(set) var samples: [MotionSample] = []
    private var pitch = 0.0, roll = 0.0, yaw = 0.0, t: TimeInterval
    public init(mount: Mount, rate: Double = 50, start: TimeInterval = 100) { self.mount = mount; self.rate = rate; t = start }

    public static func attitude(pitch: Double, roll: Double, yaw: Double, mount: Mount) -> Quaternion {
        // Body rotations: yaw about vertical, then pitch about the device's right axis, then roll about forward.
        Quaternion(angle: yaw, axis: Vector3(0, 0, 1)) * Quaternion(angle: pitch, axis: mount.right) * Quaternion(angle: roll, axis: mount.forward)
    }
    /// Moves smoothly (raised cosine) by the given angles in degrees.
    public mutating func move(pitch dp: Double = 0, roll dr: Double = 0, yaw dy: Double = 0, over duration: TimeInterval) {
        let n = max(1, Int((duration * rate).rounded())), p0 = pitch, r0 = roll, y0 = yaw
        for i in 1...n {
            let k = (1 - cos(.pi * Double(i) / Double(n))) / 2
            append(pitch: p0 + dp.radians * k, roll: r0 + dr.radians * k, yaw: y0 + dy.radians * k)
        }
    }
    public mutating func hold(_ duration: TimeInterval) { move(over: duration) }
    private mutating func append(pitch p: Double, roll r: Double, yaw y: Double) {
        let q0 = Self.attitude(pitch: pitch, roll: roll, yaw: yaw, mount: mount), q1 = Self.attitude(pitch: p, roll: r, yaw: y, mount: mount)
        let dq = q0.conjugate * q1, s = dq.w < 0 ? -1.0 : 1.0
        let v = Vector3(dq.x * s, dq.y * s, dq.z * s), angle = 2 * atan2(v.length, abs(dq.w))
        pitch = p; roll = r; yaw = y; t += 1 / rate
        samples.append(MotionSample(timestamp: t, attitude: q1, rotationRate: v.normalized * (angle * rate),
                                    gravity: q1.conjugate.act(Vector3(0, 0, -1)), userAcceleration: .zero))
    }
}
