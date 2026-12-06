import Foundation
import Combine

/// Generates mock Watch and AirPods input so the UI and routing can be exercised without
/// hardware. Every event it produces has `source == .simulator` and is labelled as simulated
/// everywhere it appears. By default the router resolves simulator events without executing.
@MainActor
final class DevelopmentSimulator: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var lastOutcome: EventOutcome?

    private let router: InputEventRouter
    private let airPods: AirPodsMotionService
    private let profiles: ProfileManager
    private let sessionID = UUID()
    private var sequence: UInt64 = 0
    private var playback: Task<Void, Never>?
    private var syntheticClock: TimeInterval = 1_000_000

    init(router: InputEventRouter, airPods: AirPodsMotionService, profiles: ProfileManager) {
        self.router = router
        self.airPods = airPods
        self.profiles = profiles
    }

    private func send(_ payload: InputPayload) {
        sequence += 1
        let event = InputEvent(source: .simulator, sessionID: sessionID, sequence: sequence, timestamp: Date(), payload: payload)
        Task {
            let outcome = await router.route(event)
            self.lastOutcome = outcome
        }
    }

    func crown(_ delta: Double) { send(.crown(delta: delta, velocity: delta * 10)) }
    func button(_ id: UUID) { send(.button(id: id)) }
    func headGesture(_ g: HeadGesture) { send(.headGesture(g, confidence: 0.9)) }
    func click(_ b: MouseButtonKind) { send(.click(b)) }
    func pointer(dx: Double, dy: Double) { send(.pointerMove(dx: dx, dy: dy)) }
    func pauseAll() { send(.control(.pauseAll)) }

    /// Plays a synthetic head-motion trace through the real gesture recognizer in real time.
    func play(_ pattern: SyntheticHeadMotion.Pattern) {
        playback?.cancel()
        let samples = SyntheticHeadMotion.samples(pattern, start: syntheticClock, seed: UInt64.random(in: 1...10_000))
        syntheticClock = (samples.last?.timestamp ?? syntheticClock) + 1
        isPlaying = true
        playback = Task { @MainActor in
            for s in samples {
                if Task.isCancelled { break }
                airPods.injectSynthetic(s)
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            isPlaying = false
        }
    }

    func stop() {
        playback?.cancel()
        isPlaying = false
    }
}
