import Carbon.HIToolbox
import AppKit
import Network
import Observation
import ServiceManagement
import SwiftUI
import WristDeckCore

struct ConnectedDevice: Identifiable, Equatable {
    var id: UUID
    var info: PeerInfo
    var latency: Double? = nil
    var status: DeviceStatus? = nil
    var connectedAt = Date()
    var viaPhone: UUID? = nil
    var lastHeard = Date()
}
struct PairingRequest: Equatable { var link: UUID, code: String, peer: PeerInfo, confirmedHere = false, accepted = false }
struct PendingConfirmation: Equatable { var id = UUID(); var action: WDAction; var title: String; var gesture: UUID? }
struct OverlayMessage: Equatable { var id = UUID(); var symbol: String; var title: String; var detail = ""; var tint = Color.accentColor }

@MainActor @Observable final class AppModel {
    static let shared = AppModel()
    // Persistent
    var config: WristDeckConfiguration { didSet { if config != oldValue { configChanged(from: oldValue) } } }
    private(set) var configNotice: String?
    // Live state
    private(set) var mode = ControlMode.off
    private(set) var isPaused = false
    private(set) var isTrusted = InputInjector.isTrusted
    private(set) var devices: [ConnectedDevice] = []
    private(set) var listener = LinkListener.State.stopped
    private(set) var pairing: PairingRequest?
    /// Input was paused or stopped here, so a remote device can't resume it.
    private(set) var resumeHereOnly = false
    /// The Mac is locked, asleep or showing another user, so nothing may reach it.
    private(set) var macUnavailable = false
    private(set) var pairingOpenUntil: Date?
    private(set) var pairingMessage: String?
    private(set) var headphones = HeadphoneMotion.State()
    private(set) var recentGestures: [GestureEvent] = []
    private(set) var frontmost: (id: String, name: String)?
    private(set) var pending: PendingConfirmation?
    private(set) var overlay: OverlayMessage?
    private(set) var runningSequence: (id: UUID, step: Int)?
    private(set) var calibrating: InputSource?
    private(set) var calibrationMessage: String?
    private(set) var track: TrackInfo?
    private(set) var volume = SystemVolume.level
    private(set) var hotKeyWorks = true
    private(set) var simulating: InputSource?
    private(set) var suspended: Set<InputSource> = []
    var profileOverride: UUID? { didSet { profileChanged() } }
    private(set) var isTesting = false
    private(set) var testEvents: [GestureEvent] = []
    var timer = TimerState(elapsed: 0, duration: 1200, isRunning: false)
    /// Views that need motion even when no mode is active, such as Motion Lab.
    private(set) var motionViewers = 0

    @ObservationIgnored let hub = InputHub()
    @ObservationIgnored let log: ActivityLog
    @ObservationIgnored let windows = WindowController()
    @ObservationIgnored let media = MediaController()
    @ObservationIgnored let headphoneMotion = HeadphoneMotion()
    @ObservationIgnored var openWindow: (String) -> Void = { _ in }
    @ObservationIgnored var demo = DemoController()
    @ObservationIgnored private let hotKey = HotKey()
    @ObservationIgnored private let store: ConfigurationStore
    @ObservationIgnored private let secrets = KeychainSecretStore()
    @ObservationIgnored private let gate = PairingGate()
    @ObservationIgnored private var links: [UUID: PeerLink] = [:]
    @ObservationIgnored private var linkPeer: [UUID: UUID] = [:]
    @ObservationIgnored private var server: LinkListener!
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var sequenceTask: Task<Void, Never>?
    @ObservationIgnored private var pendingTask: Task<Void, Never>?
    @ObservationIgnored private var overlayTask: Task<Void, Never>?
    @ObservationIgnored private var simulationTask: Task<Void, Never>?
    @ObservationIgnored private var lastHost: HostState?
    @ObservationIgnored private var screensAsleep = false
    @ObservationIgnored private var sessionInactive = false
    @ObservationIgnored private var lastRefusal = Date.distantPast
    @ObservationIgnored private var crownBuffer = 0.0
    @ObservationIgnored private var tickCount = 0
    @ObservationIgnored private var announced: Set<Int> = []
    @ObservationIgnored private var activeProfileID: UUID?
    @ObservationIgnored private var appHistory: [String] = []

    let hostID: UUID
    var hostInfo: PeerInfo { PeerInfo(id: hostID, name: Host.current().localizedName ?? "Mac", kind: .mac, model: "Mac", system: ProcessInfo.processInfo.operatingSystemVersionString, capabilities: []) }

    private init() {
        let folder = URL.applicationSupportDirectory.appending(path: "dev.krtx.wristdeck.mac")
        store = ConfigurationStore(url: folder.appending(path: "configuration.json"))
        log = ActivityLog(folder: folder)
        let (c, outcome) = store.load(); config = c
        if let s = UserDefaults.standard.string(forKey: "hostID"), let id = UUID(uuidString: s) { hostID = id } else { hostID = UUID(); UserDefaults.standard.set(hostID.uuidString, forKey: "hostID") }
        if case .recovered(let b) = outcome { configNotice = "Your settings file was damaged, so WristDeck started with defaults. The old file was kept as \(b.lastPathComponent)." }
        log.writesFile = c.preferences.diagnosticLogging
        timer.duration = Double(c.preferences.presentationMinutes) * 60
        start()
    }

    // MARK: Start-up

    private func start() {
        hub.onEvent = { [weak self] e in DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(e) } } }
        hub.configure(config)
        hotKey.action = { [weak self] in MainActor.assumeIsolated { self?.emergencyStop() } }
        hotKeyWorks = hotKey.register(config.preferences.emergencyStop)
        headphoneMotion.onState = { [weak self] s in MainActor.assumeIsolated { self?.headphonesChanged(s) } }
        let hub = hub; headphoneMotion.onBatch = { hub.motion($0, from: InputHub.localID) }
        headphones = headphoneMotion.state
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.activated(a) }
        }
        for (n, f) in [(NSWorkspace.screensDidSleepNotification, { (m: AppModel) in m.screensAsleep = true }), (NSWorkspace.screensDidWakeNotification, { $0.screensAsleep = false }),
                       (NSWorkspace.sessionDidResignActiveNotification, { $0.sessionInactive = true }), (NSWorkspace.sessionDidBecomeActiveNotification, { $0.sessionInactive = false })] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { f(self); self.checkAvailability() } } }
        }
        activated(NSWorkspace.shared.frontmostApplication)
        server = LinkListener(onState: { [weak self] s in DispatchQueue.main.async { MainActor.assumeIsolated { self?.listener = s; if case .failed(let m) = s { self?.log.add(.failure, "Device discovery problem", m) } } } },
                              onConnection: { [weak self] c in DispatchQueue.main.async { MainActor.assumeIsolated { self?.accept(c) } } })
        startListening()
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }
    /// The lock screen belongs to loginwindow. While it is in front, or the displays sleep, or another user is active, input is refused.
    private func checkAvailability() {
        let u = screensAsleep || sessionInactive || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.loginwindow"
        guard u != macUnavailable else { return }
        macUnavailable = u; hub.injector.isBlocked = u
        if u { cancelSequence(); cancelPending(); closePairing() }
        log.add(.safety, u ? "Mac locked or asleep. Input blocked" : "Mac available again")
    }
    func startListening() { server.start(serviceName: hostInfo.name, hostID: hostID) }

    private func tick() {
        tickCount += 1; if tickCount % 2 == 0 { checkAvailability() }
        if timer.isRunning { timer.elapsed += 0.25; announceTime() }
        if tickCount % 4 == 0 {
            if isTrusted != InputInjector.isTrusted { isTrusted.toggle(); log.add(.safety, isTrusted ? "Accessibility allowed" : "Accessibility turned off") }
            let v = SystemVolume.level; if v != volume { volume = v }
            if let p = pairingOpenUntil, p < Date() { closePairing() }
            for d in devices where d.viaPhone != nil {
                if Date().timeIntervalSince(d.lastHeard) > 5 { removeDevice(d.id, why: "The Watch app closed or went out of range.") }
                else { sendToWatch(.ping(ProcessInfo.processInfo.systemUptime), phone: d.viaPhone!) }
            }
            updateHeadphones()
        }
        if tickCount % 12 == 0, config.preferences.mediaApp != "system", mode == .media || !devices.isEmpty {
            let app = config.preferences.mediaApp
            Task { let t = await media.track(app); if t != track { track = t } }
        }
        broadcast()
    }

    // MARK: Configuration

    private func configChanged(from old: WristDeckConfiguration) {
        hub.configure(config)
        if old.preferences.emergencyStop != config.preferences.emergencyStop { hotKeyWorks = hotKey.register(config.preferences.emergencyStop) }
        if old.preferences.presentationMinutes != config.preferences.presentationMinutes { timer.duration = Double(config.preferences.presentationMinutes) * 60; announced = [] }
        if old.preferences.mediaApp != config.preferences.mediaApp { track = nil }
        log.writesFile = config.preferences.diagnosticLogging
        if old.profiles != config.profiles || old.preferences.automaticProfiles != config.preferences.automaticProfiles { profileChanged() }
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { save() } }
    }
    func save() { do { try store.save(config) } catch { log.add(.failure, "Settings couldn’t be saved", error.localizedDescription) } }
    func resetSettings() {
        let trusted = config.trustedDevices; var c = WristDeckConfiguration.makeDefault(); c.trustedDevices = trusted; c.preferences.onboardingComplete = true
        emergencyStop(quiet: true); profileOverride = nil; config = c; setPaused(false); log.add(.safety, "Settings reset")
    }
    func dismissNotice() { configNotice = nil }

    // MARK: Profiles

    var activeProfile: AppProfile? {
        ProfileSelector(profiles: config.profiles, automatic: config.preferences.automaticProfiles, override: profileOverride, fallback: config.generalProfileID).select(frontmost: frontmost?.id)
    }
    private func activated(_ a: NSRunningApplication?) {
        guard let a, a.activationPolicy == .regular, let id = a.bundleIdentifier else { return }
        frontmost = (id, a.localizedName ?? id)
        appHistory.removeAll { $0 == id }; appHistory.append(id); if appHistory.count > 12 { appHistory.removeFirst() }
        profileChanged()
    }
    private func profileChanged() {
        guard let p = activeProfile, p.id != activeProfileID else { return }
        let first = activeProfileID == nil; activeProfileID = p.id
        guard !first else { return }
        log.add(.profile, p.name, frontmost?.name ?? ""); if mode != .off { show(p.symbol, p.name, "Profile") }
    }

    // MARK: Modes and safety

    func setMode(_ m: ControlMode, remote: Bool = false) {
        if remote, m != .off, isPaused, resumeHereOnly { refuseResume(); return }
        if m != .off, isPaused { setPaused(false) }
        guard m != mode else { return }
        cancelPending(); mode = m; hub.setMode(m, config: config)
        log.add(.safety, "\(m.title) mode"); show(m.symbol, m == .off ? "Motion control off" : m.title)
        if m == .airMouse, !isTrusted { show("lock", "Accessibility needed", "Allow WristDeck in System Settings", .orange) }
        broadcast()
    }
    private func refuseResume() { show("lock", "Stopped at the Mac", "Resume here to continue", .orange); haptic(.warning) }
    func setPaused(_ p: Bool, remote: Bool = false) {
        if remote, !p, isPaused, resumeHereOnly { refuseResume(); return }
        if p, !remote { resumeHereOnly = true }; if !p { resumeHereOnly = false }
        guard p != isPaused else { return }
        isPaused = p; hub.setPaused(p); if p { cancelSequence(); cancelPending() }
        log.add(.safety, p ? "Input paused" : "Input resumed"); show(p ? "pause.circle" : "play.circle", p ? "Input paused" : "Input resumed", "", p ? .orange : .green); broadcast()
    }
    func emergencyStop(quiet: Bool = false, remote: Bool = false) {
        if !remote { resumeHereOnly = true }
        hub.emergencyStop(); mode = .off; isPaused = true; cancelSequence(); cancelPending(); stopSimulation()
        if !quiet { log.add(.safety, "Emergency stop"); show("hand.raised.fill", "Everything stopped", "Resume from the menu bar", .red); haptic(.stop) }
        broadcast()
    }
    func recenter() { hub.recenter(moveCursor: mode == .airMouse); log.add(.calibration, "Recentered"); show("scope", "Recentered") }

    // MARK: Hub events

    private func handle(_ e: InputHub.Event) {
        switch e {
        case .effect(.gesture(let g)): recognised(g)
        case .effect(.combination(let c)): if !isTesting { perform(c.action, from: "Combination") }
        case .effect(.suspended(let s, let r)):
            suspended.insert(s); if mode == .airMouse, s == config.preferences.cursorSource { show("wifi.exclamationmark", "Cursor paused", r == .disconnected ? "\(s.title) disconnected" : "No motion from \(s.title)", .orange) }
        case .effect(.resumed(let s)): suspended.remove(s)
        case .calibrated(let s, let r):
            calibrating = nil
            switch r {
            case .success(let c): config.calibrations[s] = c; calibrationMessage = "Calibrated. Neutral position saved."; log.add(.calibration, "\(s.title) calibrated"); show("checkmark.circle", "Calibration complete", s.title, .green); haptic(.success)
            case .failure(.movedTooMuch): calibrationMessage = "That moved too much. Rest your arm and try again."; haptic(.warning)
            case .failure(.notEnoughSamples): calibrationMessage = "No motion arrived from \(s.title). Check that it’s connected and its app is open."; haptic(.warning)
            }
        default: break
        }
    }
    private func recognised(_ g: GestureEvent) {
        recentGestures.insert(g, at: 0); if recentGestures.count > 20 { recentGestures.removeLast() }
        let name = config.gestures.first { $0.id == g.gestureID }?.name ?? g.kind.title
        if isTesting { testEvents.insert(g, at: 0); if testEvents.count > 12 { testEvents.removeLast() }; haptic(.tick); return }
        // While something waits for confirmation, a nod confirms, a shake cancels, and repeating the gesture confirms.
        if let p = pending, !g.isSimulated {
            if g.kind == .nod || g.gestureID == p.gesture { confirmPending(true); return }
            if g.kind == .shake { confirmPending(false); return }
        }
        let action = config.action(for: g.gestureID, mode: mode, profile: activeProfile)
        log.add(.gesture, name, "\(Int(g.confidence * 100))% confidence", device: g.source.title, simulated: g.isSimulated)
        if g.isSimulated { show(g.kind.symbol, name, "Simulated. No action was run."); return }
        guard action != .none else { return }
        show(g.kind.symbol, name, action.title); haptic(.tick); perform(action, from: name, gesture: g.gestureID)
    }

    // MARK: Actions

    func title(of a: WDAction) -> String {
        switch a {
        case .switchProfile(let id): "Switch to \(config.profiles.first { $0.id == id }?.name ?? "missing profile")"
        case .runSequence(let id): "Run \(config.sequences.first { $0.id == id }?.name ?? "missing sequence")"
        default: a.title
        }
    }
    /// Entry point for gestures, shortcuts and combinations. Sensitive actions wait for a second confirmation.
    func perform(_ a: WDAction, from origin: String, gesture: UUID? = nil) {
        guard a != .none else { return }
        guard !macUnavailable, !isPaused || a == .pauseInput else { return }
        if a.isSensitive {
            pending = PendingConfirmation(action: a, title: title(of: a), gesture: gesture); haptic(.warning)
            show("questionmark.circle", "Confirm \(title(of: a))", "Nod, repeat the gesture, or tap Confirm", .orange, seconds: 5)
            pendingTask?.cancel(); pendingTask = Task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { cancelPending() } }
            broadcast(); return
        }
        run(a, from: origin)
    }
    func confirmPending(_ yes: Bool) {
        guard let p = pending else { return }
        cancelPending(); if yes { run(p.action, from: "Confirmed") } else { show("xmark.circle", "Cancelled", p.title) }
    }
    private func cancelPending() { pendingTask?.cancel(); if pending != nil { pending = nil; broadcast() } }

    private func run(_ a: WDAction, from origin: String) {
        Task {
            do { try await execute(a); log.add(.action, title(of: a), origin) }
            catch { log.add(.failure, title(of: a), error.localizedDescription); show("exclamationmark.triangle", title(of: a), error.localizedDescription, .orange); haptic(.warning) }
        }
    }
    func execute(_ a: WDAction) async throws {
        guard !macUnavailable else { throw ActionFailure("The Mac is locked or asleep.") }
        try config.validator.validate(a)
        if a.needsAccessibility, !isTrusted { throw ActionFailure("Allow WristDeck in System Settings > Privacy & Security > Accessibility.") }
        switch a {
        case .none: break
        case .pointer(let p):
            switch p {
            case .leftClick: hub.injector.click(.left); case .rightClick: hub.injector.click(.right); case .doubleClick: hub.injector.click(.left, count: 2)
            case .toggleDrag: hub.toggleDrag(); case .release: hub.injector.releaseEverything()
            case .scrollUp: hub.injector.scroll(dx: 0, dy: 240); case .scrollDown: hub.injector.scroll(dx: 0, dy: -240)
            case .scrollLeft: hub.injector.scroll(dx: 240, dy: 0); case .scrollRight: hub.injector.scroll(dx: -240, dy: 0)
            }
        case .key(let k): hub.injector.key(k)
        case .text(let t): hub.injector.type(t)
        case .launchApp(let id, let n): try await open(app: id, name: n)
        case .openURL(let s): guard let u = URL(string: s), NSWorkspace.shared.open(u) else { throw ActionFailure("No app can open this address.") }
        case .openPath(let p): guard NSWorkspace.shared.open(URL(filePath: p)) else { throw ActionFailure("No app can open this item.") }
        case .window(let w): try windows.perform(w)
        case .media(let m): try await media.perform(m, app: config.preferences.mediaApp); volume = SystemVolume.level
        case .system(let s): try await system(s)
        case .presentation(let p): try await present(p)
        case .switchProfile(let id): profileOverride = id
        case .setMode(let m): setMode(m)
        case .runSequence(let id): if let s = config.sequences.first(where: { $0.id == id }) { runSequence(s) }
        case .recenter: recenter()
        case .toggleClutch: hub.setClutched(!hub.snapshot().isClutched)
        case .pauseInput: setPaused(true, remote: true)
        case .temporaryCursor(let s, let t): hub.enableTemporarily(s, seconds: t)
        }
    }
    private func open(app id: String, name: String) async throws {
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw ActionFailure("\(name) isn’t installed.") }
        let c = NSWorkspace.OpenConfiguration(); c.activates = true; _ = try await NSWorkspace.shared.openApplication(at: u, configuration: c)
    }
    private func system(_ s: SystemAction) async throws {
        func openPath(_ p: String) throws { guard NSWorkspace.shared.open(URL(filePath: p)) else { throw ActionFailure("This isn’t available on this version of macOS.") } }
        switch s {
        case .spotlight: hub.injector.key(.init(.space, .command))
        case .missionControl: try openPath("/System/Applications/Mission Control.app")
        case .screenshotTool: try openPath("/System/Applications/Utilities/Screenshot.app")
        case .systemSettings: try openPath("/System/Applications/System Settings.app")
        case .nextApp:
            guard let id = appHistory.dropLast().last(where: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }) else { throw ActionFailure("There’s no earlier app to switch to.") }
            try await open(app: id, name: id)
        }
    }
    private static let keynote = ["com.apple.iWork.Keynote", "com.apple.Keynote"], powerPoint = "com.microsoft.Powerpoint"
    var presentationTarget: String {
        guard let f = frontmost else { return "No app" }
        return f.id == Bundle.main.bundleIdentifier ? (demo.isOpen ? "Demo presentation" : "WristDeck") : f.name
    }
    private func present(_ p: PresentationAction) async throws {
        let id = frontmost?.id ?? ""
        switch p {
        case .next: hub.injector.key(.init(.right))
        case .previous: hub.injector.key(.init(.left))
        case .start:
            if Self.keynote.contains(id) { hub.injector.key(.init(.p, [.command, .option])) }
            else if id == Self.powerPoint { hub.injector.key(.init(.return, [.command, .shift])) }
            else { openWindow("demo"); demo.restart() }
            if !timer.isRunning { timer.elapsed = 0; announced = []; timer.isRunning = true }
        case .end: hub.injector.key(.init(.escape)); timer.isRunning = false
        }
    }
    // MARK: Sequences

    func runSequence(_ s: ActionSequence) {
        cancelSequence()
        do { try config.validator.validate(s) } catch { log.add(.failure, s.name, error.localizedDescription); show("exclamationmark.triangle", s.name, error.localizedDescription, .orange); return }
        sequenceTask = Task {
            for (i, step) in s.steps.enumerated() {
                runningSequence = (s.id, i)
                try? await Task.sleep(for: .seconds(step.delay))
                if Task.isCancelled || isPaused || macUnavailable { break }
                if step.action.isSensitive { pending = .init(action: step.action, title: title(of: step.action), gesture: nil); show("questionmark.circle", "Confirm \(title(of: step.action))", "The sequence stops here", .orange); break }
                do { try await execute(step.action); log.add(.action, title(of: step.action), s.name) }
                catch { log.add(.failure, "\(s.name), step \(i + 1)", error.localizedDescription); show("exclamationmark.triangle", "\(s.name) stopped", error.localizedDescription, .orange); break }
            }
            if !Task.isCancelled { runningSequence = nil }
        }
    }
    func cancelSequence() { sequenceTask?.cancel(); sequenceTask = nil; runningSequence = nil }

    // MARK: Timer

    func resetTimer() { timer.elapsed = 0; timer.isRunning = false; announced = [] }
    private func announceTime() {
        guard config.preferences.presentationHaptics else { return }
        let left = timer.duration - timer.elapsed
        for (mark, cue) in [(300, HapticCue.tick), (60, .warning), (0, .stop)] where timer.duration > Double(mark) && left <= Double(mark) && !announced.contains(mark) {
            announced.insert(mark); haptic(cue); show("timer", mark == 0 ? "Time’s up" : mark == 60 ? "1 minute left" : "5 minutes left")
        }
    }

    // MARK: Overlay

    func show(_ symbol: String, _ title: String, _ detail: String = "", _ tint: Color = .accentColor, seconds: Double = 1.6) {
        guard config.preferences.overlayEnabled else { return }
        overlay = OverlayMessage(symbol: symbol, title: title, detail: detail, tint: tint); overlayTask?.cancel()
        overlayTask = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { overlay = nil } }
    }

    // MARK: Gesture testing, calibration, simulation

    func setTesting(_ t: Bool) { guard t != isTesting else { return }; isTesting = t; testEvents = []; hub.setTesting(t, config: config) }
    func calibrate(_ s: InputSource) { calibrationMessage = nil; calibrating = s; hub.calibrate(s); broadcast() }
    func viewingMotion(_ on: Bool) { motionViewers = max(0, motionViewers + (on ? 1 : -1)); updateHeadphones(); broadcast() }

    /// Feeds clearly labelled synthetic motion through the real pipeline. It never moves the cursor or runs actions.
    func startSimulation(_ s: InputSource) {
        stopSimulation(); simulating = s; log.add(.calibration, "Simulation started", s.title, simulated: true)
        let hub = hub
        simulationTask = Task.detached {
            let mount: Mount = s == .watch ? .plusX : .plusY; var seq: UInt64 = 0
            while !Task.isCancelled {
                var m = SyntheticMotion(mount: mount, start: ProcessInfo.processInfo.systemUptime)
                m.move(pitch: 12, yaw: 18, over: 1); m.move(pitch: -20, roll: 15, yaw: -30, over: 1.2); m.move(pitch: 8, roll: -15, yaw: 12, over: 1); m.hold(0.6)
                if s == .headphones { m.move(pitch: -18, over: 0.3); m.move(pitch: 18, over: 0.3) } else { m.move(yaw: -35, over: 0.22); m.move(yaw: 35, over: 0.4) }
                m.hold(1); m.move(roll: s == .headphones ? 25 : 60, over: 0.26); m.hold(s == .headphones ? 0.6 : 0.02); m.move(roll: s == .headphones ? -25 : -60, over: 0.4); m.hold(1)
                for x in m.samples {
                    if Task.isCancelled { break }
                    hub.motion(.init(source: s, mount: mount, isSimulated: true, sequence: seq, sentAt: x.timestamp, samples: [x]), from: InputHub.simulatorID); seq += 1
                    try? await Task.sleep(for: .seconds(max(0, x.timestamp - ProcessInfo.processInfo.systemUptime)))
                }
            }
            hub.disconnected(InputHub.simulatorID)
        }
    }
    func stopSimulation() { guard simulating != nil else { return }; simulationTask?.cancel(); simulationTask = nil; simulating = nil }

    // MARK: AirPods

    private func updateHeadphones() {
        let want = headphones.isSupported && headphones.isAuthorised != false && config.preferences.onboardingComplete && wants(.headphones) && simulating != .headphones
        if want, !headphones.isRunning { headphoneMotion.start() } else if !want, headphones.isRunning { headphoneMotion.stop() }
    }
    func startHeadphones() { headphoneMotion.start() }
    private func headphonesChanged(_ s: HeadphoneMotion.State) {
        let was = headphones; headphones = s
        if s.isConnected != was.isConnected { log.add(.connection, s.isConnected ? "AirPods connected" : "AirPods disconnected"); show("airpodspro", s.isConnected ? "AirPods connected" : "AirPods disconnected"); if !s.isConnected { hub.disconnected(InputHub.localID) } }
    }
    private func wants(_ s: InputSource) -> Bool {
        if motionViewers > 0 || calibrating == s || isTesting { return true }
        guard !isPaused, mode != .off, config.preferences.allowedSources.contains(s) else { return false }
        return (mode == .airMouse && s == config.preferences.cursorSource) || pending != nil && s == .headphones
            || config.gestures.contains { $0.source == s && $0.isEnabled && $0.modes.contains(mode) && config.action(for: $0.id, mode: mode, profile: activeProfile) != .none }
    }

    // MARK: Connections

    /// Read by link queues when a device asks to pair.
    final class PairingGate: @unchecked Sendable { private let l = NSLock(); private var o = false; var isOpen: Bool { get { l.withLock { o } } set { l.withLock { o = newValue } } } }

    func openPairing() { pairingMessage = nil; gate.isOpen = true; pairingOpenUntil = Date().addingTimeInterval(LinkConstants.pairingWindow) }
    func closePairing() { gate.isOpen = false; pairingOpenUntil = nil; if let p = pairing { links[p.link]?.confirmPairing(false); pairing = nil } }
    /// The person types the code their iPhone shows. One wrong code ends the attempt, so it can't be guessed.
    func submitCode(_ typed: String) {
        guard let p = pairing, !p.confirmedHere else { return }
        guard typed.filter(\.isWholeNumber) == p.code else {
            log.add(.failure, "Pairing refused", "The code didn’t match"); closePairing(); pairingMessage = "That code didn’t match, so pairing was cancelled. If you typed it correctly, another device may be interfering. Try again on a network you trust."; return
        }
        links[p.link]?.confirmPairing(true); pairing?.confirmedHere = true
    }
    func cancelPairing() { closePairing(); pairingMessage = "Pairing was cancelled." }

    private func accept(_ c: NWConnection) {
        // Strangers can't use up the connections that trusted devices need: the oldest unproven one makes way.
        let strangers = linkOrder.filter { links[$0] != nil && linkPeer[$0] == nil && pairing?.link != $0 }
        if strangers.count >= LinkConstants.maximumUnauthenticated, let oldest = strangers.first { links[oldest]?.close() }
        guard !macUnavailable, links.count < 24 else { c.cancel(); return }
        let secrets = secrets, gate = gate, hub = hub, box = LinkBox()
        let now = Date(), allowed = config.trustedDevices.filter { !$0.isExpired(at: now) }.map(\.id)
        let link = PeerLink(connection: c, role: .server(info: hostInfo, pairingOpen: { gate.isOpen }, paired: { allowed.compactMap { id in secrets.secret(for: id).map { PairedKey(id: id, secret: $0) } } })) { [weak self] e in
            // Movement skips the main thread. Everything else is handled there, in order.
            switch e {
            case .message(.motion(let b)): if let p = box.peer, box.cursor, !b.isSimulated { hub.motion(b, from: p) }; return
            case .message(.relayed(.motion(let b))): if let w = box.watch, box.cursor, !b.isSimulated { hub.motion(b, from: w) }; return
            case .message(.pointer(let x, let y)): if let p = box.peer, box.cursor { hub.pointer(dx: x, dy: y, from: p) }; return
            case .message(.scroll(let x, let y)): if let p = box.peer, box.cursor { hub.scroll(dx: x, dy: y, from: p) }; return
            case .message(.button(let b, let d, let n)): if let p = box.peer, box.cursor { hub.button(b, down: d, clicks: n, from: p) }; return
            case .message(.relayed(.button(let b, let d, let n))): if let w = box.watch, box.cursor { hub.button(b, down: d, clicks: n, from: w) }; return
            case .message(.relayed(.scroll(let x, let y))): if let w = box.watch, box.cursor { hub.scroll(dx: x, dy: y, from: w) }; return
            case .message(.relayed(.pointer(let x, let y))): if let w = box.watch, box.cursor { hub.pointer(dx: x, dy: y, from: w) }; return
            case .message(.emergencyStop), .message(.relayed(.emergencyStop)): hub.emergencyStop()
            case .message(.relayed(.relayed)): return
            case .message(.relayed(.status(let s))) where !box.claims(s.info.id): return // A Watch can't pose as another device.
            case .message(.relayed(.status(let s))): if box.watch == nil { box.watch = s.info.id }; hub.noteHeard(s.info.id)
            case .message(.relayed): if let w = box.watch { hub.noteHeard(w) }
            case .ready(let p, _, _): box.peer = p
            case .latency: if let p = box.peer { hub.noteHeard(p) }
            case .ended: if let p = box.peer { hub.disconnected(p) }; if let w = box.watch { hub.disconnected(w) }
            default: break
            }
            if case .message(let m) = e, m != .emergencyStop, m != .relayed(.emergencyStop), !box.withinLimit() { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.link(box.id, e) } }
        }
        box.reserved = Set(allowed + [hostID, InputHub.localID, InputHub.simulatorID])
        linkOrder.removeAll { links[$0] == nil }; linkOrder.append(link.id)
        box.id = link.id; links[link.id] = link; boxes[link.id] = box; link.start()
    }
    @ObservationIgnored private var boxes: [UUID: LinkBox] = [:]
    @ObservationIgnored private var linkOrder: [UUID] = []
    /// Per-connection facts that the link's own queue needs.
    final class LinkBox: @unchecked Sendable {
        private let l = NSLock(); private var _p: UUID?, _w: UUID?, _c = false; var id = UUID(), reserved: Set<UUID> = []
        private var limiter = RateLimiter(rate: 60, burst: 180)
        func withinLimit() -> Bool { l.withLock { limiter.allow(now: ProcessInfo.processInfo.systemUptime) } }
        func claims(_ id: UUID) -> Bool { !reserved.contains(id) && id != peer && (watch == nil || watch == id) }
        var peer: UUID? { get { l.withLock { _p } } set { l.withLock { _p = newValue } } }
        var watch: UUID? { get { l.withLock { _w } } set { l.withLock { _w = newValue } } }
        var cursor: Bool { get { l.withLock { _c } } set { l.withLock { _c = newValue } } }
    }

    private func link(_ id: UUID, _ e: LinkEvent) {
        switch e {
        case .pairingCode(let code, let peer):
            guard pairing == nil, gate.isOpen else { links[id]?.confirmPairing(false); return }
            gate.isOpen = false // One attempt each time pairing is opened.
            pairing = PairingRequest(link: id, code: code, peer: peer); NSApp.activate(); openWindow("main")
        case .peerConfirmed: if pairing?.link == id { pairing?.accepted = true }
        case .ready(let peerID, let peer, let secret):
            if let secret, let peer {
                do { try secrets.save(secret, for: peerID) } catch { pairingMessage = "The Keychain refused to store the pairing. Unlock your login keychain and try again."; links[id]?.close(); pairing = nil; return }
                config.trustedDevices.removeAll { $0.id == peerID }; config.trustedDevices.append(TrustedDevice(id: peerID, name: peer.name, kind: peer.kind, pairedAt: Date())); save()
                pairing = nil; gate.isOpen = false; pairingOpenUntil = nil; pairingMessage = "\(peer.name) is paired."
            }
            guard let i = config.trustedDevices.firstIndex(where: { $0.id == peerID }) else { links[id]?.close(); return }
            config.trustedDevices[i].lastSeen = Date(); let t = config.trustedDevices[i]
            // A reconnect replaces the old connection from the same device.
            for (l, p) in linkPeer where p == peerID && l != id { links[l]?.close(); linkPeer[l] = nil }
            linkPeer[id] = peerID; boxes[id]?.cursor = t.allowsCursor
            devices.removeAll { $0.id == peerID }
            devices.append(ConnectedDevice(id: peerID, info: peer ?? PeerInfo(id: peerID, name: t.name, kind: t.kind, model: "", system: "", capabilities: [])))
            log.add(.connection, "\(t.name) connected", device: t.name); show("iphone", "\(t.name) connected", "", .green); lastHost = nil; broadcast()
        case .latency(let s): update(linkPeer[id]) { $0.latency = $0.latency.map { $0 * 0.7 + s * 1000 * 0.3 } ?? s * 1000; $0.lastHeard = Date() }
        case .message(let m): if let p = linkPeer[id] { receive(m, from: p) }
        case .ended(let r):
            links[id] = nil; boxes[id] = nil
            if pairing?.link == id { pairing = nil; gate.isOpen = false; pairingOpenUntil = nil; pairingMessage = r.message }
            if case .handshake(let h) = r, h != .declined, Date().timeIntervalSince(lastRefusal) > 10 { lastRefusal = Date(); log.add(.failure, "Connection refused", r.message) }
            if let p = linkPeer.removeValue(forKey: id) {
                removeDevice(p, why: r == .requested ? "" : r.message)
                for w in devices where w.viaPhone == p { removeDevice(w.id, why: "iPhone disconnected") }
            }
        }
    }
    private func update(_ id: UUID?, _ f: (inout ConnectedDevice) -> Void) { if let i = devices.firstIndex(where: { $0.id == id }) { f(&devices[i]) } }
    private func removeDevice(_ id: UUID, why: String) {
        guard let d = devices.first(where: { $0.id == id }) else { return }
        hub.disconnected(id); devices.removeAll { $0.id == id }
        log.add(.connection, "\(d.info.name) disconnected", why, device: d.info.name); show(d.info.kind == .watch ? "applewatch.slash" : "iphone.slash", "\(d.info.name) disconnected", why, .orange)
    }
    func disconnect(_ id: UUID) { for (l, p) in linkPeer where p == id { links[l]?.close() } }
    func forget(_ id: UUID) { disconnect(id); secrets.remove(id); config.trustedDevices.removeAll { $0.id == id }; save(); log.add(.connection, "Device forgotten") }
    func setAllowsCursor(_ id: UUID, _ on: Bool) {
        if let i = config.trustedDevices.firstIndex(where: { $0.id == id }) { config.trustedDevices[i].allowsCursor = on }
        for (l, p) in linkPeer where p == id { boxes[l]?.cursor = on }
        if !on { hub.disconnected(id) }
    }
    private func trusted(_ id: UUID) -> TrustedDevice? { config.trustedDevices.first { $0.id == id } }

    private func receive(_ m: LinkMessage, from phone: UUID) {
        if case .relayed(let inner) = m {
            if case .status(var s) = inner, s.info.kind == .watch {
                s.info = s.info.sanitized; guard devices.contains(where: { $0.id == s.info.id && $0.viaPhone == phone }) || !devices.contains(where: { $0.viaPhone == phone || $0.id == s.info.id }) else { return }
                if !devices.contains(where: { $0.id == s.info.id }) { devices.append(ConnectedDevice(id: s.info.id, info: s.info, viaPhone: phone)); log.add(.connection, "\(s.info.name) connected", "Through iPhone"); show("applewatch", "\(s.info.name) connected", "", .green) }
                update(s.info.id) { $0.status = s; $0.info = s.info; $0.lastHeard = Date() }; return
            }
            guard let w = devices.first(where: { $0.viaPhone == phone })?.id else { return }
            update(w) { $0.lastHeard = Date() }
            if case .pong(let t) = inner { let ms = (ProcessInfo.processInfo.systemUptime - t) * 1000; update(w) { $0.latency = $0.latency.map { $0 * 0.7 + ms * 0.3 } ?? ms }; return }
            command(inner, from: phone, name: "Apple Watch"); return
        }
        if case .status(var s) = m { s.info = s.info.sanitized; guard s.info.id == phone else { return }; update(phone) { $0.status = s; $0.info = s.info }; return }
        command(m, from: phone, name: trusted(phone)?.name ?? "iPhone")
    }
    private func command(_ m: LinkMessage, from id: UUID, name: String) {
        guard let t = trusted(id), !macUnavailable else { return }
        switch m {
        case .key(let k): guard t.allowsKeyboard, mayType() else { return }; perform(.key(k), from: name)
        case .text(let s):
            // Typed deliberately on the remote keyboard, so it needs no second confirmation. Contents are never logged.
            guard t.allowsKeyboard, !isPaused, s.count <= 500, mayType() else { return }; hub.injector.type(s)
        case .presentation(let a): guard t.allowsKeyboard, mayType() else { return }; perform(.presentation(a), from: name)
        case .media(let a): perform(.media(a), from: name)
        case .shortcut(let sid): guard t.allowsKeyboard, mayType() else { return }; if let s = activeProfile?.shortcuts.first(where: { $0.id == sid }) { perform(s.action, from: name) }
        case .setMode(let x): setMode(x, remote: true)
        case .setPaused(let p): setPaused(p, remote: true)
        case .setClutched(let c): hub.setClutched(c)
        case .setPrecise(let p): hub.setPrecise(p)
        case .recenter: recenter()
        case .calibrate(let s): calibrate(s)
        case .confirm(let y): confirmPending(y)
        case .timer(let run, let reset): if reset { resetTimer() }; timer.isRunning = run
        case .crown(let d): guard t.allowsCursor else { return }; crown(d, from: name, keys: t.allowsKeyboard)
        case .emergencyStop: emergencyStop(remote: true)
        default: break
        }
    }
    /// macOS turns this on for password fields. Remote typing stays out of them.
    private func mayType() -> Bool {
        guard IsSecureEventInputEnabled() else { return true }
        show("lock", "Typing blocked", "A password field or secure app is active", .orange); return false
    }
    private func crown(_ d: Double, from name: String, keys: Bool) {
        let d = d.clamped(-200...200); guard !isPaused, d.isFinite else { return }
        let f: CrownFunction = mode == .presentation ? .slides : mode == .media ? .volume : activeProfile?.crown ?? .scrollVertical
        switch f {
        case .volume: do { try SystemVolume.adjust(d * 0.01); volume = SystemVolume.level } catch { show("speaker.slash", error.localizedDescription, "", .orange) }
        case .scrollVertical: hub.injector.scroll(dx: 0, dy: -d * 6)
        case .scrollHorizontal: hub.injector.scroll(dx: -d * 6, dy: 0)
        case .cursorSpeed: config.preferences.airMouse.sensitivity = (config.preferences.airMouse.sensitivity + d * 0.01).clamped(0.2...3)
        case .slides, .zoom, .selection:
            crownBuffer += d; guard abs(crownBuffer) >= 12, keys, mayType() else { return }
            let up = crownBuffer > 0; crownBuffer = 0; haptic(.tick)
            switch f { case .slides: perform(.presentation(up ? .next : .previous), from: name); case .zoom: perform(.key(.init(up ? .equal : .minus, .command)), from: name); default: perform(.key(.init(up ? .down : .up)), from: name) }
        }
    }

    // MARK: Sending state

    private func hostState() -> HostState {
        var h = HostState(); let s = hub.snapshot()
        h.macName = hostInfoName; h.mode = mode; h.isPaused = isPaused; h.isClutched = s.isClutched; h.isPrecise = s.isPrecise; h.canControl = isTrusted
        h.cursorSource = config.preferences.cursorSource; h.profileName = activeProfile?.name ?? ""; h.shortcuts = activeProfile?.shortcuts ?? []; h.crown = activeProfile?.crown ?? .scrollVertical
        h.timer = timer; h.timer.elapsed = timer.elapsed.rounded(.down); h.volume = volume.map { ($0 * 100).rounded() / 100 }; h.track = track; h.pendingConfirmation = pending?.title
        h.resumeOnMacOnly = isPaused && resumeHereOnly
        h.haptics = config.preferences.hapticsEnabled; h.touchToSteer = config.preferences.requireTouchToSteer
        h.wantsMotion = Set(InputSource.allCases.filter { wants($0) && !($0 == .headphones && headphones.isConnected && headphones.isRunning) }); h.motionRate = mode == .airMouse || motionViewers > 0 ? 50 : 40
        return h
    }
    @ObservationIgnored private lazy var hostInfoName = hostInfo.name
    func broadcast() {
        guard !linkPeer.isEmpty else { return }
        let h = hostState(); guard h != lastHost else { return }; lastHost = h
        for l in linkPeer.keys { links[l]?.send(.host(h)) }
    }
    private func sendToWatch(_ m: LinkMessage, phone: UUID) { for (l, p) in linkPeer where p == phone { links[l]?.send(.relayed(m)) } }
    private func haptic(_ c: HapticCue) {
        guard config.preferences.hapticsEnabled else { return }
        for l in linkPeer.keys { links[l]?.send(.haptic(c)); links[l]?.send(.relayed(.haptic(c))) }
    }

    func updateVolume() { volume = SystemVolume.level }

    // MARK: Permissions and login

    func requestAccessibility() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
    static func openSettings(_ pane: String) { if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) } }
    var launchesAtLogin: Bool {
        get { access(keyPath: \.launchesAtLogin); return SMAppService.mainApp.status == .enabled }
        set { withMutation(keyPath: \.launchesAtLogin) { do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { log.add(.failure, "Launch at login", error.localizedDescription) } } }
    }
    func exportDiagnostics() throws -> Data {
        let s = hub.snapshot()
        return try log.export(permissions: ["accessibility": isTrusted, "headphoneMotion": headphones.isAuthorised ?? false], statuses: s.status,
                              latency: Dictionary(devices.compactMap { d in d.latency.map { (d.info.kind.rawValue, $0) } }, uniquingKeysWith: max))
    }
    func prepareToQuit() { hub.injector.releaseEverything(); headphoneMotion.stop(); for l in links.values { l.close() }; save() }
}
