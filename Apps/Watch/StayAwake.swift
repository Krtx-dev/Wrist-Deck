import HealthKit
import Observation

/// Optional. A workout session is the documented way for a Watch app to keep running after the screen dims.
/// There is no workout builder here, so nothing is collected or saved to Health.
@MainActor @Observable final class StayAwake: NSObject, HKWorkoutSessionDelegate {
    var isOn = UserDefaults.standard.bool(forKey: "stayAwake") { didSet { UserDefaults.standard.set(isOn, forKey: "stayAwake"); if !isOn { stop() } else { authorise() } } }
    private(set) var isRunning = false
    private(set) var problem: String?
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?

    private func authorise() {
        guard HKHealthStore.isHealthDataAvailable() else { problem = "Not available on this Watch."; return }
        store.requestAuthorization(toShare: [.workoutType()], read: []) { [weak self] _, e in let t = e?.localizedDescription; DispatchQueue.main.async { self?.problem = t } }
    }
    func start() {
        guard isOn, session == nil else { return }
        let c = HKWorkoutConfiguration(); c.activityType = .other; c.locationType = .indoor
        do { let s = try HKWorkoutSession(healthStore: store, configuration: c); s.delegate = self; s.startActivity(with: Date()); session = s; problem = nil } catch { problem = error.localizedDescription }
    }
    func stop() { session?.end(); session = nil; isRunning = false }
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {
        DispatchQueue.main.async { self.isRunning = to == .running; if to == .ended || to == .stopped, self.session === s { self.session = nil } }
    }
    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {
        let t = error.localizedDescription; DispatchQueue.main.async { self.problem = t; self.session = nil; self.isRunning = false }
    }
}
