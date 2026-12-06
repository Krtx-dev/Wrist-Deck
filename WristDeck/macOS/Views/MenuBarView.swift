import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var router: InputEventRouter
    @EnvironmentObject private var devices: DeviceManager
    @EnvironmentObject private var airPods: AirPodsMotionService
    @EnvironmentObject private var profiles: ProfileManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("WristDeck").font(.headline)
                Spacer()
                StatusPill(text: router.isPaused ? "Paused" : (env.isArmed ? "Armed" : "Idle"),
                           tone: router.isPaused ? .warning : (env.isArmed ? .good : .neutral))
            }

            Button {
                router.togglePause()
            } label: {
                Label(router.isPaused ? "Resume All Input" : "Pause All Input", systemImage: router.isPaused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(router.isPaused ? .green : .orange)

            Divider()

            DeviceLine(symbol: "applewatch", title: "Apple Watch", status: watchStatus, tone: watchTone,
                       isOn: Binding(get: { settings.settings.watchInputEnabled }, set: { settings.settings.watchInputEnabled = $0 }))
            DeviceLine(symbol: "airpodspro", title: "AirPods", status: airPodsStatus, tone: airPodsTone,
                       isOn: Binding(get: { settings.settings.airPodsGesturesEnabled }, set: { settings.settings.airPodsGesturesEnabled = $0 }),
                       disabled: !airPods.isSupported)

            Divider()

            Picker("Profile", selection: Binding(get: { profiles.manualProfileID }, set: { profiles.selectManual($0) })) {
                Text("Automatic (\(profiles.resolve(bundleID: profiles.frontmostBundleID).name))").tag(UUID?.none)
                ForEach(profiles.profiles) { p in Text(p.name).tag(UUID?.some(p.id)) }
            }
            .pickerStyle(.menu)

            if let rec = router.lastRecord {
                HStack(spacing: 6) {
                    StatusDot(tone: rec.outcome.tone)
                    Text("\(rec.input) → \(rec.outcome.summary)").font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    if rec.source == .simulator { SimulatedBadge() }
                }
            }

            Divider()

            HStack {
                Button("Open WristDeck") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private var watchStatus: String {
        if let s = devices.connectedWatch { return "\(s.device.name) · connected" }
        if case .failed = devices.serverState { return "Server error" }
        return devices.pairing.devices.isEmpty ? "Not paired" : "Not connected"
    }
    private var watchTone: StatusTone {
        if case .failed = devices.serverState { return .bad }
        return devices.connectedWatch != nil ? .good : .neutral
    }
    private var airPodsStatus: String {
        switch airPods.status {
        case .unsupported: return "Not supported on this Mac"
        case .permissionDenied: return "Motion access denied"
        case .waitingForHeadphones: return "No compatible headphones"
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

private struct DeviceLine: View {
    let symbol: String
    let title: String
    let status: String
    let tone: StatusTone
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                HStack(spacing: 4) {
                    StatusDot(tone: tone)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(disabled)
                .accessibilityLabel("\(title) input enabled")
        }
    }
}
