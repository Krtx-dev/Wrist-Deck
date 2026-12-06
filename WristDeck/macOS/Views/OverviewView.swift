import SwiftUI

struct OverviewView: View {
    @Binding var selection: SidebarItem?
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var devices: DeviceManager
    @EnvironmentObject private var airPods: AirPodsMotionService
    @EnvironmentObject private var profiles: ProfileManager
    @EnvironmentObject private var router: InputEventRouter
    @EnvironmentObject private var permissions: PermissionsManager
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var diagnostics: DiagnosticsManager

    var body: some View {
        Page(title: "Overview", subtitle: "Your connected controllers and what they are doing right now.") {
            HStack(alignment: .top, spacing: 16) {
                watchPanel
                airPodsPanel
            }
            HStack(alignment: .top, spacing: 16) {
                Card("Active Profile", systemImage: profiles.activeProfile.symbol) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(profiles.activeProfile.name).font(.title2.weight(.semibold))
                        KeyValueRow(key: "Selection", value: profiles.isManual ? "Manual" : (settings.settings.autoProfileSwitching ? "Automatic" : "Default"))
                        KeyValueRow(key: "Frontmost app", value: profiles.frontmostAppName ?? "—")
                        KeyValueRow(key: "Crown", value: profiles.activeProfile.crown.mode.title)
                        Button("Edit Profiles…") { selection = .profiles }.buttonStyle(.link)
                    }
                }
                Card("Latest Input", systemImage: "bolt") {
                    if let rec = router.lastRecord {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(rec.input).font(.title3.weight(.medium))
                                if rec.source == .simulator { SimulatedBadge() }
                            }
                            HStack(spacing: 6) {
                                StatusDot(tone: rec.outcome.tone)
                                Text(rec.outcome.summary).foregroundStyle(.secondary)
                            }
                            KeyValueRow(key: "Source", value: rec.source.title)
                            KeyValueRow(key: "Time", value: rec.timestamp.shortTime)
                        }
                    } else {
                        Text("No input received yet.").foregroundStyle(.secondary)
                    }
                }
            }
            Card("System", systemImage: "checkmark.shield") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        StatusPill(text: router.isPaused ? "Paused" : (env.isArmed ? "Armed — devices can control this Mac" : "Idle — no input sources enabled"),
                                   tone: router.isPaused ? .warning : (env.isArmed ? .good : .neutral))
                        Spacer()
                        Text("Emergency pause: \(settings.settings.emergencyHotKey.title)").font(.caption).foregroundStyle(.secondary)
                    }
                    PermissionRow(title: "Accessibility", detail: "Required to send keyboard, mouse, scroll and media input.",
                                  state: permissions.accessibility, actionTitle: "Grant…") { permissions.requestAccessibility(); permissions.openAccessibilitySettings() }
                    PermissionRow(title: "Motion", detail: "Required to read head motion from AirPods.",
                                  state: airPods.isSupported ? permissions.motion : .unavailable("Not supported"),
                                  actionTitle: "Open Settings…") { permissions.openMotionSettings() }
                    serverRow
                }
            }
        }
    }

    private var watchPanel: some View {
        Card("Apple Watch", systemImage: "applewatch",
             trailing: AnyView(StatusPill(text: devices.watchState.title, tone: devices.watchState.isConnected ? .good : (devices.watchState == .disconnected ? .neutral : .bad)))) {
            VStack(alignment: .leading, spacing: 8) {
                if let s = devices.connectedWatch {
                    Text(s.device.name).font(.title3.weight(.medium))
                    KeyValueRow(key: "Connected since", value: s.connectedAt.formatted(date: .omitted, time: .shortened))
                    KeyValueRow(key: "Events this session", value: "\(s.eventCount)")
                    if let m = diagnostics.watchLatency.median {
                        KeyValueRow(key: "Input latency (median)", value: String(format: "%.0f ms", m))
                    }
                } else if devices.pairing.devices.isEmpty {
                    Text("No Watch paired yet.").foregroundStyle(.secondary)
                    Button("Pair a Watch…") { selection = .watch }
                } else {
                    Text("Open WristDeck on your Watch to connect.").foregroundStyle(.secondary)
                    KeyValueRow(key: "Paired", value: devices.pairing.devices.map(\.name).joined(separator: ", "))
                }
                Toggle("Accept Watch input", isOn: $settings.settings.watchInputEnabled)
                Text("Available: Crown control, Action Pad, motion pointer (experimental)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var airPodsPanel: some View {
        Card("AirPods", systemImage: "airpodspro", trailing: AnyView(StatusPill(text: airPodsTitle, tone: airPodsTone))) {
            VStack(alignment: .leading, spacing: 8) {
                switch airPods.status {
                case .unsupported:
                    Text("Headphone motion is not available on this Mac.").foregroundStyle(.secondary)
                case .permissionDenied:
                    Text("Motion access was denied. Enable WristDeck in System Settings › Privacy & Security › Motion & Fitness.")
                        .foregroundStyle(.secondary)
                default:
                    if let g = airPods.lastGesture, let d = airPods.lastGestureDate {
                        HStack {
                            Label(g.gesture.title, systemImage: g.gesture.symbol).font(.title3.weight(.medium))
                            if airPods.lastGestureWasSimulated { SimulatedBadge() }
                        }
                        KeyValueRow(key: "Confidence", value: String(format: "%.0f%%", g.confidence * 100))
                        KeyValueRow(key: "Recognised", value: d.formatted(date: .omitted, time: .standard))
                    } else {
                        Text(airPods.isConnected ? "Waiting for a gesture." : "Connect motion-capable AirPods to this Mac.").foregroundStyle(.secondary)
                    }
                }
                Toggle("Head gestures", isOn: $settings.settings.airPodsGesturesEnabled).disabled(!airPods.isSupported)
                if settings.settings.trainingMode { Text("Training mode: gestures are shown but not executed.").font(.caption).foregroundStyle(.orange) }
                Text("Battery level is not available through public APIs and is not shown.").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var serverRow: some View {
        HStack(alignment: .top, spacing: 12) {
            switch devices.serverState {
            case .listening(let port):
                StatusDot(tone: .good).padding(.top, 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Watch server").font(.body.weight(.medium))
                    Text("Listening on port \(port) · \(devices.addresses.map(\.address).joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                }
            case .failed(let m):
                StatusDot(tone: .bad).padding(.top, 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Watch server").font(.body.weight(.medium))
                    Text(m).font(.caption).foregroundStyle(.red)
                }
            default:
                StatusDot(tone: .neutral).padding(.top, 6)
                Text("Watch server starting…").font(.body.weight(.medium))
            }
            Spacer()
        }
    }

    private var airPodsTitle: String {
        switch airPods.status {
        case .unsupported: return "Unsupported"
        case .permissionDenied: return "No Permission"
        case .waitingForHeadphones: return "Disconnected"
        case .connected: return "Connected"
        case .streaming: return "Tracking"
        }
    }

    private var airPodsTone: StatusTone {
        switch airPods.status {
        case .connected, .streaming: return .good
        case .permissionDenied: return .bad
        default: return .neutral
        }
    }
}
