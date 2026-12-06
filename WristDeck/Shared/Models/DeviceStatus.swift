import Foundation

/// Status snapshot the Mac reports to a connected Watch.
struct DeviceStatus: Codable, Equatable, Sendable {
    var serverName: String
    var isPaused: Bool
    var watchInputEnabled: Bool
    var activeProfileID: UUID?
    var activeProfileName: String
    var profileIsManual: Bool
    var frontmostAppName: String?
    var airPodsConnected: Bool
    var accessibilityGranted: Bool
    var profileRevision: Int
}

/// Lightweight state of a single device as shown in the Mac UI.
enum DeviceConnectionState: Equatable, Sendable {
    case unavailable(reason: String)
    case disconnected
    case connecting
    case connected
    case paused

    var title: String {
        switch self {
        case .unavailable: return "Unavailable"
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        case .paused: return "Paused"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        if case .paused = self { return true }
        return false
    }
}

/// Crown handling parameters (configured on the Mac, mirrored to the Watch for display).
struct CrownSettings: Codable, Equatable, Sendable {
    /// Multiplier applied to raw Crown deltas (0.1 ... 5).
    var sensitivity: Double = 1.0
    var reversed: Bool = false
    /// Extra multiplier for scroll modes (0.25 ... 8).
    var scrollMultiplier: Double = 1.0
    /// 0 = linear, 1 = strong acceleration at high Crown velocity.
    var acceleration: Double = 0.5
    /// Crown units per discrete step (volume, tabs, slides...).
    var stepSize: Double = 0.12
    /// Continuous pixel scrolling (true) or line-by-line scrolling (false).
    var continuousScroll: Bool = true
    /// Minimum milliseconds between discrete steps.
    var cooldownMs: Double = 60
    var hapticsEnabled: Bool = true
}

/// Configuration the Watch downloads to render its UI. Contains only presentation
/// data; executable details (shortcuts, scripts, paths) never leave the Mac.
struct WatchConfiguration: Codable, Equatable, Sendable {
    struct Button: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var label: String
        var symbol: String
        var needsConfirmation: Bool
    }
    struct Page: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var buttons: [Button]
    }
    struct ProfileSummary: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var symbol: String
    }

    var revision: Int
    var activeProfile: ProfileSummary
    var profileIsManual: Bool
    var profiles: [ProfileSummary]
    var crownMode: CrownMode
    var crown: CrownSettings
    var pages: [Page]
    var wristGesturesEnabled: Bool
}
