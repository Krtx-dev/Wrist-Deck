import SwiftUI
import WristDeckCore

struct GestureStudioView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?
    @State private var search = ""
    @State private var filter = Filter.all
    @State private var sheet: Sheet?
    enum Filter: String, CaseIterable, Identifiable { case all = "All", on = "On", conflicts = "Conflicts"; var id: String { rawValue } }
    enum Sheet: String, Identifiable { case test, combinations; var id: String { rawValue } }
    private var conflicts: [GestureConflict] { GestureConflict.detect(in: model.config.gestures) }
    private func shown(_ s: InputSource) -> [GestureDefinition] {
        let bad = Set(conflicts.flatMap { [$0.a, $0.b] })
        return model.config.gestures.filter { g in g.source == s && (search.isEmpty || g.name.localizedCaseInsensitiveContains(search) || model.title(of: g.action).localizedCaseInsensitiveContains(search)) && (filter == .all || filter == .on && g.isEnabled || filter == .conflicts && bad.contains(g.id)) }
    }
    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                Picker("Show", selection: $filter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(10)
                List(selection: $selection) {
                    ForEach(InputSource.allCases) { s in let list = shown(s); if !list.isEmpty { Section(s.title) { ForEach(list) { g in row(g).tag(g.id) } } } }
                }
            }.frame(minWidth: 250, idealWidth: 290, maxWidth: 380)
            Group {
                if let i = model.config.gestures.firstIndex(where: { $0.id == selection }) { GestureDetail(id: model.config.gestures[i].id, conflicts: conflicts, test: { sheet = .test }).id(selection) }
                else { ContentUnavailableView("Choose a gesture", systemImage: "hand.wave", description: Text("Select a gesture to change what it does and how easily it responds.")) }
            }.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Gestures and actions")
        .toolbar {
            ToolbarItemGroup {
                Menu { ForEach(InputSource.allCases) { s in Menu(s.title) { ForEach(GestureKind.allCases.filter { $0.sources.contains(s) }) { k in Button(k.title) { add(k, s) } } } } } label: { Label("Add Gesture", systemImage: "plus") }
                Button { sheet = .test } label: { Label("Test Gestures", systemImage: "scope") }.help("Try gestures without running their actions")
                Button { sheet = .combinations } label: { Label("Combinations", systemImage: "link") }.help("Run an action when two gestures happen in order")
            }
        }
        .sheet(item: $sheet) { s in if s == .test { GestureTester() } else { CombinationsView() } }
        .onAppear { if selection == nil { selection = model.config.gestures.first?.id } }
    }
    private func add(_ k: GestureKind, _ s: InputSource) { let g = GestureDefinition(kind: k, source: s, action: .none); model.config.gestures.append(g); filter = .all; selection = g.id }
    private func row(_ g: GestureDefinition) -> some View {
        HStack { Image(systemName: g.symbol).frame(width: 22).foregroundStyle(g.isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)); VStack(alignment: .leading) { Text(g.name); Text(g.isEnabled ? model.title(of: g.action) : "Off").font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(); if conflicts.contains(where: { $0.a == g.id || $0.b == g.id }) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("Conflict") } }
            .contextMenu { Button("Duplicate") { duplicate(g) }; Button("Delete", role: .destructive) { model.config.deleteGesture(g.id) } }
    }
    private func duplicate(_ g: GestureDefinition) { var c = g; c.id = UUID(); c.name += " Copy"; c.isEnabled = false; model.config.gestures.append(c); selection = c.id }
}

struct GestureDetail: View {
    @Environment(AppModel.self) private var model
    let id: UUID, conflicts: [GestureConflict], test: () -> Void
    @State private var training = false
    private var g: Binding<GestureDefinition> { Binding(get: { model.config.gestures.first { $0.id == id } ?? GestureDefinition(kind: .flickLeft, source: .watch, action: .none) }, set: { v in if let i = model.config.gestures.firstIndex(where: { $0.id == id }) { model.config.gestures[i] = v } }) }
    private static let symbols = ["arrow.left", "arrow.right", "arrow.up", "arrow.down", "arrow.clockwise", "arrow.counterclockwise", "hand.wave", "hand.raised", "star", "bolt", "play.fill", "forward.fill", "backward.fill", "macwindow", "magnifyingglass", "scope"]
    var body: some View {
        let v = g.wrappedValue, k = v.kind
        Form {
            Section {
                HStack(spacing: 20) { GestureIllustration(kind: k).frame(width: 110, height: 90); VStack(alignment: .leading, spacing: 4) { Text(k.title).font(.title2.weight(.semibold)); Text(k.guidance).foregroundStyle(.secondary) } }
                ForEach(conflicts.filter { $0.a == id || $0.b == id }) { Label($0.reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                Toggle("On", isOn: g.isEnabled); TextField("Name", text: g.name)
                Picker("Icon", selection: g.symbol) { ForEach(Array(Set(Self.symbols + [v.symbol, k.symbol])).sorted(), id: \.self) { Image(systemName: $0).tag($0) } }
                Picker("Device", selection: g.source) { ForEach(k.sources) { Text($0.title).tag($0) } }
            }
            Section("Action") {
                ActionEditor(label: "Usually", action: g.action)
                ForEach([ControlMode.presentation, .media]) { m in if v.modes.contains(m) { ActionEditor(label: "In \(m.title)", action: mapping(m)) } }
                LabeledContent("In a specific app") { Button("Edit Profiles") { Navigation.shared.selection = .profiles } }
            }
            Section("Active in") { ForEach(ControlMode.allCases.filter { $0 != .off }) { m in
                Toggle(m.title, isOn: Binding(get: { v.modes.contains(m) }, set: { on in if on { g.wrappedValue.modes.insert(m) } else { g.wrappedValue.modes.remove(m) } }))
            }; if v.modes.contains(.airMouse), k.axis == .yaw || k.axis == .pitch, !k.isHead { Text("Moving the cursor can look like this gesture.").foregroundStyle(.orange) } }
            Section("Recognition") {
                SliderRow(title: "Sensitivity", value: g.parameters.sensitivity, range: 0.5...2)
                if k.pattern == .hold, k != .steadyHold { SliderRow(title: "Angle", value: Binding(get: { v.parameters.threshold.degrees }, set: { g.wrappedValue.parameters.threshold = $0.radians }), range: 8...70) { "\(Int($0))°" } }
                else { SliderRow(title: k == .steadyHold ? "Allowed movement" : "Speed needed", value: g.parameters.threshold, range: k == .steadyHold ? 0.05...0.4 : 0.4...9) { String(format: "%.2f rad/s", $0) } }
                SliderRow(title: "Confidence needed", value: g.parameters.minimumConfidence, range: 0.3...0.95)
                SliderRow(title: k.pattern == .hold ? "Hold for" : "Shortest", value: g.parameters.minimumDuration, range: 0.05...3) { String(format: "%.2f s", $0) }
                if k.pattern != .hold { SliderRow(title: "Longest", value: g.parameters.maximumDuration, range: 0.2...2.5) { String(format: "%.2f s", $0) } }
                SliderRow(title: "Wait before repeating", value: g.parameters.cooldown, range: 0.2...4) { String(format: "%.1f s", $0) }
            }
            Section { HStack { Button("Test…", action: test); Button("Learn from Examples…") { training = true }; Spacer(); Button("Reset") { g.wrappedValue.parameters = k.defaults } } }
        }.formStyle(.grouped).sheet(isPresented: $training) { TrainingView(gesture: g) }
    }
    private func mapping(_ m: ControlMode) -> Binding<WDAction> {
        Binding(get: { model.config.modeMappings.first { $0.gestureID == id && $0.mode == m }?.action ?? g.wrappedValue.action },
                set: { a in model.config.modeMappings.removeAll { $0.gestureID == id && $0.mode == m }; model.config.modeMappings.append(.init(gestureID: id, mode: m, action: a)) })
    }
}

/// Plays the movement on the device it belongs to.
struct GestureIllustration: View {
    let kind: GestureKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { t in
            let p = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2) / 2.2
            let v = reduceMotion ? 0.7 : wave(p), d = kind.direction == 0 ? 1 : kind.direction
            Image(systemName: kind.isHead ? "person.fill" : "applewatch").font(.system(size: 52, weight: .light)).foregroundStyle(.primary)
                .rotationEffect(.degrees(kind.axis == .roll ? v * 32 * d : 0))
                .offset(x: kind.axis == .yaw ? -v * 24 * d : 0, y: kind.axis == .pitch ? -v * 18 * d : 0).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.accessibilityHidden(true)
    }
    private func wave(_ p: Double) -> Double {
        switch kind.pattern {
        case .pulse: p < 0.18 ? sin(p / 0.18 * .pi / 2) : p < 0.45 ? cos((p - 0.18) / 0.27 * .pi / 2) : 0
        case .hold: kind == .steadyHold ? 0 : p < 0.2 ? p / 0.2 : p < 0.7 ? 1 : max(0, 1 - (p - 0.7) / 0.15)
        case .oscillation(let n): p < 0.6 ? sin(p / 0.6 * .pi * Double(n)) * (n == 2 ? max(0, sin(p / 0.6 * .pi)) : 1) : 0
        case .repeated: p < 0.6 ? abs(sin(p / 0.6 * .pi * 2)) : 0
        }
    }
}

struct GestureTester: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Test Gestures").font(.title2.weight(.semibold))
            Text("Make a gesture on any connected device. Nothing runs while this window is open, and gestures from every mode are recognised.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                let s = model.hub.snapshot()
                HStack(spacing: 18) { ForEach(InputSource.allCases) { x in Label(x.title, systemImage: x.symbol).foregroundStyle(s.live.contains(x) ? (s.status[x]?.isTrackingGesture == true ? AnyShapeStyle(.tint) : AnyShapeStyle(.green)) : AnyShapeStyle(.tertiary)) } }
            }
            List { if model.testEvents.isEmpty { Text("Waiting for a gesture").foregroundStyle(.secondary) }
                ForEach(model.testEvents) { e in HStack { Label(model.config.gestures.first { $0.id == e.gestureID }?.name ?? e.kind.title, systemImage: e.kind.symbol); Spacer(); if e.isSimulated { Text("Simulated").foregroundStyle(.orange) }; Text("\(Int(e.confidence * 100))%").monospacedDigit().foregroundStyle(.secondary) } } }.frame(height: 230)
            HStack { Menu("Simulate") { ForEach(InputSource.allCases) { s in Button(s.title) { model.startSimulation(s) } }; Divider(); Button("Stop Simulation") { model.stopSimulation() }.disabled(model.simulating == nil) }.fixedSize(); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 480).onAppear { model.setTesting(true) }.onDisappear { model.setTesting(false); model.stopSimulation() }
    }
}

struct TrainingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var gesture: GestureDefinition
    @State private var trainer: GestureTrainer?
    @State private var recording = false
    @State private var message = ""
    private var count: Int { trainer?.peaks.count ?? 0 }
    var body: some View {
        VStack(spacing: 18) {
            GestureIllustration(kind: gesture.kind).frame(width: 140, height: 100)
            Text("Learn from Examples").font(.title2.weight(.semibold))
            Text("Record the gesture at least three times. WristDeck measures the speed and length of your movement and suggests settings.").multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { ForEach(0..<max(3, count), id: \.self) { Image(systemName: $0 < count ? "checkmark.circle.fill" : "circle").foregroundStyle($0 < count ? .green : .secondary) } }.accessibilityElement().accessibilityLabel("\(count) examples recorded")
            Button(recording ? "Move now…" : "Record Example") { record() }.buttonStyle(.borderedProminent).controlSize(.large).disabled(recording)
            Text(message).foregroundStyle(.secondary).frame(minHeight: 20)
            HStack { Button("Cancel", role: .cancel) { dismiss() }; Button("Use Suggested Settings") { if var p = trainer?.suggestion { p.minimumConfidence = gesture.parameters.minimumConfidence; gesture.parameters = p }; dismiss() }.disabled(trainer?.suggestion == nil) }
        }.padding(28).frame(width: 420).onAppear { trainer = GestureTrainer(kind: gesture.kind); model.setTesting(true) }.onDisappear { model.setTesting(false) }
    }
    private func record() {
        let s = gesture.source; guard model.hub.snapshot().live.contains(s) else { message = "No motion from \(s.title). Open WristDeck on it first."; return }
        recording = true; message = ""; model.hub.startRecording(s)
        Task { try? await Task.sleep(for: .seconds(2)); let r = model.hub.stopRecording(); recording = false
            guard let f = r.samples.first, trainer?.addExample(r.samples, mount: r.mount, neutral: Orientation(sample: f, mount: r.mount)) == true else { message = "That movement was too small. Try again."; return }
            message = count < 3 ? "Good. \(3 - count) more." : "Ready. Record more, or use the suggestion." }
    }
}

struct CombinationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Form {
                Section { Text("Run an action when one gesture follows another. The two can come from different devices, such as a wrist twist confirmed by a nod.").foregroundStyle(.secondary) }
                ForEach($model.config.combinations) { $c in Section {
                    gesture("First", $c.first); gesture("Then", $c.second)
                    SliderRow(title: "Within", value: $c.window, range: 0.5...5) { String(format: "%.1f s", $0) }
                    ActionEditor(label: "Action", action: $c.action); Toggle("On", isOn: $c.isEnabled)
                    Button("Delete", role: .destructive) { model.config.combinations.removeAll { $0.id == c.id } }
                } }
            }.formStyle(.grouped)
            HStack { Button("Add Combination") { if model.config.gestures.count > 1 { model.config.combinations.append(.init(first: model.config.gestures[4].id, second: model.config.gestures.first { $0.kind == .nod }?.id ?? model.config.gestures[0].id, action: .none)) } }.disabled(model.config.gestures.count < 5); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding()
        }.frame(width: 520, height: 520)
    }
    private func gesture(_ t: String, _ b: Binding<UUID>) -> some View { Picker(t, selection: b) { ForEach(model.config.gestures) { Text("\($0.name), \($0.source.title)").tag($0.id) } } }
}
