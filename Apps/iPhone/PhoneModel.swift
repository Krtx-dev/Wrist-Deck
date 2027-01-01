import CoreMotion
import LocalAuthentication
import Network
import Observation
import SwiftUI
import UIKit
import WatchConnectivity
import WristDeckCore

struct PairedMac: Codable, Identifiable, Equatable { var id: UUID; var name: String }

@MainActor @Observable final class PhoneModel: NSObject {
    enum Phase: Equatable { case idle, searching, connecting(String), pairing(code: String, mac: String, macAccepted: Bool, confirmed: Bool), connected }
    static let shared = PhoneModel()
    private(set) var phase = Phase.idle
    private(set) var macs: [DiscoveredMac] = []
    private(set) var paired: [PairedMac] = []
    private(set) var host = HostState()
    private(set) var latency: Double?
    private(set) var problem: String?
    private(set) var networkBlocked = false
    private(set) var watchPaired = false
    private(set) var watchInstalled = false
    private(set) var watchReachable = false
    private(set) var headphonesConnected = false
    private(set) var headphoneError: String?
    private(set) var headOrientation: Orientation?
    private(set) var motionError: String?
    var hapticsOn = UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true { didSet { UserDefaults.standard.set(hapticsOn, forKey: "haptics") } }
    var pointerSpeed = UserDefaults.standard.object(forKey: "pointerSpeed") as? Double ?? 1 { didSet { UserDefaults.standard.set(pointerSpeed, forKey: "pointerSpeed") } }
    /// Face ID, Touch ID or the passcode is needed before this iPhone can control a Mac.
    var requiresUnlock = UserDefaults.standard.object(forKey: "requiresUnlock") as? Bool ?? true { didSet { UserDefaults.standard.set(requiresUnlock, forKey: "requiresUnlock") } }
    private(set) var isLocked = true
    private(set) var unlockProblem: String?
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var isUnlocking = false
    @ObservationIgnored private var nextEndpoint = 0
    var autoConnect = UserDefaults.standard.object(forKey: "autoConnect") as? Bool ?? true { didSet { UserDefaults.standard.set(autoConnect, forKey: "autoConnect") } }
    /// Previews head motion on the AirPods screen even when the Mac isn't asking for it.
    var previewsHead = false { didSet { updateSensors() } }

    @ObservationIgnored private var link: PeerLink?
    @ObservationIgnored private var target: (id: UUID, name: String)?
    @ObservationIgnored private var browser: LinkBrowser!
    @ObservationIgnored private let secrets = KeychainSecretStore()
    @ObservationIgnored private var retry = ReconnectPolicy()
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var userDisconnected = false
    @ObservationIgnored private let relay = WatchRelay()
    @ObservationIgnored private let headphones = CMHeadphoneMotionManager()
    @ObservationIgnored private let headQueue = OperationQueue()
    @ObservationIgnored private var motion: MotionSender!
    @ObservationIgnored private let impact = UIImpactFeedbackGenerator(style: .light)
    @ObservationIgnored private let outlet = Outlet()

    var isConnected: Bool { phase == .connected }
    var info: PeerInfo { PeerInfo(id: DeviceIdentity.id, name: UIDevice.current.name, kind: .iPhone, model: UIDevice.current.model, system: "iOS \(UIDevice.current.systemVersion)", capabilities: [.deviceMotion, .headphoneMotion, .touchPointer, .keyboard, .haptics, .watchRelay]) }

    /// Lets sensor and Watch callbacks reach the current link without visiting the main thread.
    final class Outlet: @unchecked Sendable { private let l = NSLock(); private var k: PeerLink?; var link: PeerLink? { get { l.withLock { k } } set { l.withLock { k = newValue } } }; func send(_ m: LinkMessage) { link?.send(m) } }

    override private init() {
        super.init()
        if let d = UserDefaults.standard.data(forKey: "pairedMacs"), let p = try? JSONDecoder().decode([PairedMac].self, from: d) { paired = p }
        let outlet = outlet
        motion = MotionSender(source: .iPhone, interval: 0.016, mount: { .plusY }, send: { outlet.send(.motion($0)) })
        browser = LinkBrowser(onState: { [weak self] s in DispatchQueue.main.async { self?.networkBlocked = s == .blocked; if case .failed(let m) = s { self?.problem = m } } }, onResults: { [weak self] r in DispatchQueue.main.async { self?.found(r) } })
        relay.fromWatch = { outlet.send(.relayed($0)) }
        relay.changed = { [weak self] p, i, r in DispatchQueue.main.async { guard let self else { return }; self.watchPaired = p; self.watchInstalled = i; self.watchReachable = r; self.sendStatus(); self.pushToWatch() } }
        relay.start()
        headQueue.maxConcurrentOperationCount = 1; headphones.delegate = self
        UIDevice.current.isBatteryMonitoringEnabled = true
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sendStatus() } }
    }

    // MARK: Connecting

    func becameActive() {
        if let l = leftAt, Date().timeIntervalSince(l) > 120, requiresUnlock { lock() }
        leftAt = nil
        if !requiresUnlock { isLocked = false }
        if isLocked { unlock() } else { resume() }
    }
    private func lock() { isLocked = true; retryTask?.cancel(); link?.close() }
    func unlock() {
        guard isLocked, !isUnlocking else { return }
        let c = LAContext(); var e: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) else { unlockProblem = "Set a passcode on this iPhone to use WristDeck, or it can’t be protected."; return }
        isUnlocking = true; unlockProblem = nil
        Task {
            let ok = (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock control of your Mac")) ?? false
            isUnlocking = false; if ok { isLocked = false; resume() } else { unlockProblem = "WristDeck stays locked until you confirm it’s you." }
        }
    }
    /// Turning protection off needs the same proof as unlocking.
    func setRequiresUnlock(_ on: Bool) {
        if on { requiresUnlock = true; return }
        Task { if (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Turn off protection for WristDeck")) == true { requiresUnlock = false } }
    }
    private func resume() { browser.start(); if phase == .idle { phase = .searching }; if link == nil, !userDisconnected { reconnect() } }
    /// The connection stays up briefly in the background, but nothing is left held on the Mac.
    func becameInactive() { if leftAt == nil { leftAt = Date() }; motion.stop(); outlet.send(.button(.left, down: false, clicks: 1)); outlet.send(.button(.right, down: false, clicks: 1)) }
    private func found(_ r: [DiscoveredMac]) {
        macs = r; if link == nil, !isLocked, autoConnect, !userDisconnected, case .searching = phase { reconnect() }
    }
    func connect(_ m: DiscoveredMac) {
        guard !isLocked else { return }
        retryTask?.cancel(); link?.close(); userDisconnected = false; problem = nil; target = (m.id, m.name); phase = .connecting(m.name)
        let known = paired.contains { $0.id == m.id }, secret = known ? secrets.secret(for: m.id) : nil
        let box = LinkID()
        let k = PeerLink(connection: NWConnection(to: m.endpoint, using: PeerLink.parameters()), role: .client(ClientHandshake(info: info, hostID: m.id, secret: secret))) { [weak self] e in DispatchQueue.main.async { MainActor.assumeIsolated { guard let self, self.link?.id == box.id else { return }; self.handle(e) } } }
        box.id = k.id; link = k; k.start()
    }
    final class LinkID: @unchecked Sendable { var id: UUID? }
    func disconnect() { userDisconnected = true; retryTask?.cancel(); link?.close() }
    func cancel() { disconnect(); link = nil; phase = .searching }
    func confirm(_ yes: Bool) { link?.confirmPairing(yes); if yes, case .pairing(let c, let m, let a, _) = phase { phase = .pairing(code: c, mac: m, macAccepted: a, confirmed: true) } }
    func forget(_ m: PairedMac) { secrets.remove(m.id); paired.removeAll { $0.id == m.id }; savePaired(); if target?.id == m.id { disconnect() } }
    private func savePaired() { UserDefaults.standard.set(try? JSONEncoder().encode(paired), forKey: "pairedMacs") }
    /// Anyone nearby can advertise a Mac's name and id, so each match is tried in turn. Only the real one can prove itself.
    private func reconnect() {
        let known = macs.filter { d in paired.contains { $0.id == d.id } && secrets.secret(for: d.id) != nil }
        guard autoConnect, !isLocked, !known.isEmpty else { if link == nil { phase = .searching }; return }
        connect(known[nextEndpoint % known.count])
    }

    private func handle(_ e: LinkEvent) {
        switch e {
        case .pairingCode(let c, let p): phase = .pairing(code: c, mac: p.name, macAccepted: false, confirmed: false); UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .peerConfirmed: if case .pairing(let c, let m, _, let d) = phase { phase = .pairing(code: c, mac: m, macAccepted: true, confirmed: d) }
        case .ready(let id, let peer, let secret):
            if let secret { do { try secrets.save(secret, for: id) } catch { problem = "This iPhone couldn’t store the pairing. Unlock it and try again."; disconnect(); return }
                paired.removeAll { $0.id == id }; paired.append(.init(id: id, name: peer?.name ?? target?.name ?? "Mac")); savePaired() } else { secrets.tighten(id) }
            retry.succeeded(); phase = .connected; outlet.link = link; UIApplication.shared.isIdleTimerDisabled = true; sendStatus(); pushToWatch()
        case .latency(let s): let ms = s * 1000; latency = latency.map { $0 * 0.7 + ms * 0.3 } ?? ms
        case .message(.host(let h)): let first = h != host; host = h; if first { updateSensors(); pushToWatch() }
        case .message(.haptic(let c)): feel(c)
        case .message(.relayed(let m)): relay.send(m)
        case .message: break
        case .ended(let r):
            link = nil; outlet.link = nil; latency = nil; host = HostState(); UIApplication.shared.isIdleTimerDisabled = false; updateSensors(); pushToWatch()
            phase = .searching
            if isLocked { problem = nil; return }
            if case .handshake(let h) = r {
                problem = r.message; nextEndpoint += 1
                // A refusal isn't proof it came from the Mac, so it never erases a pairing. Only the person can do that.
                guard h == .notTrusted || h == .authenticationFailed, target.map({ t in paired.contains { $0.id == t.id } }) == true, !userDisconnected else { return }
            }
            guard !userDisconnected else { return }
            if case .handshake = r {} else { problem = r == .requested ? nil : r.message }
            retryTask = Task { try? await Task.sleep(for: .seconds(retry.next())); if !Task.isCancelled, link == nil { reconnect() } }
        }
    }

    // MARK: Sending

    func send(_ m: LinkMessage) { outlet.send(m) }
    func tap() { if hapticsOn { impact.impactOccurred(intensity: 0.7) } }
    private func feel(_ c: HapticCue) {
        guard hapticsOn else { return }
        switch c { case .success: UINotificationFeedbackGenerator().notificationOccurred(.success); case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning); case .stop: UINotificationFeedbackGenerator().notificationOccurred(.error); case .click, .tick: impact.impactOccurred() }
    }
    private func sendStatus() {
        guard isConnected else { return }
        let b = UIDevice.current.batteryLevel, st = UIDevice.current.batteryState
        var s = DeviceStatus(info: info, battery: b >= 0 ? Double(b) : nil, isCharging: st == .unknown ? nil : st != .unplugged, motionAvailable: motion.isAvailable, motionActive: motion.isActive, motionError: motionError)
        s.headphonesConnected = headphonesConnected; s.watchPaired = watchPaired; s.watchReachable = watchReachable; send(.status(s))
    }
    private func pushToWatch() { relay.update(connected: isConnected, host: host) }

    // MARK: Sensors

    var motionAvailable: Bool { motion.isAvailable }
    private func updateSensors() {
        if isConnected, host.wantsMotion.contains(.iPhone) { if !motion.isActive { motion.start(rate: host.motionRate) { [weak self] e in self?.motionError = e } } } else { motion.stop() }
        let head = previewsHead || isConnected && host.wantsMotion.contains(.headphones)
        if head { startHead() } else if headphones.isDeviceMotionActive { headphones.stopDeviceMotionUpdates(); headOrientation = nil }
        sendStatus()
    }
    var headphoneSupport: String? {
        switch CMHeadphoneMotionManager.authorizationStatus() { case .denied, .restricted: "Turn on Motion & Fitness for WristDeck in Settings."; default: headphones.isDeviceMotionAvailable ? nil : "Headphone motion isn’t available on this iPhone." }
    }
    private func startHead() {
        guard headphones.isDeviceMotionAvailable, !headphones.isDeviceMotionActive else { return }
        headphoneError = nil; let outlet = outlet, counter = Counter()
        headphones.startDeviceMotionUpdates(to: headQueue) { [weak self] d, e in
            guard let d else { let t = e?.localizedDescription; DispatchQueue.main.async { self?.headphoneError = t }; return }
            let s = MotionSample(d); outlet.send(.motion(MotionBatch(source: .headphones, mount: .plusY, sequence: counter.n, sentAt: s.timestamp, samples: [s]))); counter.n += 1
            if counter.n % 3 == 0 { let o = Orientation(sample: s, mount: .plusY); DispatchQueue.main.async { guard let self else { return }; self.headphonesConnected = true; if self.previewsHead { self.headOrientation = o } } }
        }
    }
    final class Counter: @unchecked Sendable { var n: UInt64 = 0 }
}
extension PhoneModel: @preconcurrency CMHeadphoneMotionManagerDelegate {
    nonisolated func headphoneMotionManagerDidConnect(_ m: CMHeadphoneMotionManager) { DispatchQueue.main.async { self.headphonesConnected = true; self.sendStatusFromDelegate() } }
    nonisolated func headphoneMotionManagerDidDisconnect(_ m: CMHeadphoneMotionManager) { DispatchQueue.main.async { self.headphonesConnected = false; self.headOrientation = nil; self.sendStatusFromDelegate() } }
    private func sendStatusFromDelegate() { sendStatus() }
}

/// Carries messages between the Watch and the Mac link. WatchConnectivity encrypts traffic between the paired devices.
final class WatchRelay: NSObject, WCSessionDelegate, @unchecked Sendable {
    var fromWatch: (LinkMessage) -> Void = { _ in }, changed: (Bool, Bool, Bool) -> Void = { _, _, _ in }
    private let lock = NSLock(); private var latest: Data?
    func start() { guard WCSession.isSupported() else { return }; WCSession.default.delegate = self; WCSession.default.activate() }
    func update(connected: Bool, host: HostState) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, let d = try? JSONEncoder().encode(WatchPacket.state(connected: connected, host: host)) else { return }
        lock.withLock { latest = d }
        if WCSession.default.isReachable { WCSession.default.sendMessageData(d, replyHandler: nil, errorHandler: nil) }
        if WCSession.default.isPaired, WCSession.default.isWatchAppInstalled { try? WCSession.default.updateApplicationContext(["state": d]) }
    }
    func send(_ m: LinkMessage) { guard WCSession.default.isReachable, let d = try? JSONEncoder().encode(WatchPacket.message(m)) else { return }; WCSession.default.sendMessageData(d, replyHandler: nil, errorHandler: nil) }
    private func report(_ s: WCSession) { changed(s.isPaired, s.isWatchAppInstalled, s.isReachable) }
    func session(_ s: WCSession, activationDidCompleteWith a: WCSessionActivationState, error: Error?) { report(s) }
    func sessionDidBecomeInactive(_ s: WCSession) {}
    func sessionDidDeactivate(_ s: WCSession) { s.activate() }
    func sessionReachabilityDidChange(_ s: WCSession) { report(s) }
    func sessionWatchStateDidChange(_ s: WCSession) { report(s) }
    /// The Watch asks for an acknowledgement now and then to measure how congested the link is.
    func session(_ s: WCSession, didReceiveMessageData d: Data, replyHandler: @escaping (Data) -> Void) { replyHandler(Data()); session(s, didReceiveMessageData: d) }
    func session(_ s: WCSession, didReceiveMessageData d: Data) {
        guard let p = try? JSONDecoder().decode(WatchPacket.self, from: d) else { return }
        switch p { case .message(let m): fromWatch(m); case .hello: if let l = lock.withLock({ latest }) { s.sendMessageData(l, replyHandler: nil, errorHandler: nil) }; case .state: break }
    }
}
