import Foundation

public enum PointerButton: String, Codable, Sendable { case left, right }

public enum SuspensionReason: String, Codable, Sendable { case staleMotion, disconnected }

/// What the engine wants done. The Mac app carries these out; tests just inspect them.
public enum ControlEffect: Equatable, Sendable {
    case move(dx: Double, dy: Double)
    case scroll(dx: Double, dy: Double)
    case button(PointerButton, down: Bool, clicks: Int)
    case releaseEverything
    case gesture(GestureEvent)
    case combination(GestureCombination)
    case suspended(InputSource, SuspensionReason)
    case resumed(InputSource)
    case emergencyStopped
}

public struct SourceStatus: Sendable, Equatable {
    public init() {}
    public var latest: MotionSample?
    public var orientation = Orientation.zero
    public var mount = Mount.plusY
    public var isSimulated = false
    public var arrivedAt: TimeInterval = 0
    public var sampleRate = 0.0
    public var lost = 0, received = 0, stale = 0
    public var confidence = 0.0
    public var isTrackingGesture = false
    public var lossFraction: Double { received + lost > 0 ? Double(lost) / Double(received + lost) : 0 }
}

/// Estimates how late a batch is by comparing sender and receiver clocks against the best delivery seen so far.
public struct StalenessFilter: Sendable {
    public static let maximumExtraDelay: TimeInterval = 0.3
    private var bestOffset: Double?, lastSequence: UInt64?
    public private(set) var lost = 0
    public init() {}
    public enum Verdict: Equatable, Sendable { case fresh, late, duplicate }
    public mutating func judge(sequence: UInt64, count: Int, sentAt: TimeInterval, now: TimeInterval) -> Verdict {
        let end = sequence &+ UInt64(max(count, 1))
        if let l = lastSequence {
            // A large step back means the sender restarted, not that a packet arrived out of order.
            if sequence < l { if l - sequence < 1000 { return .duplicate }; bestOffset = nil } else { lost += Int(min(sequence - l, 10_000)) }
        }
        lastSequence = end
        let offset = now - sentAt
        // Drift the reference upward slowly so clock skew cannot make good data look late.
        let best = min(offset, (bestOffset ?? offset) + 0.0005); bestOffset = best
        return offset - best > Self.maximumExtraDelay ? .late : .fresh
    }
}

/// Single owner of input state: modes, permissions, conflicts, staleness and the emergency stop.
/// A pure value type: feed it events and the current time, and it returns effects.
public struct ControlEngine: Sendable {
    public static let staleAfter: TimeInterval = 0.25
    /// Touching a trackpad takes the cursor from motion for this long.
    public static let touchPriority: TimeInterval = 0.35

    private struct Channel: Sendable {
        var status = SourceStatus(), filter = StalenessFilter(), outliers = OutlierRejector()
        var gestures = GestureEngine(), device: UUID?, neutral: Orientation?, suspended = false
        var rateWindow: [TimeInterval] = []
    }
    public private(set) var mode = ControlMode.off
    public private(set) var isPaused = false
    public private(set) var isClutched = false
    public private(set) var isPrecise = false
    public private(set) var held: [PointerButton: UUID] = [:]
    public var preferences = Preferences() { didSet { configureMouse() } }
    private var channels: [InputSource: Channel] = [:]
    private var mouse = AirMouse(), touchedAt = -Double.infinity
    private var temporary: (source: InputSource, until: TimeInterval)?
    private var combinations: [GestureCombination] = [], recent: [(UUID, TimeInterval)] = []
    /// When set, gestures are recognised but reported to the test area only and the cursor stays still.
    public var isTesting = false

    public init() {}
    private mutating func configureMouse() { mouse.settings = cursorSource == .headphones ? preferences.headMouse : preferences.airMouse }

    public mutating func configure(gestures: [GestureDefinition], combinations: [GestureCombination], calibrations: [InputSource: Calibration]) {
        self.combinations = combinations.filter(\.isEnabled)
        for s in InputSource.allCases {
            var c = channels[s] ?? Channel()
            c.gestures.set(gestures.filter { $0.source == s && (isTesting || $0.modes.contains(mode)) })
            c.neutral = calibrations[s]?.neutral ?? c.neutral
            channels[s] = c
        }
    }
    public func status(_ s: InputSource) -> SourceStatus { channels[s]?.status ?? SourceStatus() }
    public func isLive(_ s: InputSource, now: TimeInterval) -> Bool { channels[s].map { $0.status.received > 0 && now - $0.status.arrivedAt < Self.staleAfter } ?? false }
    public var cursorSource: InputSource { temporary?.source ?? preferences.cursorSource }

    // MARK: Modes and safety

    public mutating func setMode(_ m: ControlMode) -> [ControlEffect] {
        guard m != mode else { return [] }
        mode = m; isClutched = false; isPrecise = false; temporary = nil; mouse.reset(); recent = []
        return releaseAll()
    }
    public mutating func setPaused(_ p: Bool) -> [ControlEffect] {
        guard p != isPaused else { return [] }
        isPaused = p; mouse.reset(); for s in channels.keys { channels[s]!.gestures.reset() }
        return p ? releaseAll() : []
    }
    /// Pauses, leaves motion control and lets go of everything. Resuming input does not re-enter the old mode.
    public mutating func emergencyStop() -> [ControlEffect] {
        mode = .off; isPaused = true; isClutched = false; temporary = nil; mouse.reset()
        for s in channels.keys { channels[s]!.gestures.reset() }
        held = [:]
        return [.releaseEverything, .emergencyStopped]
    }
    private mutating func releaseAll() -> [ControlEffect] { held = [:]; return [.releaseEverything] }
    public mutating func setClutched(_ c: Bool) { isClutched = c; mouse.reset() }
    public mutating func setPrecise(_ p: Bool) { isPrecise = p; mouse.precision = p }
    public mutating func enableTemporarily(_ s: InputSource, seconds: Double, now: TimeInterval) { temporary = (s, now + seconds.clamped(1...30)); mouse.reset(); configureMouse() }

    /// Makes the current pose neutral.
    public mutating func recenter() {
        mouse.reset()
        for s in channels.keys { if let l = channels[s]!.status.latest { channels[s]!.neutral = Orientation(sample: l, mount: channels[s]!.status.mount) }; channels[s]!.gestures.reset() }
    }
    public mutating func setNeutral(_ o: Orientation, for s: InputSource) { channels[s, default: Channel()].neutral = o }

    public mutating func deviceDisconnected(_ id: UUID) -> [ControlEffect] {
        var out: [ControlEffect] = []
        if held.values.contains(id) { out += releaseAll() }
        for s in channels.keys where channels[s]!.device == id {
            if channels[s]!.status.received > 0 { out.append(.suspended(s, .disconnected)) }
            let neutral = channels[s]!.neutral, gestures = channels[s]!.gestures
            channels[s] = Channel(); channels[s]!.neutral = neutral; channels[s]!.gestures = gestures; channels[s]!.gestures.reset()
            if s == cursorSource { mouse.reset() }
        }
        return out
    }

    /// Call regularly: motion that stops arriving must stop the cursor and drop any motion-held drag.
    public mutating func tick(now: TimeInterval) -> [ControlEffect] {
        var out: [ControlEffect] = []
        if let t = temporary, now > t.until { temporary = nil; mouse.reset(); configureMouse() }
        for s in channels.keys where channels[s]!.status.received > 0 && !channels[s]!.suspended && now - channels[s]!.status.arrivedAt > Self.staleAfter {
            channels[s]!.suspended = true; channels[s]!.gestures.reset(); channels[s]!.status.sampleRate = 0
            channels[s]!.rateWindow = []
            if s == cursorSource {
                mouse.reset()
                if mode == .airMouse || mode == .presentation, !held.isEmpty { out += releaseAll() }
            }
            out.append(.suspended(s, .staleMotion))
        }
        return out
    }

    // MARK: Motion

    public mutating func handle(_ b: MotionBatch, from device: UUID, now: TimeInterval) -> [ControlEffect] {
        guard !b.samples.isEmpty, b.samples.count <= MotionBatch.maximumSamples else { return [] }
        var c = channels[b.source] ?? Channel(), out: [ControlEffect] = []
        defer { channels[b.source] = c }
        // One device owns a source at a time; another may take over only once the first goes quiet.
        if let owner = c.device, owner != device {
            guard now - c.status.arrivedAt > 1 else { return [] }
            let neutral = c.neutral, gestures = c.gestures
            c = Channel(); c.neutral = neutral; c.gestures = gestures; c.gestures.reset(); mouse.reset()
        }
        c.device = device
        let verdict = c.filter.judge(sequence: b.sequence, count: b.samples.count, sentAt: b.sentAt, now: now)
        c.status.lost = c.filter.lost
        guard verdict == .fresh else { c.status.stale += b.samples.count; return [] }
        if c.suspended { c.suspended = false; out.append(.resumed(b.source)) }
        if c.status.isSimulated != b.isSimulated || c.status.mount != b.mount { c.neutral = nil; mouse.reset(); c.gestures.reset(); c.outliers.reset() }
        c.status.isSimulated = b.isSimulated; c.status.arrivedAt = now; c.status.mount = b.mount
        let mount = b.mount
        var dx = 0.0, dy = 0.0
        let steering = steers(b.source, now: now)
        if !steering, b.source == cursorSource { mouse.reset() }
        for s in b.samples where c.outliers.accept(s) {
            c.status.received += 1; c.status.latest = s
            c.rateWindow.append(s.timestamp)
            let absolute = Orientation(sample: s, mount: mount), neutral = c.neutral ?? absolute
            c.neutral = neutral
            c.status.orientation = absolute.relative(to: neutral)
            if steering { let d = mouse.update(s, mount: mount); dx += d.dx; dy += d.dy }
            guard isTesting || (!isPaused && mode != .off && preferences.allowedSources.contains(b.source)) else { continue }
            if let e = c.gestures.process(MotionFeatures(sample: s, mount: mount, neutral: neutral), simulated: b.isSimulated) {
                out.append(.gesture(e)); out += combine(e)
            }
        }
        if let l = c.rateWindow.last { c.rateWindow.removeAll { l - $0 > 1 }
            if let f = c.rateWindow.first, l > f { c.status.sampleRate = Double(c.rateWindow.count - 1) / (l - f) } }
        c.status.confidence = c.gestures.lastConfidence; c.status.isTrackingGesture = c.gestures.isTracking
        if dx != 0 || dy != 0 {
            if b.source == .headphones, preferences.headScroll { out.append(.scroll(dx: 0, dy: -dy * 0.35)) } else { out.append(.move(dx: dx, dy: dy)) }
        }
        return out
    }
    private func steers(_ s: InputSource, now: TimeInterval) -> Bool {
        s == cursorSource && !isPaused && !isTesting && !isClutched && (mode == .airMouse || temporary?.source == s)
            && preferences.allowedSources.contains(s) && now - touchedAt > Self.touchPriority
    }
    private mutating func combine(_ e: GestureEvent) -> [ControlEffect] {
        defer { recent.append((e.gestureID, e.timestamp)); recent = recent.suffix(6) }
        guard let c = combinations.first(where: { c in c.second == e.gestureID && recent.contains { $0.0 == c.first && e.timestamp - $0.1 >= 0 && e.timestamp - $0.1 <= c.window } }) else { return [] }
        recent = []; return [.combination(c)]
    }

    // MARK: Touch

    public mutating func pointer(dx: Double, dy: Double, now: TimeInterval) -> [ControlEffect] {
        guard !isPaused, dx.isFinite, dy.isFinite else { return [] }
        touchedAt = now
        let speed = (dx * dx + dy * dy).squareRoot(), g = preferences.trackpadSensitivity * (1.1 + min(speed / 12, 1.6))
        return [.move(dx: (dx * g).clamped(-600...600), dy: (dy * g).clamped(-600...600))]
    }
    public mutating func scroll(dx: Double, dy: Double, now: TimeInterval) -> [ControlEffect] {
        guard !isPaused, dx.isFinite, dy.isFinite else { return [] }
        touchedAt = now
        let g = preferences.scrollSensitivity * (preferences.naturalScrolling ? 1 : -1)
        return [.scroll(dx: (dx * g).clamped(-400...400), dy: (dy * g).clamped(-400...400))]
    }
    public mutating func button(_ b: PointerButton, down: Bool, clicks: Int, from device: UUID) -> [ControlEffect] {
        if down {
            guard !isPaused, held[b] == nil else { return [] }
            held[b] = device
        } else {
            guard held[b] == device else { return [] }
            held[b] = nil
        }
        return [.button(b, down: down, clicks: clicks.clamped(1, 3))]
    }
}
extension Int { func clamped(_ a: Int, _ b: Int) -> Int { Swift.min(b, Swift.max(a, self)) } }
