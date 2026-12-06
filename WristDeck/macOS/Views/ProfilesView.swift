import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ProfilesView: View {
    @EnvironmentObject private var profiles: ProfileManager
    @EnvironmentObject private var settings: SettingsStore
    @State private var selectedID: UUID?
    @State private var importError: String?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selectedID) {
                    ForEach(profiles.profiles) { p in
                        HStack {
                            Image(systemName: p.symbol).frame(width: 20)
                            Text(p.name)
                            Spacer()
                            if p.id == profiles.activeProfile.id { StatusDot(tone: .good).help("Active now") }
                            if p.id == settings.settings.defaultProfileID { Text("Default").font(.caption2).foregroundStyle(.secondary) }
                        }
                        .tag(p.id)
                        .contextMenu {
                            Button("Duplicate") { selectedID = profiles.duplicate(p.id)?.id }
                            Button("Use Now (Manual)") { profiles.selectManual(p.id) }
                            Button("Set as Default") { settings.settings.defaultProfileID = p.id }
                            if !p.isBuiltIn { Button("Delete", role: .destructive) { _ = profiles.delete(p.id) } }
                        }
                    }
                }
                Divider()
                HStack(spacing: 4) {
                    Button { selectedID = profiles.createProfile(named: profiles.uniqueName("New Profile")).id } label: { Image(systemName: "plus") }
                        .help("New profile")
                    Button {
                        if let id = selectedID { selectedID = profiles.duplicate(id)?.id }
                    } label: { Image(systemName: "plus.square.on.square") }
                        .help("Duplicate").disabled(selectedID == nil)
                    Button {
                        if let id = selectedID, profiles.delete(id) { selectedID = nil }
                    } label: { Image(systemName: "minus") }
                        .help("Delete").disabled(selectedID.flatMap { profiles.profile(withID: $0) }?.isBuiltIn ?? true)
                    Spacer()
                    Menu {
                        Button("Import Profiles…", action: importProfiles)
                        Button("Export Selected…") { export(ids: selectedID.map { [$0] }) }.disabled(selectedID == nil)
                        Button("Export All…") { export(ids: nil) }
                    } label: { Image(systemName: "square.and.arrow.up.on.square") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(minWidth: 200, idealWidth: 220, maxWidth: 280)

            Group {
                if let id = selectedID, let profile = profiles.profile(withID: id) {
                    ProfileEditor(profile: profile).id(profile.id)
                } else {
                    EmptyStateView(systemImage: "person.2.crop.square.stack", title: "Select a profile",
                                   message: "Profiles map Crown, Action Pad buttons and head gestures to actions, and can switch automatically with the frontmost app.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selectedID == nil { selectedID = profiles.activeProfile.id } }
        .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") { importError = nil }
        } message: { Text(importError ?? "") }
    }

    private func export(ids: [UUID]?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = ids?.count == 1 ? "\(profiles.profile(withID: ids![0])?.name ?? "Profile").wristdeck.json" : "WristDeck Profiles.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try profiles.exportData(ids: ids).write(to: url, options: .atomic) } catch { importError = error.localizedDescription }
    }

    private func importProfiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try profiles.importData(Data(contentsOf: url))
            selectedID = imported.first?.id
        } catch {
            importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// Edits a draft copy of a profile and saves on every change.
private struct ProfileEditor: View {
    @EnvironmentObject private var profiles: ProfileManager
    @EnvironmentObject private var settings: SettingsStore
    @State var profile: Profile
    @State private var picking: PickTarget?
    @State private var newBundleID = ""

    enum PickTarget: Identifiable {
        case crownCW, crownCCW, button(page: Int, index: Int), addButton(page: Int), head(HeadGesture), wrist(WristGesture)
        var id: String {
            switch self {
            case .crownCW: return "cw"
            case .crownCCW: return "ccw"
            case .button(let p, let i): return "b\(p)-\(i)"
            case .addButton(let p): return "add\(p)"
            case .head(let g): return "h\(g.rawValue)"
            case .wrist(let g): return "w\(g.rawValue)"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                conflictsCard
                crownCard
                buttonsCard
                gesturesCard
                appsCard
            }
            .padding(24)
        }
        .onChange(of: profile) { _, newValue in profiles.update(newValue) }
        .sheet(item: $picking) { target in
            ActionPicker(title: "Choose Action") { picked in
                if let picked { apply(picked, to: target) }
                picking = nil
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: profile.symbol).font(.title)
            VStack(alignment: .leading) {
                TextField("Name", text: $profile.name).font(.title.weight(.semibold)).textFieldStyle(.plain)
                HStack {
                    TextField("SF Symbol", text: $profile.symbol).font(.caption).textFieldStyle(.plain).frame(width: 200)
                    if profile.isBuiltIn { Text("Built-in").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer()
            if profile.isBuiltIn {
                Button("Reset to Default") {
                    profiles.resetBuiltIn(profile.id)
                    if let p = profiles.profile(withID: profile.id) { profile = p }
                }
            }
            Button(profiles.manualProfileID == profile.id ? "Using Manually" : "Use Now") { profiles.selectManual(profile.id) }
                .disabled(profiles.manualProfileID == profile.id)
            if profiles.manualProfileID != nil { Button("Automatic") { profiles.selectManual(nil) } }
        }
    }

    @ViewBuilder private var conflictsCard: some View {
        let conflicts = profiles.conflicts(in: profile) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        if !conflicts.isEmpty {
            Card("Review", systemImage: "exclamationmark.triangle") {
                ForEach(conflicts) { c in
                    HStack(alignment: .top) {
                        StatusDot(tone: c.severity == .error ? .bad : (c.severity == .warning ? .warning : .neutral)).padding(.top, 5)
                        Text(c.message).font(.callout)
                    }
                }
            }
        }
    }

    private var crownCard: some View {
        Card("Digital Crown", systemImage: "digitalcrown.horizontal.arrow.clockwise") {
            Picker("Mode", selection: Binding(get: { profile.crown.mode }, set: { profile.crown = CrownBinding(mode: $0) })) {
                ForEach(CrownMode.allCases) { m in Label(m.title, systemImage: m.symbol).tag(m) }
            }
            if profile.crown.mode.usesDirectionalActions {
                actionRow("Clockwise", profile.crown.clockwise) { picking = .crownCW }
                actionRow("Counter-clockwise", profile.crown.counterClockwise) { picking = .crownCCW }
                Text("Use configurable shortcuts for zoom, timeline scrubbing or app-specific parameters.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Scroll speed, acceleration and direction are set on the Apple Watch page.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var buttonsCard: some View {
        Card("Action Pad", systemImage: "square.grid.2x2", trailing: AnyView(Button("Add Page") {
            profile.buttonPages.append(ButtonPage(name: "Page \(profile.buttonPages.count + 1)", buttons: []))
        })) {
            ForEach(profile.buttonPages.indices, id: \.self) { pi in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("Page name", text: $profile.buttonPages[pi].name).textFieldStyle(.plain).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(profile.buttonPages[pi].buttons.count)/\(ButtonPage.maxButtons)").font(.caption).foregroundStyle(.secondary)
                        Button(role: .destructive) { profile.buttonPages.remove(at: pi) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).disabled(profile.buttonPages.count <= 1)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                        ForEach(profile.buttonPages[pi].buttons.indices, id: \.self) { bi in
                            let b = profile.buttonPages[pi].buttons[bi]
                            Button { picking = .button(page: pi, index: bi) } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: b.action.symbol).font(.title3)
                                    Text(b.action.name).font(.caption).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, minHeight: 54)
                            }
                            .buttonStyle(.bordered)
                            .contextMenu {
                                Button("Change Action…") { picking = .button(page: pi, index: bi) }
                                if bi > 0 { Button("Move Earlier") { profile.buttonPages[pi].buttons.swapAt(bi, bi - 1) } }
                                if bi < profile.buttonPages[pi].buttons.count - 1 { Button("Move Later") { profile.buttonPages[pi].buttons.swapAt(bi, bi + 1) } }
                                Button("Remove", role: .destructive) { profile.buttonPages[pi].buttons.remove(at: bi) }
                            }
                        }
                        if profile.buttonPages[pi].buttons.count < ButtonPage.maxButtons {
                            Button { picking = .addButton(page: pi) } label: {
                                Label("Add", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 54)
                            }
                            .buttonStyle(.bordered)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                if pi < profile.buttonPages.count - 1 { Divider() }
            }
            Text("Right-click a button to reorder or remove it.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var gesturesCard: some View {
        Card("Head Gestures (AirPods)", systemImage: "airpodspro") {
            ForEach(profile.headGestures.indices, id: \.self) { i in
                let b = profile.headGestures[i]
                HStack {
                    Toggle("", isOn: $profile.headGestures[i].isEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    Label(b.gesture.title, systemImage: b.gesture.symbol).frame(width: 170, alignment: .leading)
                    if b.gesture.isExperimental { ExperimentalBadge() }
                    Spacer()
                    Button { picking = .head(b.gesture) } label: {
                        Label(b.action.name, systemImage: b.action.symbol)
                    }
                }
                .help(b.gesture.explanation)
            }
            Divider()
            Text("Wrist Gestures (Watch)").font(.subheadline.weight(.semibold))
            ForEach(profile.wristGestures.indices, id: \.self) { i in
                let b = profile.wristGestures[i]
                HStack {
                    Toggle("", isOn: $profile.wristGestures[i].isEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    Text(b.gesture.title).frame(width: 170, alignment: .leading)
                    ExperimentalBadge()
                    Spacer()
                    Button { picking = .wrist(b.gesture) } label: { Label(b.action.name, systemImage: b.action.symbol) }
                }
            }
        }
    }

    private var appsCard: some View {
        Card("Automatic Activation", systemImage: "app.badge.checkmark") {
            Text("This profile activates when one of these apps is frontmost (matched by bundle identifier).")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(profile.appBundleIDs, id: \.self) { id in
                HStack {
                    AppIconView(bundleID: id)
                    Text(appName(id)).frame(width: 160, alignment: .leading)
                    Text(id).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) { profile.appBundleIDs.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            HStack {
                Menu("Add Running App") {
                    ForEach(runningApps(), id: \.0) { id, name in
                        Button(name) { assign(id) }
                    }
                }
                .fixedSize()
                Button("Choose App…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.application]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier { assign(id) }
                }
                TextField("or bundle identifier", text: $newBundleID).frame(width: 220)
                    .onSubmit { assign(newBundleID); newBundleID = "" }
            }
        }
    }

    private func assign(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !profile.appBundleIDs.contains(trimmed) else { return }
        profiles.assign(bundleID: trimmed, to: profile.id)
        if let p = profiles.profile(withID: profile.id) { profile = p }
    }

    private func runningApps() -> [(String, String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .filter { $0.0 != Bundle.main.bundleIdentifier }
            .sorted { $0.1 < $1.1 }
    }

    private func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return "Not installed" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func actionRow(_ title: String, _ action: ActionDefinition, pick: @escaping () -> Void) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Button(action: pick) { Label(action.name, systemImage: action.symbol) }
        }
    }

    private func apply(_ action: ActionDefinition, to target: PickTarget) {
        switch target {
        case .crownCW: profile.crown.clockwise = action
        case .crownCCW: profile.crown.counterClockwise = action
        case .button(let p, let i): profile.buttonPages[p].buttons[i].action = action
        case .addButton(let p):
            if profile.buttonPages[p].buttons.count < ButtonPage.maxButtons {
                profile.buttonPages[p].buttons.append(ActionButton(action: action))
            }
        case .head(let g):
            if let i = profile.headGestures.firstIndex(where: { $0.gesture == g }) { profile.headGestures[i].action = action }
        case .wrist(let g):
            if let i = profile.wristGestures.firstIndex(where: { $0.gesture == g }) { profile.wristGestures[i].action = action }
        }
    }
}

private struct AppIconView: View {
    let bundleID: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
        } else {
            Image(systemName: "questionmark.app").frame(width: 18, height: 18).foregroundStyle(.secondary)
        }
    }
}
