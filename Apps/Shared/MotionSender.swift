import Foundation
#if !os(macOS)
import CoreMotion
import WristDeckCore

/// Reads device motion on a private queue and hands over batches at the requested rate.
final class MotionSender: @unchecked Sendable {
    private let manager = CMMotionManager(), queue = OperationQueue(), lock = NSLock()
    private var sequence: UInt64 = 0, pending: [MotionSample] = [], lastSent = 0.0
    private let source: InputSource, send: (MotionBatch) -> Void
    private var _interval: TimeInterval
    /// Shortest time between batches. The Watch raises this when its link slows down.
    var interval: TimeInterval { get { lock.withLock { _interval } } set { lock.withLock { _interval = newValue } } }
    var mount: () -> Mount
    /// `interval` is the shortest time between batches. Every sample is still included.
    init(source: InputSource, interval: TimeInterval, mount: @escaping () -> Mount, send: @escaping (MotionBatch) -> Void) {
        self.source = source; _interval = interval; self.mount = mount; self.send = send
        queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .userInteractive
    }
    var isAvailable: Bool { manager.isDeviceMotionAvailable }
    var isActive: Bool { manager.isDeviceMotionActive }
    func start(rate: Double, onError: @escaping (String) -> Void) {
        manager.deviceMotionUpdateInterval = 1 / rate.clamped(10...100)
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        queue.addOperation { self.pending = [] }
        let m = mount()
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] d, e in
            guard let self else { return }
            guard let d else { if let e { let t = e.localizedDescription; DispatchQueue.main.async { onError(t) } }; return }
            self.pending.append(MotionSample(d)); let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastSent >= self.interval - 0.003 else { return }
            self.lastSent = now
            let extra = max(0, self.pending.count - MotionBatch.maximumSamples); self.sequence += UInt64(extra)
            let s = Array(self.pending.dropFirst(extra)); self.pending = []
            self.send(MotionBatch(source: self.source, mount: m, sequence: self.sequence, sentAt: now, samples: s)); self.sequence += UInt64(s.count)
        }
    }
    func stop() { if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() } }
}
extension MotionSample {
    init(_ d: CMDeviceMotion) {
        let q = d.attitude.quaternion
        self.init(timestamp: d.timestamp, attitude: .init(w: q.w, x: q.x, y: q.y, z: q.z), rotationRate: .init(d.rotationRate.x, d.rotationRate.y, d.rotationRate.z),
                  gravity: .init(d.gravity.x, d.gravity.y, d.gravity.z), userAcceleration: .init(d.userAcceleration.x, d.userAcceleration.y, d.userAcceleration.z))
    }
}
enum DeviceIdentity {
    static let id: UUID = {
        if let s = UserDefaults.standard.string(forKey: "deviceID"), let u = UUID(uuidString: s) { return u }
        let u = UUID(); UserDefaults.standard.set(u.uuidString, forKey: "deviceID"); return u
    }()
}
#endif
