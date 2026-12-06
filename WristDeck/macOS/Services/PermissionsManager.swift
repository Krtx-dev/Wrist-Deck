import AppKit
import ApplicationServices
import CoreMotion
import Combine

enum PermissionState: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
    case restricted
    case unavailable(String)

    var title: String {
        switch self {
        case .granted: return "Granted"
        case .denied: return "Denied"
        case .notDetermined: return "Not Requested"
        case .restricted: return "Restricted"
        case .unavailable: return "Unavailable"
        }
    }

    var isGranted: Bool { self == .granted }
}

/// Inspects and requests the permissions WristDeck needs. Never attempts to bypass prompts;
/// where macOS offers no request API, it opens the relevant System Settings pane.
@MainActor
final class PermissionsManager: ObservableObject {
    @Published private(set) var accessibility: PermissionState = .notDetermined
    @Published private(set) var motion: PermissionState = .notDetermined
    private var timer: Timer?

    init() {
        refresh()
        // Accessibility changes in System Settings have no notification; poll gently.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    func refresh() {
        let ax: PermissionState = AXIsProcessTrusted() ? .granted : .denied
        if ax != accessibility { accessibility = ax }
        let m: PermissionState
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .authorized: m = .granted
        case .denied: m = .denied
        case .restricted: m = .restricted
        case .notDetermined: m = .notDetermined
        @unknown default: m = .notDetermined
        }
        if m != motion { motion = m }
    }

    /// Shows the system Accessibility prompt (only appears if not yet decided).
    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        refresh()
    }

    func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openMotionSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Motion")
    }

    func openLocalNetworkSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
    }

    func openFirewallSettings() {
        open("x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall")
    }

    private func open(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}
