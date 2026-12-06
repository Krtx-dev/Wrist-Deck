import Foundation

enum InputSource: String, Codable, CaseIterable, Sendable {
    case watch
    case airpods
    /// Development simulator. Never confused with real hardware in the UI.
    case simulator
    case menuBar

    var title: String {
        switch self {
        case .watch: return "Apple Watch"
        case .airpods: return "AirPods"
        case .simulator: return "Simulator"
        case .menuBar: return "Menu Bar"
        }
    }
}

enum ControlCommand: String, Codable, Sendable {
    case recenterPointer
    case pauseAll
    case resumeAll
}

/// The payload of an input event. Payloads describe *what the user did*, never what the
/// Mac should execute: the Mac resolves them against its locally configured profile.
enum InputPayload: Codable, Equatable, Sendable {
    /// Digital Crown rotation delta since the previous event (Crown units), plus velocity.
    case crown(delta: Double, velocity: Double)
    /// An Action Pad button identified by the button's ID in the active profile.
    case button(id: UUID)
    case pointerMove(dx: Double, dy: Double)
    case click(MouseButtonKind)
    case headGesture(HeadGesture, confidence: Double)
    case wristGesture(WristGesture)
    case control(ControlCommand)

    /// Continuous payloads are coalesced and dropped (rather than replayed late) on failure.
    var isContinuous: Bool {
        switch self {
        case .crown, .pointerMove: return true
        default: return false
        }
    }

    var shortDescription: String {
        switch self {
        case .crown(let d, _): return String(format: "Crown %+.2f", d)
        case .button: return "Action button"
        case .pointerMove(let dx, let dy): return String(format: "Pointer %+.0f, %+.0f", dx, dy)
        case .click(let b): return b == .left ? "Left click" : "Right click"
        case .headGesture(let g, _): return g.title
        case .wristGesture(let g): return g.title
        case .control(let c): return "Control: \(c.rawValue)"
        }
    }
}

struct InputEvent: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var source: InputSource
    /// Identifies a run of the sending app. Sequence numbers are monotonic within a session.
    var sessionID: UUID
    var sequence: UInt64
    /// When the user performed the input, expressed in the Mac's clock domain.
    var timestamp: Date
    var payload: InputPayload

    init(id: UUID = UUID(), source: InputSource, sessionID: UUID, sequence: UInt64, timestamp: Date, payload: InputPayload) {
        self.id = id
        self.source = source
        self.sessionID = sessionID
        self.sequence = sequence
        self.timestamp = timestamp
        self.payload = payload
    }
}

/// The outcome of routing a single event on the Mac.
enum EventOutcome: Codable, Equatable, Sendable {
    case executed(actionName: String)
    case dryRun(actionName: String)
    case ignored(reason: String)
    case rejected(reason: String)
    case failed(reason: String)
    case awaitingConfirmation(actionName: String)

    var isSuccess: Bool {
        switch self {
        case .executed, .dryRun: return true
        default: return false
        }
    }

    var summary: String {
        switch self {
        case .executed(let n): return n
        case .dryRun(let n): return "Training: \(n) (not executed)"
        case .ignored(let r): return "Ignored — \(r)"
        case .rejected(let r): return "Rejected — \(r)"
        case .failed(let r): return "Failed — \(r)"
        case .awaitingConfirmation(let n): return "Confirm on Mac: \(n)"
        }
    }
}
