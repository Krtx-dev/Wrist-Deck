import SwiftUI
import UniformTypeIdentifiers
import WristDeckCore

struct ProfilesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?
    @State private var importing = false
    @State private var exporting: DataFile?
    @State private var error: String?
    @State private var resetting = false
    var body: some View {
        @Bindable var model = model
        HSplitView {
            List(selection: $selection) {
                Section { Toggle("Switch with the active app", isOn: $model.config.preferences.automaticProfiles)
                    Picker("Use", selection: $model.profileOverride) { Text("Automatic").tag(UUID?.none); ForEach(model.config.profiles) { Text($0.name).tag(UUID?.some($0.id)) } } }
                Section("Profiles") { ForEach(model.config.profiles) { p in
                    HStack { Label(p.name, systemImage: p.symbol); Spacer(); if model.activeProfile?.id == p.id { Text("Active").font(.callout).foregroundStyle(.green) } }.tag(p.id)
                        .contextMenu { Button("Duplicate") { duplicate(p) }; Button("Export…") { export(p) }; Button("Delete", role: .destructive) { remove(p.id) }.disabled(p.id == model.config.generalProfileID) }
                } }
            }.frame(minWidth: 240, idealWidth: 270, maxWidth: 340)
            Group { if let i = model.config.profiles.firstIndex(where: { $0.id == selection }) { ProfileDetail(id: model.config.profiles[i].id).id(selection) } else { ContentUnavailableView("Choose a profile", systemImage: "square.stack") } }.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar { ToolbarItemGroup {
            Button { let p = AppProfile(name: "New Profile", symbol: "app"); model.config.profiles.append(p); selection = p.id } label: { Label("Add Profile", systemImage: "plus") }
            Menu {
                Button("Duplicate") { if let p = current { duplicate(p) } }.disabled(current == nil); Button("Delete", role: .destructive) { if let s = selection { remove(s) } }.disabled(selection == nil || selection == model.config.generalProfileID)
                Divider(); Button("Import…") { importing = true }; Button("Export…") { if let p = current { export(p) } }.disabled(current == nil); Divider(); Button("Restore Default Profiles…") { resetting = true }
            } label: { Label("More", systemImage: "ellipsis.circle") }
        } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            guard case .success(let u) = r else { return }; let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            do { let p = try ProfileDocument.importProfile(Data(contentsOf: u), gestures: model.config.gestures, validator: model.config.validator); model.config.profiles.append(p); selection = p.id } catch { self.error = error.localizedDescription }
        }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }), document: exporting, contentType: .json, defaultFilename: (current?.name ?? "Profile") + ".wristdeck") { _ in }
        .alert("Couldn’t import the profile", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
        .confirmationDialog("Restore the default profiles?", isPresented: $resetting) { Button("Restore Defaults", role: .destructive) { restore() } } message: { Text("Changes to profiles and gestures are lost. Paired devices and settings stay.") }
        .onAppear { if selection == nil { selection = model.config.profiles.first?.id } }
    }
    private var current: AppProfile? { model.config.profiles.first { $0.id == selection } }
    private func duplicate(_ p: AppProfile) { let d = p.duplicated(); model.config.profiles.append(d); selection = d.id }
    private func remove(_ id: UUID) { if model.profileOverride == id { model.profileOverride = nil }; model.config.deleteProfile(id); selection = model.config.generalProfileID }
    private func export(_ p: AppProfile) { selection = p.id; exporting = (try? ProfileDocument(profile: p, gestures: model.config.gestures).encoded()).map(DataFile.init) }
    /// Default mappings refer to default gestures, so both are restored together.
    private func restore() { let d = WristDeckConfiguration.makeDefault(); model.profileOverride = nil; var c = model.config; c.gestures = d.gestures; c.modeMappings = d.modeMappings; c.combinations = []; c.profiles = d.profiles; c.generalProfileID = d.generalProfileID; model.config = c; selection = d.generalProfileID }
}
struct DataFile: FileDocument {
    static let readableContentTypes = [UTType.json]; var data: Data
    init(data: Data) { self.data = data }
    init(configuration c: ReadConfiguration) throws { data = c.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct ProfileDetail: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    private var p: Binding<AppProfile> { Binding(get: { model.config.profiles.first { $0.id == id } ?? AppProfile(name: "", symbol: "app") }, set: { v in if let i = model.config.profiles.firstIndex(where: { $0.id == id }) { model.config.profiles[i] = v } }) }
    var body: some View {
        let v = p.wrappedValue
        Form {
            Section { TextField("Name", text: p.name); Picker("Crown", selection: p.crown) { ForEach(CrownFunction.allCases) { Text($0.title).tag($0) } } } footer: { Text("The Digital Crown works while WristDeck is open on Apple Watch.") }
            if id != model.config.generalProfileID {
                Section("Activates with") {
                    ForEach(v.bundleIDs, id: \.self) { b in LabeledContent { Button("Remove") { p.wrappedValue.bundleIDs.removeAll { $0 == b } } } label: { Text(name(b)); if !MediaController.installed(b) { Text("Not installed") } } }
                    Button("Add App…") { let o = NSOpenPanel(); o.allowedContentTypes = [.application]; o.directoryURL = URL(filePath: "/Applications"); if o.runModal() == .OK, let u = o.url, let b = Bundle(url: u)?.bundleIdentifier, !v.bundleIDs.contains(b) { p.wrappedValue.bundleIDs.append(b) } }
                }
            }
            Section {
                ForEach(model.config.gestures.filter { $0.isEnabled && !$0.kind.isHead }) { g in
                    let custom = v.gestureActions[g.id] != nil
                    HStack(alignment: .firstTextBaseline) {
                        ActionEditor(label: g.name, action: Binding(get: { v.gestureActions[g.id] ?? g.action }, set: { p.wrappedValue.gestureActions[g.id] = $0 }))
                        Button("Use default", systemImage: "arrow.uturn.backward") { p.wrappedValue.gestureActions[g.id] = nil }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Use the gesture’s usual action").disabled(!custom).opacity(custom ? 1 : 0)
                    }
                }
            } header: { Text("Gestures") } footer: { Text("Presentation and Media modes use their own actions, whichever app is active.") }
            Section("Shortcuts on Watch and iPhone") {
                ForEach(p.shortcuts) { $s in VStack(alignment: .trailing) {
                    HStack { Image(systemName: s.symbol).frame(width: 22); TextField("Title", text: $s.title).labelsHidden(); Button("Remove", systemImage: "minus.circle") { p.wrappedValue.shortcuts.removeAll { $0.id == s.id } }.labelStyle(.iconOnly).buttonStyle(.borderless) }
                    ActionEditor(label: "Action", action: $s.action) } }
                    .onMove { p.wrappedValue.shortcuts.move(fromOffsets: $0, toOffset: $1) }
                Button("Add Shortcut") { p.wrappedValue.shortcuts.append(.init("New Shortcut", "bolt", .system(.missionControl))) }.disabled(v.shortcuts.count >= 24)
            }
        }.formStyle(.grouped)
    }
    private func name(_ b: String) -> String { NSWorkspace.shared.urlForApplication(withBundleIdentifier: b).map { FileManager.default.displayName(atPath: $0.path) } ?? b }
}

struct SequencesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?
    var body: some View {
        @Bindable var model = model
        HSplitView {
            List(selection: $selection) { ForEach(model.config.sequences) { s in Label(s.name, systemImage: s.symbol).tag(s.id).contextMenu { Button("Delete", role: .destructive) { remove(s.id) } } } }.frame(minWidth: 220, idealWidth: 250, maxWidth: 320)
            Group { if let i = model.config.sequences.firstIndex(where: { $0.id == selection }) { SequenceDetail(id: model.config.sequences[i].id).id(selection) } else { ContentUnavailableView("No sequence selected", systemImage: "list.number", description: Text("A sequence runs several actions in order from one gesture or shortcut.")) } }.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar { ToolbarItemGroup { Button { let s = ActionSequence(name: "New Sequence", steps: [.init(action: .system(.missionControl))]); model.config.sequences.append(s); selection = s.id } label: { Label("Add Sequence", systemImage: "plus") }
            Button { if let s = selection { remove(s) } } label: { Label("Delete Sequence", systemImage: "trash") }.disabled(selection == nil) } }
        .onAppear { if selection == nil { selection = model.config.sequences.first?.id } }
    }
    private func remove(_ id: UUID) { model.cancelSequence(); model.config.sequences.removeAll { $0.id == id }; selection = model.config.sequences.first?.id }
}
struct SequenceDetail: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    @State private var preview = false
    private var s: Binding<ActionSequence> { Binding(get: { model.config.sequences.first { $0.id == id } ?? ActionSequence(name: "") }, set: { v in if let i = model.config.sequences.firstIndex(where: { $0.id == id }) { model.config.sequences[i] = v } }) }
    private var problem: String? { do { try model.config.validator.validate(s.wrappedValue); return nil } catch { return error.errorDescription } }
    var body: some View {
        let v = s.wrappedValue, running = model.runningSequence?.id == id
        Form {
            Section { TextField("Name", text: s.name)
                HStack {
                    if running { Button("Cancel") { model.cancelSequence() } } else { Button("Run Now") { model.runSequence(v) }.buttonStyle(.borderedProminent).disabled(problem != nil || model.isPaused) }
                    Button("Preview") { preview.toggle() }; Spacer()
                    if let problem { Text(problem).foregroundStyle(.orange) } else if model.isPaused { Text("Input is paused").foregroundStyle(.orange) }
                }
                if preview { Text(v.steps.map { ($0.delay > 0 ? "wait \($0.delay.formatted()) s, " : "") + model.title(of: $0.action) }.joined(separator: ", then ")).foregroundStyle(.secondary) }
            }
            Section("Steps") {
                ForEach(Array(v.steps.enumerated()), id: \.element.id) { i, step in
                    HStack(alignment: .top) {
                        Image(systemName: running && model.runningSequence?.step == i ? "play.circle.fill" : "\(min(i + 1, 50)).circle").foregroundStyle(running && model.runningSequence?.step == i ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        VStack { ActionEditor(label: "Action", action: binding(step.id).action, insideSequence: true); Stepper("Wait \(step.delay.formatted(.number.precision(.fractionLength(1)))) s first", value: binding(step.id).delay, in: 0...30, step: 0.1) }
                        VStack { Button("Move Up", systemImage: "chevron.up") { s.wrappedValue.steps.swapAt(i, i - 1) }.disabled(i == 0); Button("Move Down", systemImage: "chevron.down") { s.wrappedValue.steps.swapAt(i, i + 1) }.disabled(i == v.steps.count - 1); Button("Remove", systemImage: "minus.circle") { s.wrappedValue.steps.remove(at: i) } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                Button("Add Step") { s.wrappedValue.steps.append(.init(action: .system(.missionControl), delay: 0.5)) }.disabled(v.steps.count >= ActionSequence.maximumSteps)
            }
        }.formStyle(.grouped)
    }
    private func binding(_ sid: UUID) -> Binding<ActionSequence.Step> { Binding(get: { s.wrappedValue.steps.first { $0.id == sid } ?? .init(action: .none) }, set: { v in if let i = s.wrappedValue.steps.firstIndex(where: { $0.id == sid }) { s.wrappedValue.steps[i] = v } }) }
}
