import Foundation
import SwiftUI

/// On-device Watch preferences (persisted in UserDefaults).
@MainActor
final class WatchSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var hapticsEnabled: Bool { didSet { defaults.set(hapticsEnabled, forKey: "haptics") } }
    @Published var wristGesturesEnabled: Bool { didSet { defaults.set(wristGesturesEnabled, forKey: "wristGestures") } }
    @Published var pointer: WristPointerSettings {
        didSet { if let d = try? WireCoding.encode(pointer) { defaults.set(d, forKey: "pointer") } }
    }
    @Published var lastHost: String { didSet { defaults.set(lastHost, forKey: "lastHost") } }
    @Published var lastPort: Int { didSet { defaults.set(lastPort, forKey: "lastPort") } }

    init() {
        hapticsEnabled = defaults.object(forKey: "haptics") as? Bool ?? true
        wristGesturesEnabled = defaults.bool(forKey: "wristGestures")
        pointer = defaults.data(forKey: "pointer").flatMap { try? WireCoding.decode(WristPointerSettings.self, from: $0) } ?? WristPointerSettings()
        lastHost = defaults.string(forKey: "lastHost") ?? ""
        lastPort = defaults.object(forKey: "lastPort") as? Int ?? Int(ProtocolVersion.defaultPort)
    }

    func reset() {
        hapticsEnabled = true
        wristGesturesEnabled = false
        pointer = WristPointerSettings()
    }
}

/// Top-level Watch state: connection, local pause, Crown and motion wiring.
@MainActor
final class WatchAppModel: ObservableObject {
    enum ControlMode: String { case none, crown, mouse, actionPad }

    let haptics = HapticFeedbackManager()
    let settings = WatchSettings()
    let connection: WatchConnectionClient
    let crown = CrownInputController()
    let motion: WatchMotionService

    /// Local pause: the Watch stops sending any input. Independent of the Mac-wide pause.
    @Published var isPaused = false
    @Published var activeMode: ControlMode = .none
    @Published private(set) var isActive = true

    init() {
        connection = WatchConnectionClient(haptics: haptics)
        motion = WatchMotionService(settings: settings.pointer)
        haptics.isEnabled = settings.hapticsEnabled
        crown.onDelta = { [weak self] delta, velocity in
            guard let self, self.canSend else { return }
            self.connection.send(.crown(delta: delta, velocity: velocity))
        }
        motion.onPointer = { [weak self] dx, dy in
            guard let self, self.canSend else { return }
            self.connection.send(.pointerMove(dx: dx, dy: dy))
        }
        motion.onWristGesture = { [weak self] g in
            guard let self, self.canSend else { return }
            self.haptics.play(.click)
            self.connection.send(.wristGesture(g))
        }
        motion.wristGesturesEnabled = settings.wristGesturesEnabled
    }

    var canSend: Bool { isActive && !isPaused && connection.state.canSendInput }

    func applySettings() {
        haptics.isEnabled = settings.hapticsEnabled
        motion.update(settings: settings.pointer)
        motion.wristGesturesEnabled = settings.wristGesturesEnabled
    }

    func togglePause() {
        isPaused.toggle()
        haptics.play(isPaused ? .stop : .start)
        if isPaused { motion.pause() } else { motion.resume() }
    }

    /// Asks the Mac to pause all input from every device (resume happens on the Mac).
    func emergencyStopMac() {
        haptics.play(.stop)
        connection.send(.control(.pauseAll))
    }

    func press(_ button: WatchConfiguration.Button) {
        guard canSend else { haptics.play(.failure); return }
        haptics.play(.click)
        connection.send(.button(id: button.id))
    }

    func click(_ b: MouseButtonKind) {
        guard canSend else { haptics.play(.failure); return }
        haptics.play(.click)
        connection.send(.click(b))
    }

    func recenterPointer() {
        motion.recenter()
        if canSend { connection.send(.control(.recenterPointer)) }
        haptics.play(.click)
    }

    // MARK: Lifecycle

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isActive = true
            connection.activate()
            if activeMode == .mouse { motion.start() }
        case .inactive, .background:
            // Foreground-only operation: stop sensors and close the session.
            isActive = false
            motion.stop()
            crown.reset()
            connection.deactivate()
        @unknown default:
            break
        }
    }
}
