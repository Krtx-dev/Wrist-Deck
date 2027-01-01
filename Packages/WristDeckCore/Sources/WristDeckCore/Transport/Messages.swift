import Foundation

public enum LinkConstants {
    public static let serviceType = "_wristdeck._tcp"
    public static let protocolVersion = 2
    public static let maximumFrame = 256 * 1024
    /// Strangers get far less room and time than authenticated devices.
    public static let maximumHandshakeFrame = 4096
    public static let handshakeTimeout: TimeInterval = 8
    public static let maximumUnauthenticated = 4
    /// A device unused for this long must pair again.
    public static let trustLifetime: TimeInterval = 30 * 86_400
    public static let heartbeat: TimeInterval = 0.5
    /// Silence longer than this ends the connection.
    public static let timeout: TimeInterval = 3
    public static let pairingWindow: TimeInterval = 120
}

public enum Capability: String, Codable, Sendable, CaseIterable {
    case deviceMotion, headphoneMotion, touchPointer, keyboard, crown, haptics, watchRelay, doubleTap
}
public struct PeerInfo: Codable, Hashable, Sendable {
    public var id: UUID, name: String, kind: PeerKind, model: String, system: String, capabilities: Set<Capability>
    public init(id: UUID, name: String, kind: PeerKind, model: String, system: String, capabilities: Set<Capability>) {
        self.id = id; self.name = name; self.kind = kind; self.model = model; self.system = system; self.capabilities = capabilities
    }
}
extension PeerInfo {
    /// Text from another device is shown to people, so control characters, direction overrides and excess length are removed.
    public static func clean(_ s: String, limit: Int = 48) -> String {
        let bad = CharacterSet.controlCharacters.union(.newlines).union(.illegalCharacters)
        let t = String(String.UnicodeScalarView(s.unicodeScalars.filter { !bad.contains($0) && $0.properties.generalCategory != .format })).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Unnamed device" : String(t.prefix(limit))
    }
    public var sanitized: PeerInfo { var i = self; i.name = Self.clean(name); i.model = model.isEmpty ? "" : Self.clean(model); i.system = system.isEmpty ? "" : Self.clean(system); return i }
}
/// Facts a companion reports about itself. Anything it cannot measure stays nil.
public struct DeviceStatus: Codable, Hashable, Sendable {
    public var info: PeerInfo, battery: Double?, isCharging: Bool?
    public var motionAvailable: Bool, motionActive: Bool, motionError: String?
    public var headphonesConnected: Bool?, watchPaired: Bool?, watchReachable: Bool?
    public init(info: PeerInfo, battery: Double? = nil, isCharging: Bool? = nil, motionAvailable: Bool = false, motionActive: Bool = false, motionError: String? = nil) {
        self.info = info; self.battery = battery; self.isCharging = isCharging; self.motionAvailable = motionAvailable; self.motionActive = motionActive; self.motionError = motionError
    }
}
public struct TimerState: Codable, Hashable, Sendable {
    public var elapsed: TimeInterval, duration: TimeInterval, isRunning: Bool
    public init(elapsed: TimeInterval, duration: TimeInterval, isRunning: Bool) { self.elapsed = elapsed; self.duration = duration; self.isRunning = isRunning }
}
public struct TrackInfo: Codable, Hashable, Sendable {
    public var title, artist, app: String, isPlaying: Bool
    public init(title: String, artist: String, app: String, isPlaying: Bool) { self.title = title; self.artist = artist; self.app = app; self.isPlaying = isPlaying }
}
/// What companions need to draw their controls.
public struct HostState: Codable, Hashable, Sendable {
    public var macName = "", mode = ControlMode.off, isPaused = false, isClutched = false, isPrecise = false
    public var canControl = false                       // Accessibility permission granted
    public var cursorSource = InputSource.watch
    public var profileName = "", shortcuts: [Shortcut] = [], crown = CrownFunction.scrollVertical
    public var timer = TimerState(elapsed: 0, duration: 1200, isRunning: false)
    public var volume: Double?, track: TrackInfo?
    public var pendingConfirmation: String?
    public var haptics = true, touchToSteer = false
    /// Input was stopped at the Mac, so only the Mac can resume it.
    public var resumeOnMacOnly = false
    /// Sources whose motion the Mac wants now; companions stop their sensors otherwise.
    public var wantsMotion: Set<InputSource> = []
    public var motionRate = 50.0
    public init() {}
}
public enum HapticCue: String, Codable, Sendable { case click, success, warning, stop, tick }

public enum LinkMessage: Codable, Sendable, Equatable {
    case ping(TimeInterval), pong(TimeInterval)
    case status(DeviceStatus)
    case host(HostState)
    case motion(MotionBatch)
    case pointer(dx: Double, dy: Double)
    case scroll(dx: Double, dy: Double)
    case button(PointerButton, down: Bool, clicks: Int)
    case key(KeyCombo)
    case text(String)
    case crown(Double)
    case presentation(PresentationAction)
    case media(MediaAction)
    case shortcut(UUID)
    case setMode(ControlMode)
    case setPaused(Bool)
    case setClutched(Bool)
    case setPrecise(Bool)
    case recenter
    case calibrate(InputSource)
    case confirm(Bool)
    case timer(running: Bool, reset: Bool)
    case haptic(HapticCue)
    case emergencyStop
    case goodbye
    /// A Watch message carried by its iPhone, or a host message on its way to the Watch.
    indirect case relayed(LinkMessage)
}

/// Bounded send queue. While the network is busy, movement is merged and old motion is dropped, so it never backs up.
public struct Outbox: Sendable {
    public static let maximumEvents = 256
    private var events: [LinkMessage] = []
    private var motion: [String: LinkMessage] = [:], order: [String] = []
    public private(set) var droppedSamples = 0
    public init() {}
    public var isEmpty: Bool { events.isEmpty && motion.isEmpty }
    public var count: Int { events.count + motion.count }

    @discardableResult public mutating func push(_ m: LinkMessage) -> Bool {
        if case .motion(let b) = m { merge(b, key: b.source.rawValue, wrap: { .motion($0) }); return true }
        if case .relayed(.motion(let b)) = m { merge(b, key: "relayed." + b.source.rawValue, wrap: { .relayed(.motion($0)) }); return true }
        if let last = events.last, let j = Self.join(last, m) { events[events.count - 1] = j; return true }
        if case .host = m { events.removeAll { if case .host = $0 { true } else { false } } }
        guard events.count < Self.maximumEvents else { return false }
        events.append(m); return true
    }
    private static func join(_ a: LinkMessage, _ b: LinkMessage) -> LinkMessage? {
        switch (a, b) {
        case let (.pointer(x, y), .pointer(u, v)): .pointer(dx: x + u, dy: y + v)
        case let (.scroll(x, y), .scroll(u, v)): .scroll(dx: x + u, dy: y + v)
        case let (.crown(x), .crown(u)): .crown(x + u)
        case let (.relayed(x), .relayed(y)): join(x, y).map { .relayed($0) }
        default: nil
        }
    }
    private mutating func merge(_ b: MotionBatch, key: String, wrap: (MotionBatch) -> LinkMessage) {
        var n = b
        switch motion[key] {
        case .motion(let old)?, .relayed(.motion(let old))?:
            if old.mount == b.mount, old.isSimulated == b.isSimulated, old.sequence &+ UInt64(old.samples.count) == b.sequence {
                let all = old.samples + b.samples, extra = max(0, all.count - MotionBatch.maximumSamples)
                n.samples = Array(all.dropFirst(extra)); n.sequence = old.sequence &+ UInt64(extra); droppedSamples += extra
            }
        default: order.append(key)
        }
        motion[key] = wrap(n)
    }
    public mutating func pop() -> LinkMessage? {
        if !events.isEmpty { return events.removeFirst() }
        guard !order.isEmpty else { return nil }
        return motion.removeValue(forKey: order.removeFirst())
    }
}

/// Length-prefixed framing over a byte stream.
public struct FrameDecoder: Sendable {
    public enum FrameError: Error, Equatable, Sendable { case tooLarge }
    private var buffer = Data()
    public var limit = LinkConstants.maximumFrame
    public init() {}
    public static func encode(_ p: Data) -> Data { var n = UInt32(p.count).bigEndian; return Data(bytes: &n, count: 4) + p }
    public mutating func append(_ d: Data) throws(FrameError) -> [Data] {
        buffer.append(d); var out: [Data] = []
        while buffer.count >= 4 {
            let n = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard n <= limit else { throw .tooLarge }
            guard buffer.count >= 4 + n else { break }
            out.append(Data(buffer.dropFirst(4).prefix(n))); buffer = Data(buffer.dropFirst(4 + n))
        }
        return out
    }
}

/// Token bucket. Stops a misbehaving device from flooding the Mac with commands.
public struct RateLimiter: Sendable {
    private let rate: Double, burst: Double; private var tokens: Double, last: TimeInterval?
    public init(rate: Double, burst: Double) { self.rate = rate; self.burst = burst; tokens = burst }
    public mutating func allow(now: TimeInterval) -> Bool {
        if let l = last { tokens = min(burst, tokens + max(0, now - l) * rate) }; last = now
        guard tokens >= 1 else { return false }; tokens -= 1; return true
    }
}
