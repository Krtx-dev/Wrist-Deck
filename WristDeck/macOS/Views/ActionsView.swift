import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ActionsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var query = ""
    @State private var editing: ActionDefinition?
    @State private var tab = 0

    private var catalog: ActionCatalog { ActionCatalog(custom: settings.settings.customActions) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PageHeader(title: "Actions", subtitle: "Everything WristDeck can do on this Mac. Assign actions to buttons and gestures in Profiles.")
                Spacer()
            }
            .padding([.horizontal, .top], 24)
            Picker("", selection: $tab) {
                Text("Library").tag(0)
                Text("Scripts Allowlist").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .padding(.bottom, 8)

            if tab == 0 { library } else { ScriptsAllowlistView() }
        }
        .sheet(item: $editing) { action in
            CustomActionEditor(action: action) { saved in
                if let saved {
                    if let i = settings.settings.customActions.firstIndex(where: { $0.id == saved.id }) {
                        settings.settings.customActions[i] = saved
                    } else {
                        settings.settings.customActions.append(saved)
                    }
                }
                editing = nil
            }
        }
    }

    private var library: some View {
        List {
            ForEach(catalog.grouped(query), id: \.0) { category, actions in
                Section {
                    ForEach(actions) { a in
                        ActionRow(action: a, isCustom: settings.settings.customActions.contains { $0.id == a.id }) {
                            editing = a
                        } onDelete: {
                            settings.settings.customActions.removeAll { $0.id == a.id }
                        }
                    }
                } header: {
                    Label(category.title, systemImage: category.symbol)
                }
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search actions")
        .toolbar {
            ToolbarItem {
                Button {
                    editing = ActionDefinition(name: "New Shortcut", symbol: "keyboard", kind: .keyShortcut(KeyShortcut(VK.a, [.command])))
                } label: { Label("New Custom Action", systemImage: "plus") }
            }
        }
    }
}

private struct ActionRow: View {
    let action: ActionDefinition
    let isCustom: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: action.symbol).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(action.name)
                    if action.needsConfirmation { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange).help("Requires confirmation on the Mac") }
                    if isCustom { Text("Custom").font(.caption2).foregroundStyle(.secondary) }
                }
                Text(action.kind.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if action.kind.requiresAccessibility {
                Image(systemName: "accessibility").foregroundStyle(.tertiary).help("Needs Accessibility permission")
            }
            if isCustom {
                Button("Edit", action: onEdit).buttonStyle(.borderless)
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }.buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Editor for user-defined actions: shortcuts, repeats, app launches, scripts and macros.
struct CustomActionEditor: View {
    @EnvironmentObject private var settings: SettingsStore
    @State var action: ActionDefinition
    let onDone: (ActionDefinition?) -> Void

    enum KindChoice: String, CaseIterable, Identifiable {
        case shortcut = "Keyboard Shortcut", repeatKey = "Repeated Key", app = "Open Application", script = "Run Approved Script", macro = "Macro"
        var id: String { rawValue }
    }

    @State private var choice: KindChoice = .shortcut
    @State private var shortcut = KeyShortcut(VK.a, [.command])
    @State private var repeatCount = 3
    @State private var bundleID = ""
    @State private var scriptID: UUID?
    @State private var macroSteps: [MacroStep] = []
    @State private var pickingMacroStep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                TextField("Name", text: $action.name)
                TextField("SF Symbol", text: $action.symbol)
                    .overlay(alignment: .trailing) { Image(systemName: action.symbol).padding(.trailing, 6).foregroundStyle(.secondary) }
                Picker("Type", selection: $choice) {
                    ForEach(KindChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                switch choice {
                case .shortcut:
                    LabeledContent("Shortcut") { ShortcutRecorder(shortcut: $shortcut) }
                case .repeatKey:
                    LabeledContent("Key") { ShortcutRecorder(shortcut: $shortcut) }
                    Stepper("Repeat \(repeatCount) times", value: $repeatCount, in: 2...20)
                case .app:
                    HStack {
                        TextField("Bundle identifier", text: $bundleID)
                        Button("Choose App…") { chooseApp() }
                    }
                    if !bundleID.isEmpty && NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) == nil {
                        Text("No installed app has this identifier.").font(.caption).foregroundStyle(.orange)
                    }
                case .script:
                    if settings.settings.approvedScripts.isEmpty {
                        Text("Add a script to the allowlist first (Actions › Scripts Allowlist).").foregroundStyle(.secondary)
                    } else {
                        Picker("Script", selection: $scriptID) {
                            Text("Choose…").tag(UUID?.none)
                            ForEach(settings.settings.approvedScripts) { Text($0.name).tag(UUID?.some($0.id)) }
                        }
                    }
                case .macro:
                    ForEach(Array(macroSteps.enumerated()), id: \.offset) { i, step in
                        HStack {
                            Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                            Text(step.action.detail)
                            Spacer()
                            Stepper("\(macroSteps[i].delayMs) ms", value: $macroSteps[i].delayMs, in: 0...5000, step: 50)
                            Button(role: .destructive) { macroSteps.remove(at: i) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                    }
                    Button("Add Step…") { pickingMacroStep = true }.disabled(macroSteps.count >= 32)
                }
                Toggle("Always ask for confirmation on the Mac", isOn: $action.requiresConfirmation)
                if builtKind.isInherentlySensitive {
                    Text("This action always requires confirmation.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { onDone(nil) }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    action.kind = builtKind
                    onDone(action)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
            .padding()
        }
        .frame(width: 520, height: 520)
        .onAppear(perform: load)
        .sheet(isPresented: $pickingMacroStep) {
            ActionPicker(title: "Add Macro Step", allowMacros: false) { picked in
                if let picked { macroSteps.append(MacroStep(action: picked.kind, delayMs: 100)) }
                pickingMacroStep = false
            }
        }
    }

    private var builtKind: ActionKind {
        switch choice {
        case .shortcut: return .keyShortcut(shortcut)
        case .repeatKey: return .keyRepeat(shortcut, count: repeatCount)
        case .app: return .launchApp(bundleID: bundleID.trimmingCharacters(in: .whitespaces))
        case .script: return scriptID.map { .runScript(scriptID: $0) } ?? .none
        case .macro: return .macro(macroSteps)
        }
    }

    private var isValid: Bool {
        guard !action.name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        switch choice {
        case .app: return !bundleID.isEmpty
        case .script: return scriptID != nil
        case .macro: return !macroSteps.isEmpty
        default: return true
        }
    }

    private func load() {
        switch action.kind {
        case .keyShortcut(let s): choice = .shortcut; shortcut = s
        case .keyRepeat(let s, let n): choice = .repeatKey; shortcut = s; repeatCount = n
        case .launchApp(let id): choice = .app; bundleID = id
        case .runScript(let id): choice = .script; scriptID = id
        case .macro(let steps): choice = .macro; macroSteps = steps
        default: break
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        bundleID = id
        if action.name == "New Shortcut" || action.name.isEmpty { action.name = url.deletingPathExtension().lastPathComponent }
        action.symbol = "app"
    }
}

/// Records the next key combination pressed while focused.
struct ShortcutRecorder: View {
    @Binding var shortcut: KeyShortcut
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? "Type shortcut…" : shortcut.displayString)
                .font(.system(.body, design: .rounded))
                .frame(minWidth: 120)
        }
        .buttonStyle(.bordered)
        .tint(recording ? .accentColor : nil)
        .onDisappear(perform: stop)
        .accessibilityLabel("Shortcut \(shortcut.displayString). Press to record a new shortcut.")
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(VK.escape) && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                stop(); return nil
            }
            var m: KeyModifiers = []
            let f = event.modifierFlags
            if f.contains(.command) { m.insert(.command) }
            if f.contains(.shift) { m.insert(.shift) }
            if f.contains(.option) { m.insert(.option) }
            if f.contains(.control) { m.insert(.control) }
            shortcut = KeyShortcut(event.keyCode, m)
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Searchable picker over built-in and custom actions.
struct ActionPicker: View {
    @EnvironmentObject private var settings: SettingsStore
    let title: String
    var allowMacros = true
    let onPick: (ActionDefinition?) -> Void
    @State private var query = ""

    var body: some View {
        let catalog = ActionCatalog(custom: settings.settings.customActions.filter { allowMacros || !isMacro($0) })
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                TextField("Search", text: $query).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            .padding()
            List {
                Button { onPick(ActionDefinition.none) } label: { Label("No Action", systemImage: "circle.slash") }.buttonStyle(.plain)
                ForEach(catalog.grouped(query), id: \.0) { category, actions in
                    Section(category.title) {
                        ForEach(actions) { a in
                            Button { onPick(a) } label: {
                                HStack {
                                    Image(systemName: a.symbol).frame(width: 20)
                                    Text(a.name)
                                    Spacer()
                                    Text(a.kind.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack { Spacer(); Button("Cancel") { onPick(nil) }.keyboardShortcut(.cancelAction) }.padding()
        }
        .frame(width: 520, height: 560)
    }

    private func isMacro(_ a: ActionDefinition) -> Bool {
        if case .macro = a.kind { return true }
        return false
    }
}

/// Explicit allowlist of local executables that actions may run.
struct ScriptsAllowlistView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var pendingURL: URL?
    @State private var confirmAdd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Only scripts added here can be run, and only by actions you create on this Mac. The Watch never sends commands or paths — it can only press buttons you configured. Scripts run directly (no shell) with fixed arguments.")
                .font(.callout).foregroundStyle(.secondary)
            if settings.settings.approvedScripts.isEmpty {
                EmptyStateView(systemImage: "terminal", title: "No approved scripts", message: "Add an executable script to make it available as an action.")
            } else {
                List {
                    ForEach($settings.settings.approvedScripts) { $script in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                TextField("Name", text: $script.name).textFieldStyle(.plain).font(.body.weight(.medium))
                                Spacer()
                                Toggle("Confirm each run", isOn: $script.confirmEachRun).toggleStyle(.checkbox)
                                Button(role: .destructive) {
                                    settings.settings.approvedScripts.removeAll { $0.id == script.id }
                                } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                            }
                            Text(script.path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            TextField("Arguments (space separated)", text: Binding(
                                get: { script.arguments.joined(separator: " ") },
                                set: { script.arguments = $0.split(separator: " ").map(String.init) }))
                                .font(.caption.monospaced())
                            if !FileManager.default.isExecutableFile(atPath: script.path) {
                                Text("Not executable or missing. Run chmod +x on the file.").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .frame(minHeight: 200)
            }
            Button("Add Script…") { choose() }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog("Allow WristDeck to run this script?", isPresented: $confirmAdd, presenting: pendingURL) { url in
            Button("Allow") {
                settings.settings.approvedScripts.append(ApprovedScript(id: UUID(), name: url.deletingPathExtension().lastPathComponent,
                                                                        path: url.path, arguments: [], confirmEachRun: true, approvedAt: Date()))
            }
        } message: { url in
            Text("\(url.path)\n\nActions you create may run this file. Each run will ask for confirmation unless you turn that off.")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose an executable script to allow"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pendingURL = url
        confirmAdd = true
    }
}
