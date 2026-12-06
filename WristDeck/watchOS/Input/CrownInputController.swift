import Foundation
import WatchKit

/// Converts the Digital Crown binding inside the WristDeck app into relative deltas.
///
/// The SwiftUI binding is an absolute position, but only *changes* are sent to the Mac. When
/// the position approaches the binding's limits it is silently re-centred so rotation is
/// effectively unbounded. Crown input exists only while this app's Crown view has focus;
/// WristDeck never tries to capture the Crown system-wide (watchOS does not allow it).
@MainActor
final class CrownInputController: ObservableObject {
    static let range: ClosedRange<Double> = -10_000...10_000

    @Published var position: Double = 0
    @Published private(set) var lastDelta: Double = 0
    @Published private(set) var isTurning = false
    private var lastPosition: Double = 0
    var onDelta: ((Double, Double) -> Void)?

    func handleChange(offset: Double, velocity: Double) {
        let delta = offset - lastPosition
        lastPosition = offset
        guard delta.isFinite, abs(delta) > 1e-6, abs(delta) < 1_000 else { return }
        lastDelta = delta
        isTurning = true
        onDelta?(delta, velocity)
        if abs(offset) > Self.range.upperBound * 0.9 {
            // Re-centre without generating a delta.
            position = 0
            lastPosition = 0
        }
    }

    func handleIdle() {
        isTurning = false
    }

    func reset() {
        position = 0
        lastPosition = 0
        isTurning = false
    }
}

/// Haptic vocabulary used across the Watch app.
@MainActor
final class HapticFeedbackManager {
    enum Kind { case success, failure, click, notification, connected, start, stop }
    var isEnabled = true

    func play(_ kind: Kind) {
        guard isEnabled else { return }
        let type: WKHapticType
        switch kind {
        case .success: type = .success
        case .failure: type = .failure
        case .click: type = .click
        case .notification: type = .notification
        case .connected: type = .directionUp
        case .start: type = .start
        case .stop: type = .stop
        }
        WKInterfaceDevice.current().play(type)
    }
}
