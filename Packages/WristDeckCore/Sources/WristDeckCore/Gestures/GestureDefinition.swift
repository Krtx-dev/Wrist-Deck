import Foundation

public enum GesturePattern: Sendable, Equatable {
    case pulse                       // one quick stroke
    case hold                        // stay beyond an angle
    case oscillation(strokes: Int)   // alternating strokes
    case repeated(strokes: Int)      // same-direction strokes
}
/// The motion axis a gesture listens to. Gestures sharing an axis can conflict.
public enum GestureAxis: String, Codable, Sendable { case yaw, pitch, roll, any }

public enum GestureKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case flickLeft, flickRight, flickUp, flickDown, rotateClockwise, rotateCounterclockwise
    case tiltLeft, tiltRight, raise, lower, doubleTwist, steadyHold
    case nod, shake, headTiltLeft, headTiltRight, headTurnLeft, headTurnRight
    public var id: String { rawValue }
    public var isHead: Bool {
        switch self { case .nod, .shake, .headTiltLeft, .headTiltRight, .headTurnLeft, .headTurnRight: true; default: false }
    }
    public var title: String {
        switch self {
        case .flickLeft: "Flick Left"; case .flickRight: "Flick Right"; case .flickUp: "Flick Up"; case .flickDown: "Flick Down"
        case .rotateClockwise: "Twist Clockwise"; case .rotateCounterclockwise: "Twist Counterclockwise"
        case .tiltLeft: "Tilt Left and Hold"; case .tiltRight: "Tilt Right and Hold"; case .raise: "Raise and Hold"; case .lower: "Lower and Hold"
        case .doubleTwist: "Double Twist"; case .steadyHold: "Hold Still"
        case .nod: "Head Nod"; case .shake: "Head Shake"; case .headTiltLeft: "Head Tilt Left"; case .headTiltRight: "Head Tilt Right"
        case .headTurnLeft: "Head Turn Left"; case .headTurnRight: "Head Turn Right"
        }
    }
    public var symbol: String {
        switch self {
        case .flickLeft: "arrow.left"; case .flickRight: "arrow.right"; case .flickUp: "arrow.up"; case .flickDown: "arrow.down"
        case .rotateClockwise: "arrow.clockwise"; case .rotateCounterclockwise: "arrow.counterclockwise"
        case .tiltLeft, .headTiltLeft: "arrow.turn.up.left"; case .tiltRight, .headTiltRight: "arrow.turn.up.right"
        case .raise: "arrow.up.to.line"; case .lower: "arrow.down.to.line"; case .doubleTwist: "arrow.triangle.2.circlepath"
        case .steadyHold: "hand.raised"; case .nod: "arrow.up.arrow.down"; case .shake: "arrow.left.arrow.right"
        case .headTurnLeft: "arrow.uturn.left"; case .headTurnRight: "arrow.uturn.right"
        }
    }
    public var axis: GestureAxis {
        switch self {
        case .flickLeft, .flickRight, .shake, .headTurnLeft, .headTurnRight: .yaw
        case .flickUp, .flickDown, .raise, .lower, .nod: .pitch
        case .rotateClockwise, .rotateCounterclockwise, .doubleTwist, .tiltLeft, .tiltRight, .headTiltLeft, .headTiltRight: .roll
        case .steadyHold: .any
        }
    }
    public var pattern: GesturePattern {
        switch self {
        case .flickLeft, .flickRight, .flickUp, .flickDown, .rotateClockwise, .rotateCounterclockwise: .pulse
        case .nod: .oscillation(strokes: 2)
        case .shake: .oscillation(strokes: 3)
        case .doubleTwist: .repeated(strokes: 2)
        default: .hold
        }
    }
    /// Sign on the axis: +yaw left, +pitch up, +roll right side down. 0 accepts either direction first.
    public var direction: Double {
        switch self {
        case .flickLeft, .headTurnLeft, .flickUp, .raise, .rotateClockwise, .tiltRight, .headTiltRight: 1
        case .flickRight, .headTurnRight, .flickDown, .lower, .rotateCounterclockwise, .tiltLeft, .headTiltLeft: -1
        case .nod: -1
        case .doubleTwist: 1
        case .shake, .steadyHold: 0
        }
    }
    public var sources: [InputSource] { isHead ? [.headphones] : [.watch, .iPhone] }
    public var guidance: String {
        switch self {
        case .flickLeft, .flickRight, .flickUp, .flickDown: "Move your forearm quickly in that direction, then relax."
        case .rotateClockwise, .rotateCounterclockwise: "Turn your wrist quickly, as if turning a key."
        case .doubleTwist: "Twist clockwise twice in quick succession."
        case .tiltLeft, .tiltRight: "Roll your wrist past the angle and keep it there."
        case .raise, .lower: "Lift or drop your forearm from neutral and keep it there."
        case .steadyHold: "Keep still near your neutral position."
        case .nod: "Nod once, down and back up."
        case .shake: "Shake your head side to side."
        case .headTiltLeft, .headTiltRight: "Bring your ear toward your shoulder and hold briefly."
        case .headTurnLeft, .headTurnRight: "Look to that side and hold briefly."
        }
    }
    public var defaults: GestureParameters {
        switch pattern {
        case .pulse: axis == .roll ? .init(threshold: 5.0, minimum: 0.05, maximum: 0.45, cooldown: 0.7) : .init(threshold: 3.0, minimum: 0.05, maximum: 0.45, cooldown: 0.7)
        case .repeated: .init(threshold: 4.0, minimum: 0.2, maximum: 1.1, cooldown: 0.9)
        case .oscillation: .init(threshold: self == .nod ? 0.9 : 1.2, minimum: 0.2, maximum: 1.4, cooldown: 1.0)
        case .hold:
            if self == .steadyHold { .init(threshold: 0.12, minimum: 1.5, maximum: 10, cooldown: 3) }
            else { .init(threshold: (isHead ? (axis == .roll ? 18.0 : 28.0) : 35.0).radians, minimum: 0.35, maximum: 10, cooldown: 1.0) }
        }
    }
    public var thresholdUnit: String { pattern == .hold && self != .steadyHold ? "°" : "rad/s" }
}

public struct GestureParameters: Codable, Hashable, Sendable {
    /// Peak angular speed (rad/s) for strokes, or angle (radians) for holds, at sensitivity 1.
    public var threshold: Double
    public var minimumDuration, maximumDuration, cooldown: TimeInterval
    public var minimumConfidence = 0.55
    /// Higher is easier to trigger: the effective threshold is `threshold / sensitivity`.
    public var sensitivity = 1.0
    public init(threshold: Double, minimum: TimeInterval, maximum: TimeInterval, cooldown: TimeInterval) {
        self.threshold = threshold; minimumDuration = minimum; maximumDuration = maximum; self.cooldown = cooldown
    }
    public var effectiveThreshold: Double { threshold / sensitivity.clamped(0.25...4) }
}

public struct GestureDefinition: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, name: String, symbol: String
    public var kind: GestureKind, source: InputSource
    public var parameters: GestureParameters
    public var isEnabled: Bool
    public var modes: Set<ControlMode>
    public var action: WDAction
    public init(id: UUID = UUID(), name: String? = nil, kind: GestureKind, source: InputSource, isEnabled: Bool = true, modes: Set<ControlMode>? = nil, action: WDAction) {
        self.id = id; self.name = name ?? kind.title; symbol = kind.symbol; self.kind = kind; self.source = source
        parameters = kind.defaults; self.isEnabled = isEnabled; self.action = action
        // Flicks are what cursor movement looks like, so they stay off while the same hand is steering.
        self.modes = modes ?? (kind.axis == .roll || kind.isHead ? [.airMouse, .gestures, .presentation, .media] : [.gestures, .presentation, .media])
    }
}

public struct GestureCombination: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, first: UUID, second: UUID, window: TimeInterval, action: WDAction, isEnabled: Bool
    public init(id: UUID = UUID(), first: UUID, second: UUID, window: TimeInterval = 2, action: WDAction, isEnabled: Bool = true) {
        self.id = id; self.first = first; self.second = second; self.window = window; self.action = action; self.isEnabled = isEnabled
    }
}

public struct GestureConflict: Hashable, Identifiable, Sendable {
    public var a, b: UUID, reason: String
    public var id: String { a.uuidString + b.uuidString }
    public static func detect(in gestures: [GestureDefinition]) -> [GestureConflict] {
        let on = gestures.filter(\.isEnabled); var out: [GestureConflict] = []
        for i in on.indices { for j in on.indices where j > i {
            let x = on[i], y = on[j]
            guard x.source == y.source, !x.modes.isDisjoint(with: y.modes) else { continue }
            if x.kind == y.kind { out.append(.init(a: x.id, b: y.id, reason: "Both use \(x.kind.title) on \(x.source.title).")); continue }
            guard x.kind.axis == y.kind.axis, x.kind.pattern != y.kind.pattern else { continue }
            let same = x.kind.direction == 0 || y.kind.direction == 0 || x.kind.direction == y.kind.direction
            if same { out.append(.init(a: x.id, b: y.id, reason: "\(x.name) and \(y.name) share the same motion. The longer gesture wins, so the shorter one responds slightly later.")) }
        } }
        return out
    }
}
