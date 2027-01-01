import Foundation
import Testing
@testable import WristDeckCore

struct Rig {
    var engine = ControlEngine(), config = WristDeckConfiguration.makeDefault(), now = 1000.0, seq: UInt64 = 0
    let device = UUID()
    init(_ mode: ControlMode = .airMouse) { _ = engine.setMode(mode); sync() }
    mutating func sync() { engine.preferences = config.preferences; engine.configure(gestures: config.gestures, combinations: config.combinations, calibrations: [:]) }
    mutating func play(_ source: InputSource = .watch, mount: Mount = .plusX, _ b: (inout SyntheticMotion) -> Void) -> [ControlEffect] {
        var m = SyntheticMotion(mount: mount, start: now); b(&m); var out: [ControlEffect] = []
        for s in m.samples { now = s.timestamp; seq += 1; out += engine.handle(MotionBatch(source: source, mount: mount, sequence: seq, sentAt: now, samples: [s]), from: device, now: now) }
        return out
    }
}
extension [ControlEffect] {
    var moved: Bool { contains { if case .move = $0 { true } else { false } } }
    var gestures: [GestureKind] { compactMap { if case .gesture(let g) = $0 { g.kind } else { nil } } }
}

@Suite struct ControlTests {
    @Test func cursorMovesOnlyInAirMouseMode() {
        var r = Rig(); check(r.play { $0.move(yaw: -20, over: 0.4) }.moved)
        for m in [ControlMode.off, .media, .gestures, .presentation] { var x = Rig(m); check(!x.play { $0.move(yaw: -20, over: 0.4) }.moved) }
    }
    @Test func offModeIgnoresGestures() { var r = Rig(.off); check(r.play { $0.hold(0.3); $0.move(yaw: 35, over: 0.22); $0.hold(0.5) }.gestures.isEmpty) }
    @Test func flicksAreHiddenWhileSteering() {
        var r = Rig(); check(r.play { $0.hold(0.3); $0.move(yaw: 35, over: 0.22); $0.hold(0.5) }.gestures.isEmpty)
        var p = Rig(.presentation); check(p.play { $0.hold(0.3); $0.move(yaw: 35, over: 0.22); $0.hold(0.5) }.gestures == [.flickLeft])
    }
    @Test func emergencyStopReleasesAndPauses() {
        var r = Rig(); check(r.engine.button(.left, down: true, clicks: 1, from: r.device) == [.button(.left, down: true, clicks: 1)])
        check(r.engine.emergencyStop() == [.releaseEverything, .emergencyStopped])
        check(r.engine.isPaused && r.engine.mode == .off && r.engine.held.isEmpty)
        check(!r.play { $0.move(yaw: -20, over: 0.4) }.moved)
        check(r.engine.pointer(dx: 5, dy: 5, now: r.now).isEmpty)
        check(r.engine.button(.left, down: true, clicks: 1, from: r.device).isEmpty)
        _ = r.engine.setPaused(false); check(r.engine.mode == .off)
    }
    @Test func staleMotionSuspendsThenResumes() {
        var r = Rig(); _ = r.play { $0.hold(0.2) }; _ = r.engine.button(.left, down: true, clicks: 1, from: r.device)
        let e = r.engine.tick(now: r.now + 0.4)
        check(e.contains(.releaseEverything) && e.contains(.suspended(.watch, .staleMotion)))
        check(r.engine.tick(now: r.now + 0.5).isEmpty)
        r.now += 1; check(r.play { $0.hold(0.1) }.contains(.resumed(.watch)))
    }
    @Test func disconnectReleasesDragOnlyForThatDevice() {
        var r = Rig(); let other = UUID(); _ = r.engine.button(.left, down: true, clicks: 1, from: r.device)
        check(!r.engine.deviceDisconnected(other).contains(.releaseEverything))
        check(r.engine.deviceDisconnected(r.device).contains(.releaseEverything))
    }
    @Test func buttonBelongsToTheDeviceThatPressedIt() {
        var r = Rig(); let other = UUID(); _ = r.engine.button(.left, down: true, clicks: 1, from: r.device)
        check(r.engine.button(.left, down: true, clicks: 1, from: other).isEmpty); check(r.engine.button(.left, down: false, clicks: 1, from: other).isEmpty)
    }
    @Test func touchOutranksMotion() {
        var r = Rig(); _ = r.play { $0.hold(0.2) }; check(r.engine.pointer(dx: 3, dy: 0, now: r.now).moved)
        check(!r.play { $0.move(yaw: -10, over: 0.2) }.moved); check(r.play { $0.hold(0.3); $0.move(yaw: -20, over: 0.4) }.moved)
    }
    @Test func clutchFreezesCursor() { var r = Rig(); r.engine.setClutched(true); check(!r.play { $0.move(yaw: -20, over: 0.4) }.moved); r.engine.setClutched(false); check(r.play { $0.move(yaw: 20, over: 0.4) }.moved) }
    @Test func deniedSourceIsIgnored() { var r = Rig(); r.config.preferences.allowedSources = [.iPhone]; r.sync(); check(!r.play { $0.move(yaw: -20, over: 0.4) }.moved) }
    @Test func onlyTheChosenSourceSteers() {
        var r = Rig(); check(!r.play(.iPhone, mount: .plusY) { $0.move(yaw: -20, over: 0.4) }.moved)
        r.engine.enableTemporarily(.iPhone, seconds: 5, now: r.now); check(r.play(.iPhone, mount: .plusY) { $0.move(yaw: -20, over: 0.4) }.moved)
        _ = r.engine.tick(now: r.now + 6); check(r.engine.cursorSource == .watch)
    }
    @Test func secondDeviceCannotHijackASource() {
        var r = Rig(); _ = r.play { $0.hold(0.2) }; var m = SyntheticMotion(mount: .plusX, start: r.now); m.hold(0.1)
        check(r.engine.handle(.init(source: .watch, mount: .plusX, sequence: 1, sentAt: 0, samples: [m.samples[0]]), from: UUID(), now: r.now).isEmpty)
    }
    @Test func testingRecognisesWithoutMoving() { var r = Rig(.off); r.engine.isTesting = true; r.sync(); let e = r.play { $0.hold(0.3); $0.move(yaw: 35, over: 0.22); $0.hold(0.5) }; check(e.gestures == [.flickLeft] && !e.moved) }
    @Test func combinationNeedsOrderAndTime() {
        func run(gap: Double) -> Bool {
            var r = Rig(.presentation); let a = r.config.gestures.first { $0.kind == .flickLeft }!.id, b = r.config.gestures.first { $0.kind == .rotateClockwise }!.id
            r.config.combinations = [.init(first: a, second: b, window: 2, action: .recenter)]; r.sync()
            return r.play { $0.hold(0.3); $0.move(yaw: 35, over: 0.22); $0.hold(gap); $0.move(roll: 60, over: 0.24); $0.hold(0.5) }.contains { if case .combination = $0 { true } else { false } }
        }
        check(run(gap: 0.9)); check(!run(gap: 3))
    }
    @Test func stalenessFilter() {
        var f = StalenessFilter(); check(f.judge(sequence: 0, count: 2, sentAt: 10, now: 500) == .fresh)
        check(f.judge(sequence: 2, count: 1, sentAt: 10.04, now: 500.05) == .fresh)
        check(f.judge(sequence: 3, count: 1, sentAt: 10.06, now: 500.9) == .late)
        check(f.judge(sequence: 1, count: 1, sentAt: 10.02, now: 500.9) == .duplicate)
        check(f.judge(sequence: 10, count: 1, sentAt: 11, now: 501.01) == .fresh); check(f.lost == 6)
    }
    @Test func statusReportsMeasuredRate() { var r = Rig(); _ = r.play { $0.hold(2) }; check(abs(r.engine.status(.watch).sampleRate - 50) < 1) }
}

@Suite struct ConfigurationTests {
    let c = WristDeckConfiguration.makeDefault()
    func temp() -> URL { FileManager.default.temporaryDirectory.appending(path: "wd-\(UUID())/config.json") }
    @Test func savesAndLoads() throws { let s = ConfigurationStore(url: temp()); var x = c; x.preferences.airMouse.sensitivity = 1.7; try s.save(x); let r = s.load(); check(r.0 == x && r.1 == .loaded) }
    @Test func missingFileCreatesDefaults() { check(ConfigurationStore(url: temp()).load().1 == .created) }
    @Test func damagedFileIsKept() throws {
        let u = temp(); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("{oops".utf8).write(to: u)
        guard case .recovered(let b) = ConfigurationStore(url: u).load().1 else { Issue.record("expected recovery"); return }
        check(try Data(contentsOf: b) == Data("{oops".utf8))
    }
    @Test func versionOneMigrates() throws {
        let u = temp(), s = ConfigurationStore(url: u); try s.save(c)
        var j = try JSONSerialization.jsonObject(with: Data(contentsOf: u)) as! [String: Any]; j["version"] = 1; j["combinations"] = nil
        var p = j["preferences"] as! [String: Any]; p["headScroll"] = nil; p["trackpadSensitivity"] = 1.4; j["preferences"] = p
        try JSONSerialization.data(withJSONObject: j).write(to: u)
        let r = s.load(); check(r.1 == .migrated(from: 1)); check(r.0.preferences.trackpadSensitivity == 1.4 && r.0.version == 2)
    }
    @Test func profileSelection() {
        func pick(_ b: String?, auto: Bool = true, over: UUID? = nil) -> String? { ProfileSelector(profiles: c.profiles, automatic: auto, override: over, fallback: c.generalProfileID).select(frontmost: b)?.name }
        check(pick("com.apple.Safari") == "Safari"); check(pick("com.unknown") == "General"); check(pick("com.apple.Safari", auto: false) == "General")
        check(pick("com.apple.Safari", over: c.profiles.first { $0.name == "Finder" }!.id) == "Finder")
    }
    @Test func mappingPrecedence() {
        let f = c.gestures.first { $0.kind == .flickRight }!, safari = c.profiles.first { $0.name == "Safari" }
        check(c.action(for: f.id, mode: .presentation, profile: safari) == .presentation(.next))
        check(c.action(for: f.id, mode: .gestures, profile: safari) == .key(.init(.rightBracket, .command)))
        check(c.action(for: f.id, mode: .gestures, profile: nil) == f.action)
    }
    @Test func profileExportImport() throws {
        let p = c.profiles.first { $0.name == "Safari" }!, d = try ProfileDocument(profile: p, gestures: c.gestures).encoded(), other = WristDeckConfiguration.makeDefault()
        let i = try ProfileDocument.importProfile(d, gestures: other.gestures, validator: other.validator)
        check(i.id != p.id && i.gestureActions.count == 2); check(i.gestureActions[other.gestures.first { $0.kind == .flickLeft }!.id] == .key(.init(.leftBracket, .command)))
        #expect(throws: ProfileDocument.ImportError.unreadable) { try ProfileDocument.importProfile(Data("[]".utf8), gestures: [], validator: other.validator) }
        var bad = p; bad.shortcuts = [.init("x", "x", .openURL("file:///etc/passwd"))]
        #expect(throws: ProfileDocument.ImportError.self) { try ProfileDocument.importProfile(ProfileDocument(profile: bad, gestures: []).encoded(), gestures: [], validator: other.validator) }
    }
    @Test func validation() throws {
        let v = c.validator
        #expect(throws: ActionValidationError.invalidURL) { try v.validate(.openURL("javascript:alert(1)")) }
        #expect(throws: ActionValidationError.missingFile) { try v.validate(.openPath("/no/such/file")) }
        #expect(throws: ActionValidationError.unknownProfile) { try v.validate(.switchProfile(UUID())) }
        #expect(throws: ActionValidationError.nestedSequence) { try v.validate(ActionSequence(name: "x", steps: [.init(action: .runSequence(c.sequences[0].id))])) }
        #expect(throws: ActionValidationError.tooManySteps) { try v.validate(ActionSequence(name: "x", steps: (0..<21).map { _ in .init(action: .recenter) })) }
        #expect(throws: ActionValidationError.badDuration) { try v.validate(ActionSequence(name: "x", steps: [.init(action: .recenter, delay: 99)])) }
        for s in c.sequences { try v.validate(s) }
        for p in c.profiles { for a in p.shortcuts.map(\.action) + p.gestureActions.values { try v.validate(a) } }
    }
    @Test func destructiveKeysNeedConfirmation() { check(WDAction.key(.init(.w, .command)).isSensitive && WDAction.key(.init(.q, .command)).isSensitive && !WDAction.key(.init(.t, .command)).isSensitive) }
    @Test func keyCodesMatchCarbon() { check(KeyCombo.Key.return.rawValue == 36 && KeyCombo.Key.tab.rawValue == 48 && KeyCombo.Key.space.rawValue == 49 && KeyCombo.Key.delete.rawValue == 51 && KeyCombo.Key.p.rawValue == 35 && KeyCombo.Key.leftBracket.rawValue == 33 && KeyCombo.Key.grave.rawValue == 50 && KeyCombo.Key.f5.rawValue == 96 && KeyCombo.Key.home.rawValue == 115 && KeyCombo.Key.left.rawValue == 123 && KeyCombo.Key.up.rawValue == 126 && KeyCombo.Key.f3.rawValue == 99 && KeyCombo.Key.f4.rawValue == 118 && KeyCombo.Key.m.rawValue == 46) }
}
