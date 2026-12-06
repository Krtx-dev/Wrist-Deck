import Foundation
import Combine

@MainActor
protocol ConfirmationPresenting: AnyObject {
    func confirm(title: String, message: String, confirmTitle: String) async -> Bool
}

struct RoutedEventRecord: Identifiable, Equatable, Sendable {
    var id = UUID()
    var timestamp: Date
    var source: InputSource
    var input: String
    var profileName: String
    var appName: String?
    var outcome: EventOutcome
}

/// Central routing: every input from any device becomes a typed `InputEvent`, is validated
/// (pause, source enablement, duplicates, staleness, app restrictions, confidence, repeat
/// guard), resolved against the active profile and handed to the executor.
@MainActor
final class InputEventRouter: ObservableObject {
    static let maxContinuousAge: TimeInterval = 1.0
    static let maxDiscreteAge: TimeInterval = 3.0
    static let maxFutureSkew: TimeInterval = 2.0

    @Published private(set) var isPaused = false
    @Published private(set) var pauseReason: String?
    @Published private(set) var lastRecord: RoutedEventRecord?
    @Published private(set) var pendingConfirmation: String?

    private let profiles: ProfileManager
    private let executor: ActionExecuting
    private let confirmer: ConfirmationPresenting?
    private let diagnostics: DiagnosticsManager?
    private let clock: WDClock
    var settingsProvider: () -> AppSettings
    var scriptLookup: (UUID) -> ApprovedScript? = { _ in nil }
    /// When true, events from the development simulator are resolved but never executed.
    @Published var simulatorDryRun = true

    private var crown: CrownInterpreter
    private var lastCrownMode: CrownMode?
    private var lastSequence: [UUID: UInt64] = [:]
    private var lastExecution: [String: Date] = [:]
    private var lastContinuousLog: [InputSource: Date] = [:]

    init(profiles: ProfileManager, executor: ActionExecuting, confirmer: ConfirmationPresenting?, diagnostics: DiagnosticsManager?,
         clock: WDClock = SystemClock(), settingsProvider: @escaping () -> AppSettings) {
        self.profiles = profiles
        self.executor = executor
        self.confirmer = confirmer
        self.diagnostics = diagnostics
        self.clock = clock
        self.settingsProvider = settingsProvider
        self.crown = CrownInterpreter(settings: settingsProvider().crown)
    }

    // MARK: Pause

    func pause(reason: String) {
        isPaused = true
        pauseReason = reason
        crown.reset()
        diagnostics?.log(.system, "All input paused", detail: reason)
    }

    func resume() {
        isPaused = false
        pauseReason = nil
        crown.reset()
        diagnostics?.log(.system, "Input resumed")
    }

    func togglePause() { isPaused ? resume() : pause(reason: "Paused manually") }

    /// Called when a device disconnects so in-flight continuous state does not leak into the next session.
    func resetContinuousState() { crown.reset() }

    // MARK: Routing

    @discardableResult
    func route(_ event: InputEvent) async -> EventOutcome {
        let settings = settingsProvider()
        let profile = profiles.activeProfile
        let outcome = await evaluate(event, settings: settings, profile: profile)
        record(event, outcome: outcome, profile: profile)
        return outcome
    }

    private func evaluate(_ event: InputEvent, settings: AppSettings, profile: Profile) async -> EventOutcome {
        let now = clock.now()

        // 1. Duplicate / replay suppression per sending session.
        if let last = lastSequence[event.sessionID], event.sequence <= last {
            return .rejected(reason: "duplicate event")
        }
        lastSequence[event.sessionID] = event.sequence
        if lastSequence.count > 256 { lastSequence = [event.sessionID: event.sequence] }

        // 2. Staleness: never execute input late.
        let age = now.timeIntervalSince(event.timestamp)
        let maxAge = event.payload.isContinuous ? Self.maxContinuousAge : Self.maxDiscreteAge
        if age > maxAge { return .rejected(reason: String(format: "stale (%.1fs old)", age)) }
        if age < -Self.maxFutureSkew { return .rejected(reason: "timestamp in the future") }

        // 3. Emergency stop. Pausing is always allowed; resuming only from the Mac.
        if case .control(.pauseAll) = event.payload {
            pause(reason: "Paused from \(event.source.title)")
            return .executed(actionName: "Pause All Input")
        }
        if isPaused { return .rejected(reason: "paused") }

        // 4. Source enablement.
        switch event.source {
        case .watch where !settings.watchInputEnabled: return .rejected(reason: "Watch input disabled")
        case .airpods where !settings.airPodsGesturesEnabled: return .rejected(reason: "AirPods gestures disabled")
        default: break
        }

        // 5. App-specific restrictions.
        if let bundle = profiles.frontmostBundleID, settings.blockedAppBundleIDs.contains(bundle) {
            return .rejected(reason: "input blocked in \(profiles.frontmostAppName ?? bundle)")
        }

        switch event.payload {
        case .crown(let delta, let velocity):
            return await handleCrown(delta: delta, velocity: velocity, profile: profile, settings: settings, now: now, source: event.source)

        case .button(let id):
            guard let button = profile.button(withID: id) else { return .rejected(reason: "button not in active profile “\(profile.name)”") }
            if let blocked = repeatGuard(key: "button-\(id)", settings: settings, now: now) { return blocked }
            return await execute(button.action, source: event.source)

        case .pointerMove(let dx, let dy):
            let k = settings.pointerSpeed.clamped(0.1, 5)
            return result(await perform(source: event.source, .pointer(dx: dx * k, dy: dy * k)), name: "Move pointer")

        case .click(let b):
            if let blocked = repeatGuard(key: "click-\(b.rawValue)", settings: settings, now: now, minMs: 120) { return blocked }
            return result(await perform(source: event.source, .click(b)), name: b == .left ? "Left Click" : "Right Click")

        case .headGesture(let g, let confidence):
            guard let binding = profile.binding(for: g), binding.isEnabled else { return .ignored(reason: "\(g.title) is disabled in “\(profile.name)”") }
            guard confidence >= settings.gestureConfidenceThreshold else {
                return .ignored(reason: String(format: "confidence %.2f below %.2f", confidence, settings.gestureConfidenceThreshold))
            }
            if settings.trainingMode { return .dryRun(actionName: binding.action.name) }
            if let blocked = repeatGuard(key: "head-\(g.rawValue)", settings: settings, now: now, minMs: max(settings.repeatGuardMs, settings.head.cooldown * 1000)) { return blocked }
            return await execute(binding.action, source: event.source)

        case .wristGesture(let g):
            guard settings.wristGesturesEnabled else { return .ignored(reason: "wrist gestures disabled") }
            guard let binding = profile.binding(for: g), binding.isEnabled else { return .ignored(reason: "\(g.title) is disabled") }
            if let blocked = repeatGuard(key: "wrist-\(g.rawValue)", settings: settings, now: now) { return blocked }
            return await execute(binding.action, source: event.source)

        case .control(let c):
            switch c {
            case .recenterPointer: return result(await perform(source: event.source, .recenterPointer), name: "Recenter Pointer")
            case .resumeAll: return .rejected(reason: "resume is only possible on the Mac")
            case .pauseAll: return .executed(actionName: "Pause All Input") // handled above
            }
        }
    }

    private func perform(source: InputSource, _ op: ExecutorOperation) async -> Result<Void, ActionError> {
        if source == .simulator && simulatorDryRun { return .success(()) }
        return await executor.perform(op)
    }

    private func handleCrown(delta: Double, velocity: Double, profile: Profile, settings: AppSettings, now: Date, source: InputSource) async -> EventOutcome {
        crown.settings = settings.crown
        let mode = profile.crown.mode
        if mode != lastCrownMode { crown.reset(); lastCrownMode = mode }
        switch crown.interpret(delta: delta, velocity: velocity, mode: mode, now: now) {
        case .none:
            return .ignored(reason: "below step threshold")
        case .scroll(let dx, let dy):
            return result(await perform(source: source, .scrollPixels(dx: dx, dy: dy)), name: mode.title)
        case .scrollLines(let dx, let dy):
            return result(await perform(source: source, .scrollLines(dx: dx, dy: dy)), name: mode.title)
        case .steps(let n):
            let action = n > 0 ? profile.crown.clockwise : profile.crown.counterClockwise
            if action.needsConfirmation { return .rejected(reason: "sensitive actions cannot be bound to the Crown") }
            for _ in 0..<abs(n) {
                if case .failure(let e) = await perform(source: source, .action(action)) { return .failed(reason: e.message) }
            }
            return .executed(actionName: abs(n) > 1 ? "\(action.name) ×\(abs(n))" : action.name)
        }
    }

    private func repeatGuard(key: String, settings: AppSettings, now: Date, minMs: Double? = nil) -> EventOutcome? {
        let threshold = (minMs ?? settings.repeatGuardMs) / 1000
        if let last = lastExecution[key], now.timeIntervalSince(last) < threshold {
            return .rejected(reason: "repeated too quickly")
        }
        lastExecution[key] = now
        return nil
    }

    private func needsConfirmation(_ action: ActionDefinition) -> Bool {
        if action.requiresConfirmation { return true }
        if case .runScript(let id) = action.kind {
            return scriptLookup(id)?.confirmEachRun ?? true
        }
        return action.kind.isInherentlySensitive
    }

    private func execute(_ action: ActionDefinition, source: InputSource) async -> EventOutcome {
        if action.kind == .none { return .ignored(reason: "no action assigned") }
        if case .system(.pauseAllInput) = action.kind {
            pause(reason: "Paused from \(source.title)")
            return .executed(actionName: action.name)
        }
        if needsConfirmation(action) {
            guard let confirmer else { return .rejected(reason: "confirmation unavailable") }
            guard pendingConfirmation == nil else { return .rejected(reason: "another confirmation is pending") }
            pendingConfirmation = action.name
            // Confirmation happens asynchronously so the Watch's request is not held open.
            Task { @MainActor in
                let ok = await confirmer.confirm(title: "Run “\(action.name)”?",
                                                 message: "\(source.title) requested a sensitive action. Only continue if you triggered it.",
                                                 confirmTitle: "Run")
                self.pendingConfirmation = nil
                guard ok, !self.isPaused else {
                    self.diagnostics?.log(.input, "Declined: \(action.name)", source: source)
                    return
                }
                let r = await self.perform(source: source, .action(action))
                if case .failure(let e) = r {
                    self.diagnostics?.log(.input, "Failed: \(action.name)", detail: e.message, source: source, isError: true)
                } else {
                    self.diagnostics?.log(.input, "Confirmed and ran: \(action.name)", source: source)
                }
            }
            return .awaitingConfirmation(actionName: action.name)
        }
        return result(await perform(source: source, .action(action)), name: action.name)
    }

    private func result(_ r: Result<Void, ActionError>, name: String) -> EventOutcome {
        switch r {
        case .success: return .executed(actionName: name)
        case .failure(let e): return .failed(reason: e.message)
        }
    }

    private func record(_ event: InputEvent, outcome: EventOutcome, profile: Profile) {
        let now = clock.now()
        let rec = RoutedEventRecord(timestamp: now, source: event.source, input: event.payload.shortDescription,
                                    profileName: profile.name, appName: profiles.frontmostAppName, outcome: outcome)
        let isError: Bool
        switch outcome {
        case .failed, .rejected: isError = true
        default: isError = false
        }
        // Continuous streams are logged at most twice per second unless something went wrong.
        if event.payload.isContinuous {
            if case .ignored = outcome { return }
            if !isError, let last = lastContinuousLog[event.source], now.timeIntervalSince(last) < 0.5 {
                lastRecord = rec
                return
            }
            lastContinuousLog[event.source] = now
        }
        lastRecord = rec
        let latency = max(0, now.timeIntervalSince(event.timestamp) * 1000)
        diagnostics?.log(.input, "\(event.payload.shortDescription) → \(outcome.summary)",
                         detail: "Profile: \(profile.name)" + (profiles.frontmostAppName.map { " · App: \($0)" } ?? ""),
                         source: event.source, isError: isError, latencyMs: latency)
    }
}
