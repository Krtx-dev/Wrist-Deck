import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Binding var showOnboarding: Bool
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var profiles: ProfileManager
    @EnvironmentObject private var devices: DeviceManager
    @EnvironmentObject private var diagnostics: DiagnosticsManager
    @State private var confirmReset = false
    @State private var confirmPairingReset = false
    @State private var newBlocked = ""
    @State private var message: String?

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { settings.settings.launchAtLogin }, set: { env.setLaunchAtLogin($0) }))
                Text("Status: \(LaunchAtLogin.statusDescription)").font(.caption).foregroundStyle(.secondary)
                if let e = env.launchAtLoginError { Text(e).font(.caption).foregroundStyle(.red) }
                Picker("Default profile", selection: $settings.settings.defaultProfileID) {
                    Text("General").tag(UUID?.none)
                    ForEach(profiles.profiles) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Toggle("Switch profiles automatically with the frontmost app", isOn: $settings.settings.autoProfileSwitching)
                Button("Show Setup Guide…") { showOnboarding = true }
            }

            Section("Apple Watch") {
                Toggle("Accept input from Apple Watch", isOn: $settings.settings.watchInputEnabled)
                Toggle("Crown haptics", isOn: $settings.settings.crown.hapticsEnabled)
                ValueSlider(title: "Crown sensitivity", value: $settings.settings.crown.sensitivity, range: 0.1...5, format: { String(format: "%.1f×", $0) })
                Toggle("Reverse Crown direction", isOn: $settings.settings.crown.reversed)
                ValueSlider(title: "Mouse pointer speed", value: $settings.settings.pointerSpeed, range: 0.25...4, format: { String(format: "%.2f×", $0) })
            }

            Section("AirPods") {
                Toggle("Recognise head gestures", isOn: $settings.settings.airPodsGesturesEnabled)
                ValueSlider(title: "Head gesture sensitivity", value: $settings.settings.head.sensitivity, range: 0.4...2.5, format: { String(format: "%.1f×", $0) })
                ValueSlider(title: "Motion smoothing", value: $settings.settings.head.smoothing, range: 0...0.9, format: { String(format: "%.0f%%", $0 * 100) })
                ValueSlider(title: "Gesture cooldown", value: $settings.settings.head.cooldown, range: 0.3...3, format: { String(format: "%.1f s", $0) })
            }

            Section {
                Toggle("Emergency pause hotkey", isOn: $settings.settings.emergencyHotKeyEnabled)
                Picker("Hotkey", selection: $settings.settings.emergencyHotKey) {
                    ForEach(HotKeyChoice.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!settings.settings.emergencyHotKeyEnabled)
                if let e = env.hotKeyError { Text(e).font(.caption).foregroundStyle(.red) }
                ValueSlider(title: "Repeat guard", value: $settings.settings.repeatGuardMs, range: 50...1500, step: 50, format: { "\(Int($0)) ms" },
                            help: "Minimum time between two runs of the same button or gesture.")
                ValueSlider(title: "Minimum gesture confidence", value: $settings.settings.gestureConfidenceThreshold, range: 0.3...0.95, format: { String(format: "%.0f%%", $0 * 100) })
                VStack(alignment: .leading, spacing: 6) {
                    Text("Never execute input while these apps are frontmost")
                    ForEach(settings.settings.blockedAppBundleIDs, id: \.self) { id in
                        HStack {
                            Text(id).font(.callout.monospaced())
                            Spacer()
                            Button(role: .destructive) { settings.settings.blockedAppBundleIDs.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        TextField("Bundle identifier", text: $newBlocked)
                        Button("Add") {
                            let t = newBlocked.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty && !settings.settings.blockedAppBundleIDs.contains(t) { settings.settings.blockedAppBundleIDs.append(t) }
                            newBlocked = ""
                        }
                        Button("Add App…") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.application]
                            if panel.runModal() == .OK, let id = panel.url.flatMap({ Bundle(url: $0)?.bundleIdentifier }),
                               !settings.settings.blockedAppBundleIDs.contains(id) {
                                settings.settings.blockedAppBundleIDs.append(id)
                            }
                        }
                    }
                }
            } header: {
                Text("Safety")
            } footer: {
                Text("Lock Screen and scripts always ask for confirmation on the Mac. Watch commands are authenticated and only trigger actions configured here.")
            }

            Section("Data") {
                HStack {
                    Button("Export Profiles…") { exportProfiles() }
                    Button("Import Profiles…") { importProfiles() }
                }
                Button("Clear Diagnostic History") { diagnostics.clear(); message = "Diagnostic history cleared." }
                Button("Reset Pairing…", role: .destructive) { confirmPairingReset = true }
                Button("Reset All Settings…", role: .destructive) { confirmReset = true }
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                if let e = settings.lastSaveError { Text("Could not save settings: \(e)").font(.caption).foregroundStyle(.red) }
                Text("Settings are stored in ~/Library/Application Support/WristDeck. Session keys are in your login Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Privacy") {
                Text("WristDeck runs entirely on this Mac and your Watch. It has no accounts, analytics or telemetry, never uploads motion data, and keeps the diagnostic log in memory only.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset all settings to defaults?", isPresented: $confirmReset) {
            Button("Reset Settings", role: .destructive) { settings.resetToDefaults(); message = "Settings reset. Profiles, pairings and the script allowlist were kept." }
        }
        .confirmationDialog("Remove all paired Watches?", isPresented: $confirmPairingReset) {
            Button("Reset Pairing", role: .destructive) { devices.resetAllPairings(); message = "All pairings removed." }
        }
    }

    private func exportProfiles() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "WristDeck Profiles.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try profiles.exportData().write(to: url, options: .atomic); message = "Exported \(profiles.profiles.count) profiles." }
        catch { message = error.localizedDescription }
    }

    private func importProfiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { message = "Imported \(try profiles.importData(Data(contentsOf: url)).count) profiles." }
        catch { message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}
