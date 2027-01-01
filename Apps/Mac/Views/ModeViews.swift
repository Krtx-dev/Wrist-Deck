import SwiftUI
import WristDeckCore

struct AirMouseView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        @Bindable var model = model
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let s = model.hub.snapshot(), src = model.config.preferences.cursorSource, live = s.live.contains(src) && s.status[src]?.isSimulated == false
            Form {
                Section {
                    AccessibilityNotice()
                    LabeledContent {
                        Button(model.mode == .airMouse ? "Turn Off" : "Turn On") { model.setMode(model.mode == .airMouse ? .off : .airMouse) }.controlSize(.large).buttonStyle(.borderedProminent)
                    } label: { Text("Air Mouse").font(.title2.weight(.semibold)); Text(status(s, live)).foregroundStyle(live && model.mode == .airMouse && !model.isPaused ? .green : .secondary) }
                    if model.mode == .airMouse {
                        HStack { Button(s.isClutched ? "Resume Cursor" : "Hold Cursor") { model.hub.setClutched(!s.isClutched) }; Button("Recenter") { model.recenter() }; Toggle("Precision", isOn: Binding(get: { s.isPrecise }, set: { model.hub.setPrecise($0) })).toggleStyle(.button); Spacer(); Button("Practice Area") { openWindow(id: "practice") } }
                    }
                }
                Section("Steer with") {
                    Picker("Device", selection: $model.config.preferences.cursorSource) { ForEach(InputSource.allCases) { Text($0.title).tag($0) } }
                    if src == .headphones { Toggle("Scroll instead of moving the cursor", isOn: $model.config.preferences.headScroll) }
                    if src != .headphones { Toggle("Move only while touching the \(src == .watch ? "Watch" : "iPhone")", isOn: $model.config.preferences.requireTouchToSteer) }
                    if src == .watch { Text("Set your wrist and crown side in the Watch app on iPhone. WristDeck follows them, so either hand works.").foregroundStyle(.secondary) }
                }
                tuning(src == .headphones ? $model.config.preferences.headMouse : $model.config.preferences.airMouse)
                Section("Calibration") {
                    LabeledContent { Button(model.calibrating == src ? "Hold Still…" : "Calibrate") { model.calibrate(src) }.disabled(model.calibrating != nil) } label: { Text("Neutral position"); Text(model.calibrationMessage ?? "Rest your arm comfortably, choose Calibrate, and keep still for two seconds.") }
                    if let c = model.config.calibrations[src] { LabeledContent("Your resting movement", value: String(format: "%.3f rad/s", c.restingNoise)); Button("Match Dead Zone to My Movement") { if src == .headphones { model.config.preferences.headMouse.deadZone = c.suggestedDeadZone } else { model.config.preferences.airMouse.deadZone = c.suggestedDeadZone } } }
                }
            }.formStyle(.grouped)
        }
    }
    private func status(_ s: InputHub.Snapshot, _ live: Bool) -> String {
        if model.isPaused { return "All input is paused" }; if model.mode != .airMouse { return "Move your wrist to move the pointer" }
        if !live { return "Waiting for motion from \(model.config.preferences.cursorSource.title)" }; return s.isClutched ? "Cursor held" : "Following \(s.cursorSource.title)"
    }
    @ViewBuilder private func tuning(_ b: Binding<AirMouseSettings>) -> some View {
        Section("Feel") {
            SliderRow(title: "Speed", value: b.sensitivity, range: 0.2...3); SliderRow(title: "Acceleration", value: b.acceleration, range: 0...1); SliderRow(title: "Smoothing", value: b.smoothing, range: 0...1)
            SliderRow(title: "Dead zone", value: b.deadZone, range: 0...0.15) { String(format: "%.3f rad/s", $0) }
            SliderRow(title: "Precision speed", value: b.precisionFactor, range: 0.1...0.7); Toggle("Invert vertical movement", isOn: b.invertVertical)
            Button("Reset Feel") { b.wrappedValue = AirMouseSettings() }
        }
    }
}

struct PresentationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                AccessibilityNotice()
                VStack(spacing: 18) {
                    Text(clock(model.timer.elapsed)).font(.system(size: 72, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(model.timer.elapsed > model.timer.duration ? .red : .primary).contentTransition(.numericText())
                    ProgressView(value: min(model.timer.elapsed, model.timer.duration), total: max(1, model.timer.duration)).frame(maxWidth: 380).accessibilityLabel("Time used")
                    HStack {
                        Button(model.timer.isRunning ? "Pause Timer" : "Start Timer") { model.timer.isRunning.toggle() }; Button("Reset") { model.resetTimer() }
                        Divider().frame(height: 20)
                        Button("Previous", systemImage: "chevron.left") { model.demo.advance(-1) }.disabled(!model.demo.isOpen); Button("Next", systemImage: "chevron.right") { model.demo.advance(1) }.disabled(!model.demo.isOpen)
                    }.controlSize(.large)
                }.frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            Section {
                Toggle("Presentation mode", isOn: Binding(get: { model.mode == .presentation }, set: { model.setMode($0 ? .presentation : .off) }))
                LabeledContent("Remote controls go to", value: model.presentationTarget)
                LabeledContent { Button("Open") { model.demo.restart(); openWindow(id: "demo") } } label: { Text("Demo presentation"); Text("Six slides that respond to the same keys as Keynote and PowerPoint.") }
            } footer: { Text("Slide controls act on the app in front. The Previous and Next buttons above control the demo presentation.") }
            Section("Timing") {
                Stepper("Length: \(model.config.preferences.presentationMinutes) minutes", value: $model.config.preferences.presentationMinutes, in: 1...240)
                Toggle("Tap my wrist at 5 minutes, 1 minute and time’s up", isOn: $model.config.preferences.presentationHaptics)
            }
            ModeGestures(mode: .presentation)
        }.formStyle(.grouped)
    }
}
func clock(_ t: TimeInterval) -> String { let s = Int(t); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }

struct ModeGestures: View {
    @Environment(AppModel.self) private var model
    let mode: ControlMode
    var body: some View {
        Section("Gestures in \(mode.title)") {
            ForEach(model.config.gestures.filter { $0.isEnabled && $0.modes.contains(mode) }) { g in
                let a = model.config.action(for: g.id, mode: mode, profile: model.activeProfile)
                if a != .none { LabeledContent { Text(model.title(of: a)) } label: { Label("\(g.name), \(g.source.title)", systemImage: g.symbol) } }
            }
            Button("Edit in Gesture Studio") { Navigation.shared.selection = .gestures }
        }
    }
}

struct MediaView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                VStack(spacing: 20) {
                    if let t = model.track { VStack(spacing: 4) { Text(t.title).font(.title.weight(.semibold)).lineLimit(1); Text(t.artist).font(.title3).foregroundStyle(.secondary).lineLimit(1) } }
                    else { VStack(spacing: 4) { Text(appName).font(.title.weight(.semibold)); Text(model.config.preferences.mediaApp == "system" ? "Controls whichever app is playing" : "No track details available").foregroundStyle(.secondary) } }
                    HStack(spacing: 34) { button(.previous, 26); button(.playPause, 42); button(.next, 26) }
                    if let v = model.volume {
                        HStack { Image(systemName: "speaker.fill"); Slider(value: Binding(get: { v }, set: { try? SystemVolume.set($0); model.updateVolume() })).accessibilityLabel("Volume"); Image(systemName: "speaker.wave.3.fill") }.frame(maxWidth: 360).foregroundStyle(.secondary)
                    } else { Text("The current sound output doesn’t allow volume control.").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity).padding(.vertical, 20)
            }
            Section {
                Toggle("Media mode", isOn: Binding(get: { model.mode == .media }, set: { model.setMode($0 ? .media : .off) }))
                Picker("Control", selection: $model.config.preferences.mediaApp) { Text("Whatever is playing").tag("system"); ForEach(MediaController.scriptable.filter { MediaController.installed($0.id) }) { Text($0.name).tag($0.id) } }
                    .onChange(of: model.config.preferences.mediaApp) { _, a in if a != "system" { Task { _ = await model.media.authorise(a, prompt: true) } } }
            } footer: { Text("Track details appear only for Music and Spotify, after you allow WristDeck to control them. macOS offers no supported way to read them from other apps.") }
            ModeGestures(mode: .media)
        }.formStyle(.grouped)
    }
    private var appName: String { MediaController.scriptable.first { $0.id == model.config.preferences.mediaApp }?.name ?? "Now Playing" }
    private func button(_ a: MediaAction, _ s: Double) -> some View { Button { model.perform(.media(a), from: "Mac") } label: { Image(systemName: a == .playPause && model.track?.isPlaying == true ? "pause.fill" : a == .playPause && model.track != nil ? "play.fill" : a.symbol).font(.system(size: s)).frame(width: 64, height: 64).contentShape(.circle) }.buttonStyle(.plain).accessibilityLabel(a.title) }
}
