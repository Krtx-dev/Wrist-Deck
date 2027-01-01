import SwiftUI
import WristDeckCore

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var kind: ActivityEntry.Kind?
    @State private var search = ""
    @State private var exporting: DataFile?
    @State private var developer = false
    private var shown: [ActivityEntry] { model.log.entries.filter { (kind == nil || $0.kind == kind) && (search.isEmpty || "\($0.title) \($0.detail) \($0.device ?? "")".localizedCaseInsensitiveContains(search)) } }
    var body: some View {
        VStack(spacing: 0) {
            HStack { Picker("Show", selection: $kind) { Text("Everything").tag(ActivityEntry.Kind?.none); ForEach(ActivityEntry.Kind.allCases, id: \.self) { Text($0.title).tag(ActivityEntry.Kind?.some($0)) } }.fixedSize(); Spacer(); Toggle("Developer details", isOn: $developer) }.padding(10)
            if developer { DeveloperPanel().padding([.horizontal, .bottom], 10) }
            Table(shown) {
                TableColumn("Time") { Text($0.date, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.secondary) }.width(90)
                TableColumn("Event") { e in Label { Text(e.title + (e.isSimulated ? " (simulated)" : "")) } icon: { Image(systemName: e.kind.symbol).foregroundStyle(e.kind == .failure ? .orange : .secondary) } }.width(min: 180, ideal: 240)
                TableColumn("Details") { Text($0.detail).foregroundStyle(.secondary) }
                TableColumn("Device") { Text($0.device ?? "").foregroundStyle(.secondary) }.width(130)
            }.overlay { if shown.isEmpty { ContentUnavailableView("Nothing yet", systemImage: "list.bullet.rectangle", description: Text("Connections, gestures and actions are listed here.")) } }
        }
        .searchable(text: $search, prompt: "Activity")
        .toolbar { ToolbarItemGroup { Button { exporting = (try? model.exportDiagnostics()).map(DataFile.init) } label: { Label("Export Diagnostics", systemImage: "square.and.arrow.up") }.help("Leaves out names, text, addresses and file paths"); Button { model.log.clear() } label: { Label("Clear", systemImage: "trash") } } }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }), document: exporting, contentType: .json, defaultFilename: "WristDeck Diagnostics") { _ in }
    }
}
struct DeveloperPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let s = model.hub.snapshot()
            GroupBox { Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                GridRow { ForEach(["Source", "Rate", "Received", "Lost", "Late", "Last confidence", "State"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                ForEach(InputSource.allCases) { x in let t = s.status[x] ?? .init()
                    GridRow { Text(x.title + (t.isSimulated && t.received > 0 ? " (simulated)" : "")); Text(t.sampleRate > 0 ? "\(Int(t.sampleRate.rounded())) Hz" : "–"); Text("\(t.received)"); Text(t.lossFraction.formatted(.percent.precision(.fractionLength(1)))); Text("\(t.stale)"); Text(t.confidence > 0 ? "\(Int(t.confidence * 100))%" : "–"); Text(s.live.contains(x) ? "Live" : "Silent") } }
                Divider()
                GridRow { Text("Processing"); Text(s.processingMicroseconds > 0 ? "\(Int(s.processingMicroseconds)) µs per batch" : "–").gridCellColumns(3); Text("Accessibility"); Text(model.isTrusted ? "Allowed" : "Not allowed").gridCellColumns(2) }
                GridRow { Text("Listener"); Text(listener).gridCellColumns(3); Text("Round trip"); Text(model.devices.compactMap { d in d.latency.map { "\(d.info.kind == .watch ? "Watch" : "iPhone") \(Int($0)) ms" } }.joined(separator: ", ")).gridCellColumns(2) }
            }.monospacedDigit().padding(6).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
    private var listener: String { switch model.listener { case .ready(let p): "Port \(p)"; case .failed(let e): e; case .stopped: "Stopped" } }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var resetting = false
    var body: some View {
        @Bindable var model = model
        Form {
            Section("Safety") {
                LabeledContent { KeyRecorder(combo: model.config.preferences.emergencyStop) { if !$0.modifiers.isEmpty { model.config.preferences.emergencyStop = $0 } } } label: { Text("Stop everything"); Text(model.hotKeyWorks ? "Works in every app. Include at least one modifier key." : "Another app is using this shortcut. Choose a different one.").foregroundStyle(model.hotKeyWorks ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)) }
            }
            Section("General") {
                Toggle("Open at login", isOn: $model.launchesAtLogin); Toggle("Show on-screen feedback", isOn: $model.config.preferences.overlayEnabled); Toggle("Haptic feedback on devices", isOn: $model.config.preferences.hapticsEnabled)
            }
            Section("iPhone trackpad") { SliderRow(title: "Tracking speed", value: $model.config.preferences.trackpadSensitivity, range: 0.3...3); SliderRow(title: "Scrolling speed", value: $model.config.preferences.scrollSensitivity, range: 0.3...3); Toggle("Natural scrolling", isOn: $model.config.preferences.naturalScrolling) }
            Section("Permissions") {
                permission("Accessibility", "Moves the pointer, presses keys and arranges windows.", model.isTrusted, "Privacy_Accessibility") { model.requestAccessibility() }
                permission("Motion", "Reads head movement from AirPods.", model.headphones.isAuthorised == true, "Privacy_Motion") { model.startHeadphones() }
                permission("Local Network", "Lets your iPhone find this Mac. macOS shows the current setting there.", nil, "Privacy_LocalNetwork") {}
            }
            Section { Toggle("Keep a diagnostic log on this Mac", isOn: $model.config.preferences.diagnosticLogging); Button("Clear Diagnostic Data") { model.log.clear() }
                Button("Reset All Settings…", role: .destructive) { resetting = true } } header: { Text("Privacy") } footer: { Text("WristDeck has no servers and no accounts. Motion and settings stay on your devices. Text typed from your iPhone is never logged.") }
        }.formStyle(.grouped)
        .confirmationDialog("Reset all settings?", isPresented: $resetting) { Button("Reset", role: .destructive) { model.resetSettings() } } message: { Text("Gestures, profiles, sequences and calibration return to their defaults. Paired devices stay paired.") }
    }
    private func permission(_ t: String, _ why: String, _ on: Bool?, _ pane: String, _ ask: @escaping () -> Void) -> some View {
        LabeledContent { HStack { if on == true { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else if on == false { Button("Allow…", action: ask) }; Button("Open Settings") { AppModel.openSettings(pane) } } } label: { Text(t); Text(why) }
    }
}
