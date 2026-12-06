import SwiftUI

struct WatchSettingsView: View {
    @EnvironmentObject private var model: WatchAppModel
    @EnvironmentObject private var settings: WatchSettings
    @EnvironmentObject private var connection: WatchConnectionClient
    @State private var confirmUnpair = false

    var body: some View {
        List {
            Section("Feedback") {
                Toggle("Haptics", isOn: $settings.hapticsEnabled)
            }
            Section {
                VStack(alignment: .leading) {
                    Text("Sensitivity").font(.caption2)
                    Slider(value: $settings.pointer.sensitivity, in: 0.25...3, step: 0.25)
                }
                VStack(alignment: .leading) {
                    Text("Dead zone \(Int(settings.pointer.deadZoneDegrees))°").font(.caption2)
                    Slider(value: $settings.pointer.deadZoneDegrees, in: 1...12, step: 1)
                }
                VStack(alignment: .leading) {
                    Text("Smoothing").font(.caption2)
                    Slider(value: $settings.pointer.smoothing, in: 0...0.9, step: 0.1)
                }
                VStack(alignment: .leading) {
                    Text("Drift correction").font(.caption2)
                    Slider(value: $settings.pointer.driftCorrection, in: 0...0.5, step: 0.05)
                }
                Toggle("Invert horizontal", isOn: $settings.pointer.invertX)
                Toggle("Invert vertical", isOn: $settings.pointer.invertY)
                NavigationLink("Calibrate") { WristCalibrationView() }
            } header: {
                Text("Motion Pointer")
            } footer: {
                Text("Experimental. Pointer speed can also be tuned on the Mac.")
            }
            Section {
                Toggle("Wrist flicks", isOn: $settings.wristGesturesEnabled)
            } footer: {
                Text("Experimental. Also enable wrist gestures in WristDeck on the Mac.")
            }
            Section("Connection") {
                LabeledContent("Mac", value: connection.serverName ?? "—")
                LabeledContent("State", value: connection.state.title)
                if let l = connection.latencyMs {
                    LabeledContent("Round trip", value: String(format: "%.0f ms", l))
                }
                Button("Reconnect") { connection.retry() }
                Button("Unpair", role: .destructive) { confirmUnpair = true }
            }
            Section {
                Button("Reset Watch Settings") { settings.reset() }
            }
        }
        .navigationTitle("Settings")
        .onChange(of: settings.hapticsEnabled) { _, _ in model.applySettings() }
        .onChange(of: settings.pointer) { _, _ in model.applySettings() }
        .onChange(of: settings.wristGesturesEnabled) { _, _ in model.applySettings() }
        .confirmationDialog("Unpair from this Mac?", isPresented: $confirmUnpair) {
            Button("Unpair", role: .destructive) { connection.unpair() }
        } message: {
            Text("You will need a new pairing code to reconnect.")
        }
    }
}
