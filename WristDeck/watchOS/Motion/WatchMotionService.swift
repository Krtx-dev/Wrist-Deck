import Foundation
import CoreMotion

/// Wrist motion for the experimental pointer and wrist gestures.
///
/// Uses Core Motion sensor fusion (device attitude relative to a calibrated reference) and
/// streams only while the Mouse Control screen is open and the app is active. Never uses
/// workout sessions or other background modes to keep running.
@MainActor
final class WatchMotionService: ObservableObject {
    enum State: Equatable { case unavailable, stopped, running, paused }

    @Published private(set) var state: State
    @Published private(set) var isCalibrated = false
    @Published private(set) var relativePitch: Double = 0
    @Published private(set) var relativeRoll: Double = 0

    private let manager = CMMotionManager()
    private var reference: CMAttitude?
    private var mapper: WristPointerMapper
    private var flicks = WatchGestureRecognizer()
    private var lastTimestamp: TimeInterval?
    private var pendingDX = 0.0, pendingDY = 0.0
    private var lastSend: TimeInterval = 0
    private var pendingCalibration = false
    var wristGesturesEnabled = false
    var onPointer: ((Double, Double) -> Void)?
    var onWristGesture: ((WristGesture) -> Void)?

    init(settings: WristPointerSettings) {
        mapper = WristPointerMapper(settings: settings)
        state = manager.isDeviceMotionAvailable ? .stopped : .unavailable
    }

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func update(settings: WristPointerSettings) { mapper.settings = settings }

    func start() {
        guard manager.isDeviceMotionAvailable else { state = .unavailable; return }
        guard !manager.isDeviceMotionActive else { state = .running; return }
        manager.deviceMotionUpdateInterval = 1.0 / 50
        lastTimestamp = nil
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            MainActor.assumeIsolated { self.handle(motion) }
        }
        state = .running
    }

    func stop() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        if state != .unavailable { state = .stopped }
        pendingDX = 0; pendingDY = 0
    }

    func pause() { if state == .running { state = .paused } }
    func resume() { if state == .paused { state = .running; mapper.recenter() } }

    /// Captures the current wrist pose as neutral.
    func calibrate() {
        if let attitude = manager.deviceMotion?.attitude {
            reference = attitude.copy() as? CMAttitude
            mapper.recenter()
            isCalibrated = true
        } else {
            pendingCalibration = true
        }
    }

    func recenter() { calibrate() }

    private func handle(_ motion: CMDeviceMotion) {
        if pendingCalibration {
            pendingCalibration = false
            reference = motion.attitude.copy() as? CMAttitude
            mapper.recenter()
            isCalibrated = true
        }
        let attitude = motion.attitude.copy() as! CMAttitude
        if let reference { attitude.multiply(byInverseOf: reference) }
        relativePitch = attitude.pitch * 180 / .pi
        relativeRoll = attitude.roll * 180 / .pi

        if wristGesturesEnabled, let g = flicks.process(rotationRateX: motion.rotationRate.x, timestamp: motion.timestamp) {
            onWristGesture?(g)
        }

        defer { lastTimestamp = motion.timestamp }
        guard state == .running, isCalibrated, let last = lastTimestamp else { return }
        let d = mapper.update(pitch: relativePitch, roll: relativeRoll, dt: motion.timestamp - last)
        pendingDX += d.dx
        pendingDY += -d.dy // tilting the top of the Watch away (negative pitch) moves the pointer up
        // Send at ~30 Hz; the outbox further coalesces while a request is in flight.
        if motion.timestamp - lastSend >= 1.0 / 30, abs(pendingDX) + abs(pendingDY) >= 0.5 {
            onPointer?(pendingDX, pendingDY)
            pendingDX = 0; pendingDY = 0
            lastSend = motion.timestamp
        }
    }
}
