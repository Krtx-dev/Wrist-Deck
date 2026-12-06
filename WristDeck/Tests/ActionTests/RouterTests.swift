import Testing
import Foundation
import CoreGraphics

extension Result where Success == Void, Failure == ActionError {
    var actionError: ActionError? { if case .failure(let e) = self { return e }; return nil }
    var succeeded: Bool { actionError == nil }
}

@MainActor
final class MockExecutor: ActionExecuting {
    var operations: [ExecutorOperation] = []
    var nextResult: Result<Void, ActionError> = .success(())
    func perform(_ operation: ExecutorOperation) async -> Result<Void, ActionError> {
        operations.append(operation)
        return nextResult
    }
    var actionNames: [String] {
        operations.compactMap { if case .action(let a) = $0 { return a.name } else { return nil } }
    }
}

@MainActor
final class MockConfirmer: ConfirmationPresenting {
    var answer = true
    var asked: [String] = []
    func confirm(title: String, message: String, confirmTitle: String) async -> Bool {
        asked.append(title)
        return answer
    }
}

@MainActor
struct RouterHarness {
    let clock = ManualClock(Date())
    let profiles = ProfileManager(store: nil)
    let executor = MockExecutor()
    let confirmer = MockConfirmer()
    let router: InputEventRouter
    let box: SettingsBox
    let session = UUID()

    final class SettingsBox { var value = AppSettings() }

    init(configure: (inout AppSettings) -> Void = { _ in }) {
        let box = SettingsBox()
        box.value.airPodsGesturesEnabled = true
        configure(&box.value)
        self.box = box
        router = InputEventRouter(profiles: profiles, executor: executor, confirmer: confirmer, diagnostics: DiagnosticsManager(),
                                  clock: clock, settingsProvider: { box.value })
    }

    private static var seq: UInt64 = 0
    func event(_ payload: InputPayload, source: InputSource = .watch, age: TimeInterval = 0, sequence: UInt64? = nil) -> InputEvent {
        RouterHarness.seq += 1
        return InputEvent(source: source, sessionID: session, sequence: sequence ?? RouterHarness.seq,
                          timestamp: clock.now().addingTimeInterval(-age), payload: payload)
    }
}

@MainActor
@Suite("Action routing")
struct RouterTests {
    @Test("Action Pad buttons resolve against the active profile")
    func button() async {
        let h = RouterHarness()
        let button = h.profiles.activeProfile.buttonPages[0].buttons[0]
        let outcome = await h.router.route(h.event(.button(id: button.id)))
        #expect(outcome == .executed(actionName: button.action.name))
        #expect(h.executor.operations == [.action(button.action)])
    }

    @Test("Unknown buttons are rejected, never executed")
    func unknownButton() async {
        let h = RouterHarness()
        if case .rejected = await h.router.route(h.event(.button(id: UUID()))) {} else { Issue.record("expected rejection") }
        #expect(h.executor.operations.isEmpty)
    }

    @Test("Crown rotation scrolls in scroll mode")
    func crownScroll() async {
        let h = RouterHarness()
        _ = await h.router.route(h.event(.crown(delta: 0.2, velocity: 0)))
        guard case .scrollPixels(_, let dy) = h.executor.operations.first else { Issue.record("expected scroll"); return }
        #expect(dy < 0)
    }

    @Test("Crown in volume mode emits volume steps per direction")
    func crownVolume() async {
        let h = RouterHarness()
        h.profiles.selectManual(DefaultProfiles.mediaID)
        _ = await h.router.route(h.event(.crown(delta: 0.13, velocity: 0)))
        h.clock.advance(0.2)
        _ = await h.router.route(h.event(.crown(delta: -0.13, velocity: 0)))
        #expect(h.executor.actionNames == ["Volume Up", "Volume Down"])
    }

    @Test("Global pause blocks all execution until resumed on the Mac")
    func pause() async {
        let h = RouterHarness()
        let id = h.profiles.activeProfile.buttonPages[0].buttons[0].id
        h.router.pause(reason: "test")
        #expect(await h.router.route(h.event(.button(id: id))) == .rejected(reason: "paused"))
        // The Watch cannot resume remotely.
        if case .rejected = await h.router.route(h.event(.control(.resumeAll))) {} else { Issue.record("remote resume allowed") }
        #expect(h.router.isPaused)
        h.router.resume()
        h.clock.advance(1)
        #expect(await h.router.route(h.event(.button(id: id))).isSuccess)
    }

    @Test("Pause can be triggered from the Watch")
    func pauseFromWatch() async {
        let h = RouterHarness()
        _ = await h.router.route(h.event(.control(.pauseAll)))
        #expect(h.router.isPaused)
    }

    @Test("Duplicate and replayed sequence numbers are rejected")
    func duplicates() async {
        let h = RouterHarness()
        let e = h.event(.click(.left), sequence: 10_000)
        #expect(await h.router.route(e).isSuccess)
        h.clock.advance(1)
        #expect(await h.router.route(e) == .rejected(reason: "duplicate event"))
        #expect(await h.router.route(h.event(.click(.left), sequence: 9_999)) == .rejected(reason: "duplicate event"))
        #expect(h.executor.operations.count == 1)
    }

    @Test("Stale events are rejected instead of executed late")
    func stale() async {
        let h = RouterHarness()
        if case .rejected = await h.router.route(h.event(.crown(delta: 1, velocity: 0), age: 2)) {} else { Issue.record("stale crown executed") }
        if case .rejected = await h.router.route(h.event(.click(.left), age: 5)) {} else { Issue.record("stale click executed") }
        if case .rejected = await h.router.route(h.event(.click(.left), age: -10)) {} else { Issue.record("future click executed") }
        #expect(h.executor.operations.isEmpty)
    }

    @Test("Disabled sources are rejected")
    func disabledSource() async {
        let h = RouterHarness { $0.watchInputEnabled = false; $0.airPodsGesturesEnabled = false }
        if case .rejected = await h.router.route(h.event(.click(.left))) {} else { Issue.record() }
        if case .rejected = await h.router.route(h.event(.headGesture(.nod, confidence: 1), source: .airpods)) {} else { Issue.record() }
        #expect(h.executor.operations.isEmpty)
    }

    @Test("Input is blocked while a restricted app is frontmost")
    func blockedApp() async {
        let h = RouterHarness()
        h.profiles.setFrontmostApp(bundleID: "com.apple.keychainaccess", name: "Keychain Access")
        if case .rejected = await h.router.route(h.event(.click(.left))) {} else { Issue.record() }
        #expect(h.executor.operations.isEmpty)
    }

    @Test("Head gestures map to profile actions and respect the confidence threshold")
    func headGesture() async {
        let h = RouterHarness()
        if case .ignored = await h.router.route(h.event(.headGesture(.nod, confidence: 0.3), source: .airpods)) {} else { Issue.record() }
        #expect(await h.router.route(h.event(.headGesture(.nod, confidence: 0.9), source: .airpods)) == .executed(actionName: "Next Tab"))
        h.clock.advance(2)
        #expect(await h.router.route(h.event(.headGesture(.shake, confidence: 0.9), source: .airpods)) == .executed(actionName: "Previous Tab"))
    }

    @Test("Experimental gestures are disabled in default profiles")
    func experimentalDisabled() async {
        let h = RouterHarness()
        if case .ignored = await h.router.route(h.event(.headGesture(.lookUp, confidence: 1), source: .airpods)) {} else { Issue.record() }
        #expect(h.executor.operations.isEmpty)
    }

    @Test("Training mode recognises gestures without executing them")
    func trainingMode() async {
        let h = RouterHarness { $0.trainingMode = true }
        #expect(await h.router.route(h.event(.headGesture(.nod, confidence: 0.9), source: .airpods)) == .dryRun(actionName: "Next Tab"))
        #expect(h.executor.operations.isEmpty)
    }

    @Test("Rapid repeats of the same button are suppressed")
    func repeatGuard() async {
        let h = RouterHarness()
        let id = h.profiles.activeProfile.buttonPages[0].buttons[0].id
        #expect(await h.router.route(h.event(.button(id: id))).isSuccess)
        h.clock.advance(0.05)
        #expect(await h.router.route(h.event(.button(id: id))) == .rejected(reason: "repeated too quickly"))
        h.clock.advance(0.5)
        #expect(await h.router.route(h.event(.button(id: id))).isSuccess)
        #expect(h.executor.operations.count == 2)
    }

    @Test("Sensitive actions require confirmation on the Mac")
    func confirmation() async throws {
        let h = RouterHarness()
        let lock = try #require(h.profiles.activeProfile.buttonPages[1].buttons.first { $0.action.kind == .system(.lockScreen) })
        #expect(await h.router.route(h.event(.button(id: lock.id))) == .awaitingConfirmation(actionName: "Lock Screen"))
        for _ in 0..<50 where h.executor.operations.isEmpty { try await Task.sleep(nanoseconds: 2_000_000) }
        #expect(h.confirmer.asked.count == 1)
        #expect(h.executor.operations == [.action(lock.action)])
    }

    @Test("Declined confirmations do not execute")
    func declined() async throws {
        let h = RouterHarness()
        h.confirmer.answer = false
        let lock = try #require(h.profiles.activeProfile.buttonPages[1].buttons.first { $0.action.kind == .system(.lockScreen) })
        _ = await h.router.route(h.event(.button(id: lock.id)))
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(h.confirmer.asked.count == 1)
        #expect(h.executor.operations.isEmpty)
    }

    @Test("Executor failures (e.g. missing Accessibility) are reported")
    func failures() async {
        let h = RouterHarness()
        h.executor.nextResult = .failure(.accessibilityRequired)
        if case .failed(let reason) = await h.router.route(h.event(.click(.left))) {
            #expect(reason.contains("Accessibility"))
        } else { Issue.record() }
    }

    @Test("Simulator events are resolved but not executed in dry-run mode")
    func simulatorDryRun() async {
        let h = RouterHarness()
        #expect(h.router.simulatorDryRun)
        _ = await h.router.route(h.event(.click(.left), source: .simulator))
        #expect(h.executor.operations.isEmpty)
        h.router.simulatorDryRun = false
        h.clock.advance(1)
        _ = await h.router.route(h.event(.click(.left), source: .simulator))
        #expect(h.executor.operations == [.click(.left)])
    }

    @Test("Pointer movement is scaled by pointer speed")
    func pointer() async {
        let h = RouterHarness { $0.pointerSpeed = 2 }
        _ = await h.router.route(h.event(.pointerMove(dx: 3, dy: -4)))
        #expect(h.executor.operations == [.pointer(dx: 6, dy: -8)])
    }
}

@MainActor
@Suite("Executor")
struct ExecutorTests {
    final class RecordingPoster: EventPosting {
        var keys: [KeyShortcut] = []
        var scrolls: [(Int32, Int32)] = []
        var media: [MediaKey] = []
        var moves: [(Double, Double)] = []
        func postKey(_ shortcut: KeyShortcut) { keys.append(shortcut) }
        func postScroll(dx: Int32, dy: Int32, unit: CGScrollEventUnit) { scrolls.append((dx, dy)) }
        func moveCursor(dx: Double, dy: Double) { moves.append((dx, dy)) }
        func setCursor(to point: CGPoint) {}
        func click(_ button: MouseButtonKind) {}
        func postMediaKey(_ key: MediaKey) { media.append(key) }
        var cursorLocation: CGPoint { .zero }
    }

    @Test("Without Accessibility permission, event-posting actions fail with guidance")
    func requiresAccessibility() async {
        let poster = RecordingPoster()
        let ex = ShortcutExecutor(poster: poster, apps: AppLauncher(), isAccessibilityTrusted: { false }, scriptLookup: { _ in nil })
        #expect(await ex.perform(.action(ActionLibrary.nextTab)).actionError == .accessibilityRequired)
        #expect(poster.keys.isEmpty)
    }

    @Test("Shortcuts, media keys, macros and repeats post the expected events")
    func posting() async {
        let poster = RecordingPoster()
        let ex = ShortcutExecutor(poster: poster, apps: AppLauncher(), isAccessibilityTrusted: { true }, scriptLookup: { _ in nil })
        _ = await ex.perform(.action(ActionLibrary.nextTab))
        _ = await ex.perform(.action(ActionLibrary.volumeUp))
        _ = await ex.perform(.action(ActionDefinition(name: "x3", symbol: "", kind: .keyRepeat(KeyShortcut(VK.down), count: 3))))
        let macro = ActionDefinition(name: "m", symbol: "", kind: .macro([MacroStep(action: ActionLibrary.newTab.kind), MacroStep(action: ActionLibrary.reload.kind, delayMs: 1)]))
        _ = await ex.perform(.action(macro))
        #expect(poster.keys.first == KeyShortcut(VK.rightBracket, [.command, .shift]))
        #expect(poster.media == [.volumeUp])
        #expect(poster.keys.filter { $0.keyCode == VK.down }.count == 3)
        #expect(poster.keys.suffix(2) == [KeyShortcut(VK.t, [.command]), KeyShortcut(VK.r, [.command])])
    }

    @Test("Scrolling carries fractional pixels between events")
    func fractionalScroll() async {
        let poster = RecordingPoster()
        let ex = ShortcutExecutor(poster: poster, apps: AppLauncher(), isAccessibilityTrusted: { true }, scriptLookup: { _ in nil })
        for _ in 0..<4 { _ = await ex.perform(.scrollPixels(dx: 0, dy: 0.5)) }
        #expect(poster.scrolls.map(\.1).reduce(0, +) == 2)
    }

    @Test("Scripts not in the allowlist cannot run")
    func scriptAllowlist() async {
        let ex = ShortcutExecutor(poster: RecordingPoster(), apps: AppLauncher(), isAccessibilityTrusted: { true }, scriptLookup: { _ in nil })
        #expect(await ex.perform(.action(ActionDefinition(name: "s", symbol: "", kind: .runScript(scriptID: UUID())))).actionError == .scriptNotFound)
    }

    @Test("Allowlisted scripts run without a shell and report exit status")
    func scriptRuns() async {
        let ok = ApprovedScript(id: UUID(), name: "true", path: "/usr/bin/true", arguments: [], confirmEachRun: true, approvedAt: Date())
        let bad = ApprovedScript(id: UUID(), name: "false", path: "/usr/bin/false", arguments: [], confirmEachRun: true, approvedAt: Date())
        let scripts = [ok.id: ok, bad.id: bad]
        let ex = ShortcutExecutor(poster: RecordingPoster(), apps: AppLauncher(), isAccessibilityTrusted: { true }, scriptLookup: { scripts[$0] })
        #expect(await ex.perform(.action(ActionDefinition(name: "ok", symbol: "", kind: .runScript(scriptID: ok.id)))).succeeded)
        #expect(await ex.perform(.action(ActionDefinition(name: "bad", symbol: "", kind: .runScript(scriptID: bad.id)))).actionError == .scriptFailed(1))
    }

    @Test("Launching an app that is not installed reports an error")
    func missingApp() async {
        let ex = ShortcutExecutor(poster: RecordingPoster(), apps: AppLauncher(), isAccessibilityTrusted: { true }, scriptLookup: { _ in nil })
        let r = await ex.perform(.action(ActionDefinition(name: "nope", symbol: "", kind: .launchApp(bundleID: "com.example.does-not-exist"))))
        #expect(r.actionError == .appNotFound("com.example.does-not-exist"))
    }
}
