import SwiftUI

struct OnboardingView: View {
    let onFinish: () -> Void
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var permissions: PermissionsManager
    @EnvironmentObject private var airPods: AirPodsMotionService
    @EnvironmentObject private var devices: DeviceManager
    @State private var step = 0

    private let steps = ["Welcome", "Accessibility", "Motion", "Network", "Apple Watch", "Safety"]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule().fill(i <= step ? Color.accentColor : Color.secondary.opacity(0.25)).frame(height: 3)
                }
            }
            .padding([.horizontal, .top], 24)

            VStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                if step > 0 { Button("Back") { step -= 1 } }
                Spacer()
                Button("Skip Setup") { finish() }.buttonStyle(.link)
                Button(step == steps.count - 1 ? "Done" : "Continue") {
                    if step == steps.count - 1 { finish() } else { step += 1 }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 600, height: 470)
    }

    private func finish() {
        settings.settings.hasCompletedOnboarding = true
        onFinish()
    }

    @ViewBuilder private var content: some View {
        switch step {
        case 0:
            Image(systemName: "applewatch.radiowaves.left.and.right").font(.system(size: 40)).foregroundStyle(Color.accentColor)
            Text("Welcome to WristDeck").font(.title.weight(.semibold))
            Text("Use your Apple Watch's Digital Crown, an on-wrist action pad and head gestures from compatible AirPods to control this Mac.")
                .foregroundStyle(.secondary)
            Text("Everything stays on your devices — no accounts, cloud services or analytics. This guide sets up the permissions WristDeck needs.")
                .foregroundStyle(.secondary)
        case 1:
            header("Accessibility", "keyboard", "macOS requires your approval before any app can send keystrokes, clicks and scrolling to other apps.")
            PermissionRow(title: "Accessibility", detail: "System Settings › Privacy & Security › Accessibility › enable WristDeck.",
                          state: permissions.accessibility, actionTitle: "Request Access") {
                permissions.requestAccessibility()
            }
            Button("Open Accessibility Settings") { permissions.openAccessibilitySettings() }.buttonStyle(.link)
            Text("Development builds are signed ad hoc; after rebuilding, macOS may require you to re-enable the permission.").font(.caption).foregroundStyle(.secondary)
        case 2:
            header("Motion & AirPods", "airpodspro", "Head gestures need motion-capable headphones (AirPods 3rd gen, AirPods Pro, AirPods Max, or Beats with head tracking) connected to this Mac.")
            KeyValueRow(key: "Headphone motion on this Mac", value: airPods.isSupported ? "Available" : "Not available", tone: airPods.isSupported ? .good : .bad)
            PermissionRow(title: "Motion", detail: "macOS asks the first time tracking starts. You can change it in Privacy & Security › Motion & Fitness.",
                          state: airPods.isSupported ? permissions.motion : .unavailable("n/a"), actionTitle: "Open Settings") { permissions.openMotionSettings() }
            Text("Head gestures are off until you enable them. Calibrate on the AirPods page and use Gesture Studio's test mode before relying on them.")
                .font(.caption).foregroundStyle(.secondary)
        case 3:
            header("Local Network", "network", "Your Watch sends input to this Mac over your local network. Both must be on the same Wi-Fi network (or the Watch must reach the Mac via its paired iPhone).")
            switch devices.serverState {
            case .listening(let p): KeyValueRow(key: "Server", value: "Listening on port \(p)", tone: .good)
            case .failed(let m): KeyValueRow(key: "Server", value: m, tone: .bad)
            default: KeyValueRow(key: "Server", value: "Starting…", tone: .warning)
            }
            KeyValueRow(key: "This Mac's address", value: devices.addresses.map(\.address).joined(separator: ", ").ifEmpty("No network"))
            Text("If macOS asks whether WristDeck may accept incoming connections, choose Allow. Connections from outside your local network are always refused.")
                .font(.caption).foregroundStyle(.secondary)
        case 4:
            header("Apple Watch", "applewatch", "Install the WristDeck Watch app from Xcode onto your Watch (see the README for real-device steps). Then pair:")
            VStack(alignment: .leading, spacing: 6) {
                Label("On the Mac: Apple Watch › Pair New Watch.", systemImage: "1.circle")
                Label("On the Watch: open WristDeck, enter the Mac address and pairing code.", systemImage: "2.circle")
                Label("Confirm the verification code matches on both, then approve.", systemImage: "3.circle")
            }
            Text("The Crown only controls the Mac while WristDeck is open on the Watch. watchOS does not allow remapping the Crown, side button or Double Tap system-wide.")
                .font(.caption).foregroundStyle(.secondary)
        default:
            header("Stay in Control", "hand.raised", "WristDeck can control your Mac, so it is built to stop instantly.")
            VStack(alignment: .leading, spacing: 6) {
                Label("Press \(settings.settings.emergencyHotKey.title) anywhere to pause all input.", systemImage: "pause.circle")
                Label("Use the menu bar icon to see whether controls are armed.", systemImage: "menubar.rectangle")
                Label("Lock Screen and scripts always ask for confirmation here.", systemImage: "lock")
                Label("Input is ignored in password managers and other blocked apps.", systemImage: "nosign")
            }
        }
    }

    private func header(_ title: String, _ symbol: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(Color.accentColor)
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
