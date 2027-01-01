import Foundation

public struct AirMouseSettings: Codable, Hashable, Sendable {
    public var sensitivity = 1.0          // 0.2...3
    public var acceleration = 0.5         // 0...1
    public var deadZone = 0.03            // rad/s
    public var smoothing = 0.5            // 0...1
    public var precisionFactor = 0.3
    public var invertVertical = false
    public var verticalRatio = 1.15
    public init() {}
    public static let pointsPerRadian = 2200.0
}

/// Turns changes in pointing direction into cursor deltas. Working from orientation differences rather than
/// integrating the gyro means a dropped sample delays motion but never loses it.
public struct AirMouse: Sendable {
    public var settings: AirMouseSettings { didSet { configure() } }
    public var precision = false
    private var direction: Vector3?, time: TimeInterval = 0
    private var path = (x: 0.0, y: 0.0), smooth = (x: 0.0, y: 0.0)
    private var fx = OneEuroFilter(), fy = OneEuroFilter()
    public init(settings: AirMouseSettings = .init()) { self.settings = settings; configure() }

    private mutating func configure() {
        let cutoff = 6 - 5.2 * settings.smoothing.clamped(0...1)
        fx.minCutoff = cutoff; fy.minCutoff = cutoff
    }
    /// Forget the previous direction so that the next sample starts from rest.
    public mutating func reset() {
        direction = nil; path = (0, 0); smooth = (0, 0); fx.reset(); fy.reset()
    }
    /// Cursor movement in points; +x right, +y down (macOS global display coordinates).
    public mutating func update(_ s: MotionSample, mount: Mount) -> (dx: Double, dy: Double) {
        let f = s.attitude.normalized.act(mount.forward)
        defer { direction = f; time = s.timestamp }
        guard let p = direction else { _ = fx.update(0, dt: 0); _ = fy.update(0, dt: 0); return (0, 0) }
        let dt = s.timestamp - time
        guard dt > 0, dt < 0.25 else { reset(); _ = fx.update(0, dt: 0); _ = fy.update(0, dt: 0); return (0, 0) }
        let side = p.cross(Vector3(0, 0, 1))
        guard side.length > 0.15 else { return (0, 0) } // pointing almost straight up or down: heading is undefined
        let right = side.normalized, up = right.cross(p), d = f - p
        path.x += d.dot(right); path.y += d.dot(up)
        let nx = fx.update(path.x, dt: dt), ny = fy.update(path.y, dt: dt)
        let ax = nx - smooth.x, ay = ny - smooth.y
        smooth = (nx, ny)
        let speed = (ax * ax + ay * ay).squareRoot() / dt
        var gain = AirMouseSettings.pointsPerRadian * DeadZone(radius: settings.deadZone).gain(for: speed)
            * SensitivityCurve(sensitivity: settings.sensitivity, acceleration: settings.acceleration, pivot: 0.8).gain(speed: speed)
        if precision { gain *= settings.precisionFactor }
        return (ax * gain, ay * gain * settings.verticalRatio * (settings.invertVertical ? 1 : -1))
    }
}
