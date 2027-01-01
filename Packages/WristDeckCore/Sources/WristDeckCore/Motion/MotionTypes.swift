import Foundation

public struct Vector3: Codable, Hashable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static let zero = Vector3(0, 0, 0)
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public var normalized: Vector3 { let l = length; return l > 1e-12 ? self * (1 / l) : .zero }
    public func dot(_ o: Vector3) -> Double { x * o.x + y * o.y + z * o.z }
    public func cross(_ o: Vector3) -> Vector3 { Vector3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x) }
    public static func + (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vector3, s: Double) -> Vector3 { Vector3(a.x * s, a.y * s, a.z * s) }
    public static prefix func - (a: Vector3) -> Vector3 { a * -1 }
}

/// Unit quaternion describing a body rotation: `act` maps a vector from the device frame to the reference frame.
public struct Quaternion: Codable, Hashable, Sendable {
    public var w, x, y, z: Double
    public init(w: Double, x: Double, y: Double, z: Double) { self.w = w; self.x = x; self.y = y; self.z = z }
    public init(angle: Double, axis: Vector3) {
        let a = axis.normalized, s = sin(angle / 2)
        self.init(w: cos(angle / 2), x: a.x * s, y: a.y * s, z: a.z * s)
    }
    public static let identity = Quaternion(w: 1, x: 0, y: 0, z: 0)
    public var norm: Double { (w * w + x * x + y * y + z * z).squareRoot() }
    public var isFinite: Bool { w.isFinite && x.isFinite && y.isFinite && z.isFinite }
    public var normalized: Quaternion {
        let n = norm
        guard n > 1e-12 else { return .identity }
        return Quaternion(w: w / n, x: x / n, y: y / n, z: z / n)
    }
    public var conjugate: Quaternion { Quaternion(w: w, x: -x, y: -y, z: -z) }
    public static func * (a: Quaternion, b: Quaternion) -> Quaternion {
        Quaternion(w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
                   x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                   y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                   z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w)
    }
    public func act(_ v: Vector3) -> Vector3 {
        let q = Vector3(x, y, z), t = q.cross(v) * 2
        return v + t * w + q.cross(t)
    }
    /// Smallest rotation angle between two orientations, in radians.
    public func angle(to o: Quaternion) -> Double {
        let d = abs(w * o.w + x * o.x + y * o.y + z * o.z)
        return 2 * acos(min(1, d))
    }
}

/// Where motion physically comes from.
public enum InputSource: String, Codable, CaseIterable, Sendable, Identifiable {
    case watch, iPhone, headphones
    public var id: String { rawValue }
    public var title: String {
        switch self { case .watch: "Apple Watch"; case .iPhone: "iPhone"; case .headphones: "AirPods" }
    }
    public var symbol: String {
        switch self { case .watch: "applewatch"; case .iPhone: "iphone"; case .headphones: "airpodspro" }
    }
}

/// Which device axis points "forward" (along the forearm, the phone's top edge, or the wearer's gaze).
public enum Mount: String, Codable, Sendable {
    case plusX, minusX, plusY
    public var forward: Vector3 {
        switch self { case .plusX: Vector3(1, 0, 0); case .minusX: Vector3(-1, 0, 0); case .plusY: Vector3(0, 1, 0) }
    }
    public var up: Vector3 { Vector3(0, 0, 1) }
    public var right: Vector3 { forward.cross(up) }
    /// With the Watch read normally on the left arm, the hand lies toward 3 o'clock (+X); it flips on
    /// the right arm, and flips again when the Watch is worn with the crown on the left.
    public static func watch(leftWrist: Bool, crownOnRight: Bool) -> Mount { leftWrist == crownOnRight ? .plusX : .minusX }
}

/// One device-motion reading. Units follow Core Motion: g, rad/s, seconds since the sender booted.
public struct MotionSample: Codable, Hashable, Sendable {
    public var timestamp: TimeInterval
    public var attitude: Quaternion
    public var rotationRate: Vector3
    public var gravity: Vector3
    public var userAcceleration: Vector3
    public init(timestamp: TimeInterval, attitude: Quaternion, rotationRate: Vector3, gravity: Vector3, userAcceleration: Vector3) {
        self.timestamp = timestamp; self.attitude = attitude; self.rotationRate = rotationRate
        self.gravity = gravity; self.userAcceleration = userAcceleration
    }
    public var accelerometer: Vector3 { gravity + userAcceleration }
    /// Rejects non-finite or physically implausible values before they reach the pipeline.
    public var isPlausible: Bool {
        timestamp.isFinite && attitude.isFinite && rotationRate.isFinite && gravity.isFinite && userAcceleration.isFinite
            && abs(attitude.norm - 1) < 0.1 && (0.5...1.5).contains(gravity.length)
            && rotationRate.length < 60 && userAcceleration.length < 32
    }
}

/// Samples captured since the previous transmission. `sequence` numbers the first sample.
public struct MotionBatch: Codable, Hashable, Sendable {
    public static let maximumSamples = 12
    public var source: InputSource
    public var mount: Mount
    public var isSimulated: Bool
    public var sequence: UInt64
    public var sentAt: TimeInterval
    public var samples: [MotionSample]
    public init(source: InputSource, mount: Mount, isSimulated: Bool = false, sequence: UInt64, sentAt: TimeInterval, samples: [MotionSample]) {
        self.source = source; self.mount = mount; self.isSimulated = isSimulated
        self.sequence = sequence; self.sentAt = sentAt; self.samples = samples
    }
}

/// Orientation angles about the wearer's own axes, in radians.
public struct Orientation: Codable, Hashable, Sendable {
    public var pitch, roll, yaw: Double
    public init(pitch: Double, roll: Double, yaw: Double) { self.pitch = pitch; self.roll = roll; self.yaw = yaw }
    public static let zero = Orientation(pitch: 0, roll: 0, yaw: 0)

    /// Pitch and roll come from gravity, so they do not drift. Yaw is gyro-derived and does.
    /// Pitch: forward axis rising. Roll: right side dropping. Yaw: turning left.
    public init(sample s: MotionSample, mount: Mount) {
        let g = s.gravity.normalized
        pitch = asin(max(-1, min(1, -g.dot(mount.forward))))
        roll = atan2(g.dot(mount.right), -g.dot(mount.up))
        let f = s.attitude.act(mount.forward)
        yaw = atan2(f.y, f.x)
    }
    public func relative(to n: Orientation) -> Orientation {
        Orientation(pitch: pitch - n.pitch, roll: wrapAngle(roll - n.roll), yaw: wrapAngle(yaw - n.yaw))
    }
}

public func wrapAngle(_ a: Double) -> Double {
    var r = a.truncatingRemainder(dividingBy: 2 * .pi)
    if r > .pi { r -= 2 * .pi } else if r < -.pi { r += 2 * .pi }
    return r
}
public extension Double {
    var degrees: Double { self * 180 / .pi }
    var radians: Double { self * .pi / 180 }
    func clamped(_ r: ClosedRange<Double>) -> Double { Swift.min(r.upperBound, Swift.max(r.lowerBound, self)) }
}
