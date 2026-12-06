import Foundation

/// Application-defined head gestures recognised from headphone motion data.
/// These are WristDeck's own interpretations of sensor data, not Apple system gestures.
enum HeadGesture: String, Codable, CaseIterable, Identifiable, Sendable {
    case nod
    case shake
    case tiltLeft
    case tiltRight
    case lookUp
    case lookDown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nod: return "Nod"
        case .shake: return "Head Shake"
        case .tiltLeft: return "Tilt Left"
        case .tiltRight: return "Tilt Right"
        case .lookUp: return "Look Up & Hold"
        case .lookDown: return "Look Down & Hold"
        }
    }

    var explanation: String {
        switch self {
        case .nod: return "Two quick down-up movements of the head."
        case .shake: return "A quick left-right-left movement of the head."
        case .tiltLeft: return "Lean the head towards the left shoulder, briefly hold, then return."
        case .tiltRight: return "Lean the head towards the right shoulder, briefly hold, then return."
        case .lookUp: return "Raise the head deliberately and hold it."
        case .lookDown: return "Lower the head deliberately and hold it."
        }
    }

    var symbol: String {
        switch self {
        case .nod: return "arrow.up.and.down"
        case .shake: return "arrow.left.and.right"
        case .tiltLeft: return "arrow.turn.up.left"
        case .tiltRight: return "arrow.turn.up.right"
        case .lookUp: return "arrow.up.to.line"
        case .lookDown: return "arrow.down.to.line"
        }
    }

    /// Looking up/down and holding is hard to tell apart from ordinary posture changes
    /// (for example glancing at the keyboard), so these stay experimental and disabled by default.
    var isExperimental: Bool {
        switch self {
        case .lookUp, .lookDown: return true
        default: return false
        }
    }

    var enabledByDefault: Bool { !isExperimental }
}

/// Wrist gestures detected on the Watch. Experimental and disabled by default.
enum WristGesture: String, Codable, CaseIterable, Identifiable, Sendable {
    case flickUp
    case flickDown

    var id: String { rawValue }
    var title: String {
        switch self {
        case .flickUp: return "Wrist Flick Up"
        case .flickDown: return "Wrist Flick Down"
        }
    }
}

/// Binding of a gesture to an action, with a per-gesture enable switch.
struct HeadGestureBinding: Codable, Hashable, Identifiable, Sendable {
    var gesture: HeadGesture
    var isEnabled: Bool
    var action: ActionDefinition
    var id: HeadGesture { gesture }
}

struct WristGestureBinding: Codable, Hashable, Identifiable, Sendable {
    var gesture: WristGesture
    var isEnabled: Bool
    var action: ActionDefinition
    var id: WristGesture { gesture }
}
