import Foundation
import WristDeckCore

struct MotionPoint { var time: TimeInterval, orientation: Orientation, rotation: Vector3, acceleration: Vector3 }

/// Runs the control engine on its own queue, away from SwiftUI. High-rate motion goes from here straight to the
/// cursor; the interface samples `snapshot` at its own pace.
final class InputHub: @unchecked Sendable {
    enum Event { case effect(ControlEffect), calibrated(InputSource, Result<Calibration, CalibrationError>) }
    struct Snapshot {
        var status: [InputSource: SourceStatus] = [:], live: Set<InputSource> = [], history: [InputSource: [MotionPoint]] = [:]
        var mode = ControlMode.off, isPaused = false, isClutched = false, isPrecise = false, isDragging = false
        var processingMicroseconds = 0.0, cursorSource = InputSource.watch
    }
    let injector = InputInjector()
    var onEvent: @Sendable (Event) -> Void = { _ in }
    private let queue = DispatchQueue(label: "wristdeck.input", qos: .userInteractive)
    private var engine = ControlEngine(), history: [InputSource: [MotionPoint]] = [:]
    private var calibrators: [InputSource: (Calibrator, deadline: TimeInterval)] = [:]
    private var recording: (source: InputSource, samples: [MotionSample], mount: Mount)?
    private var heard: [UUID: TimeInterval] = [:], timer: DispatchSourceTimer?, cost = ExponentialMovingAverage(alpha: 0.05)
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init() {
        let t = DispatchSource.makeTimerSource(queue: queue); t.schedule(deadline: .now(), repeating: 0.05, leeway: .milliseconds(10))
        t.setEventHandler { [weak self] in self?.tick() }; t.resume(); timer = t
    }
    private func tick() {
        apply(engine.tick(now: now))
        // A device that goes quiet mid-drag must not leave the button down.
        for id in Set(engine.held.values) where id != Self.localID { if now - (heard[id] ?? 0) > 1.5 { apply(engine.deviceDisconnected(id)) } }
        for (s, c) in calibrators where now > c.deadline { finishCalibration(s, c.0) }
    }
    static let localID = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    static let simulatorID = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    private func apply(_ effects: [ControlEffect], simulated: Bool = false) {
        for e in effects {
            switch e {
            // Simulated motion never drives the real cursor.
            case .move(let x, let y): if !simulated { injector.move(dx: x, dy: y) }
            case .scroll(let x, let y): if !simulated { injector.scroll(dx: x, dy: y) }
            case .button(let b, let d, let c): injector.button(b, down: d, clicks: c)
            case .releaseEverything: injector.releaseEverything()
            case .emergencyStopped: injector.releaseEverything(); onEvent(.effect(e))
            default: onEvent(.effect(e))
            }
        }
    }
    func noteHeard(_ id: UUID) { queue.async { self.heard[id] = self.now } }

    func motion(_ b: MotionBatch, from id: UUID) {
        queue.async { [self] in
            let start = DispatchTime.now().uptimeNanoseconds
            heard[id] = now
            let before = engine.status(b.source).received
            apply(engine.handle(b, from: id, now: now), simulated: b.isSimulated)
            let st = engine.status(b.source)
            guard st.received > before else { return }
            var h = history[b.source] ?? []
            for s in b.samples where s.isPlausible { h.append(.init(time: s.timestamp, orientation: st.orientation, rotation: s.rotationRate, acceleration: s.userAcceleration)) }
            history[b.source] = h.suffix(240)
            if calibrators[b.source] != nil {
                for s in b.samples { calibrators[b.source]!.0.add(s, mount: b.mount) }
                if calibrators[b.source]!.0.progress >= 1 { finishCalibration(b.source, calibrators[b.source]!.0) }
            }
            if recording?.source == b.source { recording!.samples += b.samples; recording!.mount = b.mount }
            _ = cost.update(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000)
        }
    }
    func pointer(dx: Double, dy: Double, from id: UUID) { queue.async { self.heard[id] = self.now; self.apply(self.engine.pointer(dx: dx, dy: dy, now: self.now)) } }
    func scroll(dx: Double, dy: Double, from id: UUID) { queue.async { self.heard[id] = self.now; self.apply(self.engine.scroll(dx: dx, dy: dy, now: self.now)) } }
    func button(_ b: PointerButton, down: Bool, clicks: Int, from id: UUID) { queue.async { self.heard[id] = self.now; self.apply(self.engine.button(b, down: down, clicks: clicks, from: id)) } }
    func toggleDrag() { queue.async { let d = self.engine.held[.left] != nil; if let owner = self.engine.held[.left] ?? Optional(Self.localID) { self.apply(self.engine.button(.left, down: !d, clicks: 1, from: owner)) } } }

    func configure(_ c: WristDeckConfiguration) {
        queue.async { [self] in
            // Changing the steering source rebuilds the filters, so only assign on a real change.
            if engine.preferences != c.preferences { engine.preferences = c.preferences }
            engine.configure(gestures: c.gestures, combinations: c.combinations, calibrations: c.calibrations)
        }
    }
    func setMode(_ m: ControlMode, config: WristDeckConfiguration) {
        queue.sync { apply(engine.setMode(m)); if c(config), m == .airMouse { engine.setClutched(true) } }
        configure(config)
    }
    private func c(_ x: WristDeckConfiguration) -> Bool { x.preferences.requireTouchToSteer }
    func setPaused(_ p: Bool) { queue.sync { apply(engine.setPaused(p)) } }
    func setTesting(_ t: Bool, config: WristDeckConfiguration) { queue.sync { engine.isTesting = t }; configure(config) }
    func setClutched(_ c: Bool) { queue.async { self.engine.setClutched(c) } }
    func setPrecise(_ p: Bool) { queue.async { self.engine.setPrecise(p) } }
    func enableTemporarily(_ s: InputSource, seconds: Double) { queue.async { self.engine.enableTemporarily(s, seconds: seconds, now: self.now) } }
    func recenter(moveCursor: Bool) { queue.async { self.engine.recenter(); if moveCursor { self.injector.centre() } } }
    /// Synchronous so that control is already gone when this returns.
    func emergencyStop() { queue.sync { apply(engine.emergencyStop()) } }
    func disconnected(_ id: UUID) { queue.async { self.apply(self.engine.deviceDisconnected(id)); self.heard[id] = nil } }

    func calibrate(_ s: InputSource) { queue.async { self.calibrators[s] = (Calibrator(), self.now + 6) } }
    func calibrationProgress(_ s: InputSource) -> Double? { queue.sync { calibrators[s]?.0.progress } }
    private func finishCalibration(_ s: InputSource, _ c: Calibrator) {
        calibrators[s] = nil
        do { let r = try c.finish(); engine.setNeutral(r.neutral, for: s); onEvent(.calibrated(s, .success(r))) } catch { onEvent(.calibrated(s, .failure(error))) }
    }
    func startRecording(_ s: InputSource) { queue.sync { recording = (s, [], .plusY) } }
    func stopRecording() -> (samples: [MotionSample], mount: Mount) { queue.sync { defer { recording = nil }; return (recording?.samples ?? [], recording?.mount ?? .plusY) } }

    func snapshot(history wantsHistory: Bool = false) -> Snapshot {
        queue.sync {
            var s = Snapshot(mode: engine.mode, isPaused: engine.isPaused, isClutched: engine.isClutched, isPrecise: engine.isPrecise, isDragging: engine.held[.left] != nil, processingMicroseconds: cost.value ?? 0, cursorSource: engine.cursorSource)
            for x in InputSource.allCases { s.status[x] = engine.status(x); if engine.isLive(x, now: now) { s.live.insert(x) } }
            if wantsHistory { s.history = history }
            return s
        }
    }
}
