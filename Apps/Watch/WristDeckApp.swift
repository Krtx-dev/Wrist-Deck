import SwiftUI
import WristDeckCore

@main struct WristDeckApp: App {
    @State private var model = WatchModel.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup { HomeView().environment(model).tint(Color("AccentColor")) }
            // The Always On display makes the app inactive, not background, so motion continues until it leaves the screen.
            .onChange(of: phase, initial: true) { _, p in if p == .background { model.active(false) } else if p == .active { model.active(true) } }
    }
}

struct HomeView: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        NavigationStack {
            List {
                Section { HStack(spacing: 8) { Circle().fill(!model.isReady ? .gray : model.host.isPaused || !model.host.canControl ? .orange : .green).frame(width: 8, height: 8); Text(model.statusText).font(.footnote).lineLimit(2) }.listRowBackground(Color.clear).accessibilityElement(children: .combine) }
                NavigationLink { AirMouseView() } label: { Label("Air Mouse", systemImage: "cursorarrow.motionlines") }
                NavigationLink { PresentationView() } label: { Label("Presentation", systemImage: "play.rectangle") }
                NavigationLink { MediaView() } label: { Label("Media", systemImage: "music.note") }
                NavigationLink { ShortcutsView() } label: { Label("Shortcuts", systemImage: "square.grid.2x2") }
                NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
                if model.isReady { if model.host.isPaused { if !model.host.resumeOnMacOnly { Button("Resume Input", systemImage: "play.fill") { model.send(.setPaused(false)) } } } else { StopRow() } }
            }.navigationTitle("WristDeck")
        }
        .sheet(isPresented: Binding(get: { model.host.pendingConfirmation != nil }, set: { if !$0 { model.send(.confirm(false)) } })) {
            VStack { Text("Confirm on Mac?").font(.headline); Text(model.host.pendingConfirmation ?? "").foregroundStyle(.secondary); Button("Confirm") { model.send(.confirm(true)) }.buttonStyle(.borderedProminent).handGestureShortcut(.primaryAction) }
        }
    }
}
struct StopRow: View {
    @Environment(WatchModel.self) private var model
    var body: some View { Button(role: .destructive) { model.play(.stop); model.send(.emergencyStop) } label: { Label("Stop Everything", systemImage: "hand.raised.fill") } }
}
/// Covers a control screen until the Mac is reachable and allowed to be controlled.
struct Gate<C: View>: View {
    @Environment(WatchModel.self) private var model
    @ViewBuilder let content: () -> C
    var body: some View {
        if model.isReady, !model.host.isPaused { content() }
        else { VStack(spacing: 10) { Image(systemName: model.host.isPaused && model.isReady ? "pause.circle" : "iphone.slash").font(.title); Text(model.statusText).multilineTextAlignment(.center).font(.footnote); if model.host.isPaused, model.isReady, !model.host.resumeOnMacOnly { Button("Resume") { model.send(.setPaused(false)) } } } }
    }
}
/// Sends Crown movement while its screen is showing.
struct CrownInput: ViewModifier {
    @Environment(WatchModel.self) private var model
    @State private var value = 0.0
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.focusable().focused($focused).digitalCrownRotation($value, from: -1_000_000, through: 1_000_000, by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: model.host.haptics)
            .onChange(of: value) { a, b in model.send(.crown(b - a)) }.onAppear { focused = true }
    }
}

struct AirMouseView: View {
    @Environment(WatchModel.self) private var model
    @State private var dragging = false
    @State private var held = false
    var body: some View {
        Gate {
            VStack(spacing: 6) {
                if model.host.touchToSteer {
                    ZStack { RoundedRectangle(cornerRadius: 22).fill(held ? AnyShapeStyle(.tint) : AnyShapeStyle(.gray.opacity(0.25))); Text(held ? "Steering" : "Hold to steer\nTap to click").multilineTextAlignment(.center).font(.headline) }
                        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !held { held = true; start = Date(); model.send(.setClutched(false)) } }.onEnded { _ in held = false; model.send(.setClutched(true)); if Date().timeIntervalSince(start) < 0.22 { model.click(.left) } })
                        .accessibilityAction { model.click(.left) }
                } else {
                    Button { model.click(.left) } label: { VStack(spacing: 4) { Image(systemName: model.host.isClutched ? "pause.fill" : "cursorarrow.click").font(.title2); Text(model.host.isClutched ? "Held" : "Click").font(.headline) }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.tint.opacity(0.85), in: .rect(cornerRadius: 22)) }
                        .buttonStyle(.plain).handGestureShortcut(.primaryAction)
                }
                HStack(spacing: 6) {
                    small("cursorarrow.click.2", "Right click") { model.click(.right) }
                    small(dragging ? "arrow.down.to.line" : "hand.draw", dragging ? "Drop" : "Drag", on: dragging) { dragging.toggle(); model.play(.click); model.send(.button(.left, down: dragging, clicks: 1)) }
                    small(model.host.isClutched ? "play.fill" : "pause.fill", model.host.isClutched ? "Resume cursor" : "Hold cursor", on: model.host.isClutched) { model.send(.setClutched(!model.host.isClutched)) }
                    small("scope", "Recenter") { model.play(.click); model.send(.recenter) }
                }.frame(height: 42)
            }.modifier(CrownInput())
        }
        .navigationTitle("Air Mouse").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Precision", systemImage: "plus.magnifyingglass") { model.send(.setPrecise(!model.host.isPrecise)) }.tint(model.host.isPrecise ? .accentColor : nil).accessibilityValue(model.host.isPrecise ? "On" : "Off") } }
        .modifier(ModeWhileVisible(mode: .airMouse))
        .onDisappear { if dragging { dragging = false; model.send(.button(.left, down: false, clicks: 1)) } }
        .onChange(of: model.isReady) { dragging = false }
    }
    @State private var start = Date()
    private func small(_ s: String, _ l: String, on: Bool = false, _ a: @escaping () -> Void) -> some View { Button(action: a) { Image(systemName: s).frame(maxWidth: .infinity, maxHeight: .infinity).background(on ? AnyShapeStyle(.orange) : AnyShapeStyle(.gray.opacity(0.28)), in: .rect(cornerRadius: 13)) }.buttonStyle(.plain).accessibilityLabel(l) }
}
/// Opening a control screen turns its mode on. Leaving turns it off, so ordinary movement does nothing.
struct ModeWhileVisible: ViewModifier {
    @Environment(WatchModel.self) private var model
    @State private var turnedOn = false
    let mode: ControlMode
    func body(content: Content) -> some View {
        content.onAppear { if model.isReady, !model.host.isPaused { start() } }
            // The Mac's answer may still be on its way, so what was asked for counts as well as what is reported.
            .onDisappear { if turnedOn || model.host.mode == mode { turnedOn = false; model.send(.setMode(.off)) } }
            .onChange(of: model.isReady && !model.host.isPaused) { _, r in if r { start() } }
    }
    private func start() { turnedOn = true; model.send(.setMode(mode)) }
}

struct PresentationView: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        Gate {
            VStack(spacing: 6) {
                let t = model.host.timer
                Button { model.send(.timer(running: !t.isRunning, reset: false)) } label: { Text(watchClock(t.elapsed)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(t.elapsed > t.duration ? .red : t.isRunning ? .primary : .secondary) }.buttonStyle(.plain).accessibilityLabel(t.isRunning ? "Pause timer" : "Start timer")
                Button { model.play(.click); model.send(.presentation(.next)) } label: { Image(systemName: "chevron.right").font(.system(size: 38, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.tint.opacity(0.85), in: .rect(cornerRadius: 22)) }.buttonStyle(.plain).handGestureShortcut(.primaryAction).accessibilityLabel("Next slide")
                HStack(spacing: 6) { item("chevron.left", "Previous slide", .previous); item("play.fill", "Start presentation", .start); item("stop.fill", "End presentation", .end) }.frame(height: 42)
            }.modifier(CrownInput())
        }.navigationTitle("Slides").navigationBarTitleDisplayMode(.inline).modifier(ModeWhileVisible(mode: .presentation))
    }
    private func item(_ s: String, _ l: String, _ a: PresentationAction) -> some View { Button { model.play(.click); model.send(.presentation(a)) } label: { Image(systemName: s).frame(maxWidth: .infinity, maxHeight: .infinity).background(.gray.opacity(0.28), in: .rect(cornerRadius: 13)) }.buttonStyle(.plain).accessibilityLabel(l) }
}
func watchClock(_ t: TimeInterval) -> String { let s = Int(t); return String(format: "%d:%02d", s / 60, s % 60) }

struct MediaView: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        Gate {
            VStack(spacing: 10) {
                VStack(spacing: 1) { Text(model.host.track?.title ?? "Now Playing").font(.headline).lineLimit(1); if let a = model.host.track?.artist { Text(a).font(.footnote).foregroundStyle(.secondary).lineLimit(1) } }
                HStack(spacing: 6) { item("backward.fill", "Previous track", .previous); item(model.host.track.map { $0.isPlaying ? "pause.fill" : "play.fill" } ?? "playpause.fill", "Play or pause", .playPause, main: true).handGestureShortcut(.primaryAction); item("forward.fill", "Next track", .next) }
                if let v = model.host.volume { HStack { Image(systemName: "speaker.wave.2.fill").font(.footnote); ProgressView(value: v) }.accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(v * 100)) percent").accessibilityAdjustableAction { model.send(.media($0 == .increment ? .volumeUp : .volumeDown)) } }
            }.modifier(CrownInput())
        }.navigationTitle("Media").navigationBarTitleDisplayMode(.inline).modifier(ModeWhileVisible(mode: .media))
    }
    private func item(_ s: String, _ l: String, _ a: MediaAction, main: Bool = false) -> some View { Button { model.play(.click); model.send(.media(a)) } label: { Image(systemName: s).font(main ? .title : .title3).frame(maxWidth: .infinity, minHeight: 64).background(main ? AnyShapeStyle(.tint.opacity(0.85)) : AnyShapeStyle(.gray.opacity(0.28)), in: .rect(cornerRadius: 18)) }.buttonStyle(.plain).accessibilityLabel(l) }
}

struct ShortcutsView: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        Gate { List { Section(model.host.profileName) { ForEach(model.host.shortcuts) { s in Button { model.play(.click); model.send(.shortcut(s.id)) } label: { Label(s.title, systemImage: s.symbol) } } }
            if model.host.shortcuts.isEmpty { Text("Add shortcuts to this profile on your Mac.").foregroundStyle(.secondary) }
            Section { Toggle("Gestures", isOn: Binding(get: { model.host.mode == .gestures }, set: { model.send(.setMode($0 ? .gestures : .off)) })) } footer: { Text("Flick or twist your wrist to run this profile’s actions.") } } }
            .navigationTitle("Shortcuts")
    }
}
struct SettingsView: View {
    @Environment(WatchModel.self) private var model
    @State private var calibrating = false
    var body: some View {
        List {
            Section { Button(calibrating ? "Keep still…" : "Calibrate", systemImage: "scope") { calibrating = true; model.play(.start); model.send(.calibrate(.watch)); Task { try? await Task.sleep(for: .seconds(3)); calibrating = false } }.disabled(!model.isReady || calibrating) } footer: { Text("Rest your arm, point ahead and keep still. You’ll feel a tap when it’s done.") }
            Section { Toggle("Keep Motion Running", isOn: Binding(get: { model.stayAwake.isOn }, set: { model.stayAwake.isOn = $0 })); if let p = model.stayAwake.problem { Text(p).foregroundStyle(.orange) } } footer: { Text("Uses a workout session so wrist control continues when the screen dims. Nothing is saved to Health. Uses more battery.") }
            Section("Status") { LabeledContent("iPhone", value: model.phoneReachable ? "Ready" : "Not reachable"); LabeledContent("Mac", value: model.macConnected ? "Connected" : "Not connected"); if let e = model.motionError { Text(e).foregroundStyle(.orange) } }
            Section { Text("Wrist and Crown side follow Settings > General > Orientation on this Watch.").font(.footnote).foregroundStyle(.secondary) }
        }.navigationTitle("Settings")
    }
}
