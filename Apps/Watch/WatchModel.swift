import Observation
import SwiftUI
import WatchConnectivity
import WatchKit
import WristDeckCore

@MainActor @Observable final class WatchModel: NSObject {
    static let shared = WatchModel()
    private(set) var phoneReachable = false
    private(set) var macConnected = false
    private(set) var host = HostState()
    private(set) var motionError: String?
    @ObservationIgnored private var motion: MotionSender!
    @ObservationIgnored private let pipe = PhonePipe()
    @ObservationIgnored private var statusTimer: Timer?
    let stayAwake = StayAwake()
    var isReady: Bool { phoneReachable && macConnected }
    var statusText: String { !phoneReachable ? "Open WristDeck on iPhone" : !macConnected ? "Mac not connected" : host.resumeOnMacOnly ? "Stopped. Resume on Mac" : host.isPaused ? "Paused" : !host.canControl ? "Allow access on Mac" : host.macName }

    override private init() {
        super.init()
        let pipe = pipe
        motion = MotionSender(source: .watch, interval: PhonePipe.fastest, mount: {
            let d = WKInterfaceDevice.current(); return .watch(leftWrist: d.wristLocation == .left, crownOnRight: d.crownOrientation == .right)
        }, send: { pipe.send(motion: $0) })
        pipe.setInterval = { [weak motion] in motion?.interval = $0 }
        pipe.onReachable = { [weak self] r in DispatchQueue.main.async { MainActor.assumeIsolated { self?.reachable(r) } } }
        pipe.onPacket = { [weak self] p in DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(p) } } }
        pipe.start(); WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
    }
    func active(_ on: Bool) {
        statusTimer?.invalidate(); statusTimer = nil
        if on { pipe.hello(); sendStatus(); statusTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sendStatus() } } }
        else { send(.button(.left, down: false, clicks: 1)); motion.stop(); stayAwake.stop() }
        isActive = on; updateMotion()
    }
    @ObservationIgnored private var isActive = false
    private func reachable(_ r: Bool) { phoneReachable = r; if r { pipe.hello(); sendStatus() } else { macConnected = false }; updateMotion() }
    private func receive(_ p: WatchPacket) {
        switch p {
        case .state(let c, let h): macConnected = c; if host != h { host = h }; updateMotion()
        case .message(.ping(let t)): send(.pong(t))
        case .message(.haptic(let c)): feel(c)
        default: break
        }
    }
    private func updateMotion() {
        if isActive, isReady, host.wantsMotion.contains(.watch) { if !motion.isActive { stayAwake.start(); motion.start(rate: host.motionRate) { [weak self] e in self?.motionError = e }; sendStatus() } }
        else if motion.isActive { motion.stop(); stayAwake.stop(); sendStatus() }
    }
    private func sendStatus() {
        guard phoneReachable else { return }
        let d = WKInterfaceDevice.current(), b = d.batteryLevel
        let info = PeerInfo(id: DeviceIdentity.id, name: d.name, kind: .watch, model: d.model, system: "watchOS \(d.systemVersion)", capabilities: [.deviceMotion, .crown, .haptics, .touchPointer, .doubleTap])
        send(.status(DeviceStatus(info: info, battery: b >= 0 ? Double(b) : nil, isCharging: d.batteryState == .unknown ? nil : d.batteryState != .unplugged, motionAvailable: motion.isAvailable, motionActive: motion.isActive, motionError: motionError)))
    }
    func send(_ m: LinkMessage) { pipe.send(m) }
    func click(_ b: PointerButton) { play(.click); send(.button(b, down: true, clicks: 1)); send(.button(b, down: false, clicks: 1)) }
    func play(_ h: WKHapticType) { if host.haptics { WKInterfaceDevice.current().play(h) } }
    private func feel(_ c: HapticCue) {
        let h: WKHapticType = switch c { case .click, .tick: .click; case .success: .success; case .warning: .notification; case .stop: .stop }
        play(h)
    }
}

/// Link to the iPhone. Every few motion batches it asks for an acknowledgement, and slows down or holds back when replies lag.
final class PhonePipe: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let fastest: TimeInterval = 0.032, slowest: TimeInterval = 0.12
    var onPacket: (WatchPacket) -> Void = { _ in }, onReachable: (Bool) -> Void = { _ in }, setInterval: (TimeInterval) -> Void = { _ in }
    private let lock = NSLock(), crown = NSLock()
    private var count = 0, waitingSince: TimeInterval?, interval = PhonePipe.fastest
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    func start() { WCSession.default.delegate = self; WCSession.default.activate() }
    func hello() { transmit(.hello) }
    func send(_ m: LinkMessage) { transmit(.message(m)) }
    private func transmit(_ p: WatchPacket) { guard WCSession.default.isReachable, let d = try? JSONEncoder().encode(p) else { return }; WCSession.default.sendMessageData(d, replyHandler: nil, errorHandler: nil) }

    func send(motion b: MotionBatch) {
        guard WCSession.default.isReachable, let d = try? JSONEncoder().encode(WatchPacket.message(.motion(b))) else { return }
        let t = now
        let (hold, probe) = lock.withLock { () -> (Bool, Bool) in
            // An overdue reply means messages are queuing, so skip motion until the queue drains.
            if let w = waitingSince { if t - w > 3 { waitingSince = nil } else if t - w > 0.35 { return (true, false) } }
            count += 1; let p = waitingSince == nil && count % 8 == 0; if p { waitingSince = t }; return (false, p)
        }
        guard !hold else { return }
        guard probe else { WCSession.default.sendMessageData(d, replyHandler: nil, errorHandler: nil); return }
        WCSession.default.sendMessageData(d, replyHandler: { [weak self] _ in self?.replied(after: (self?.now ?? t) - t) }, errorHandler: { [weak self] _ in self?.replied(after: 0.3) })
    }
    private func replied(after rtt: TimeInterval) {
        let i = lock.withLock { () -> TimeInterval in waitingSince = nil; interval = rtt > 0.15 ? min(Self.slowest, interval * 1.4) : rtt < 0.09 ? max(Self.fastest, interval * 0.9) : interval; return interval }
        setInterval(i)
    }
    func session(_ s: WCSession, activationDidCompleteWith a: WCSessionActivationState, error: Error?) { if let d = s.receivedApplicationContext["state"] as? Data { decode(d) }; onReachable(s.isReachable) }
    func sessionReachabilityDidChange(_ s: WCSession) { onReachable(s.isReachable) }
    func session(_ s: WCSession, didReceiveMessageData d: Data) { decode(d) }
    func session(_ s: WCSession, didReceiveApplicationContext c: [String: Any]) { if let d = c["state"] as? Data { decode(d) } }
    private func decode(_ d: Data) { if let p = try? JSONDecoder().decode(WatchPacket.self, from: d) { onPacket(p) } }
}
