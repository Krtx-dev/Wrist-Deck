import SwiftUI
import WristDeckCore

struct RemoteView: View {
    @Environment(PhoneModel.self) private var model
    @State private var page = 0
    var body: some View {
        ScrollView { VStack(spacing: 24) {
            ConnectionBar()
            Picker("Remote", selection: $page) { Text("Presentation").tag(0); Text("Media").tag(1); Text("Shortcuts").tag(2) }.pickerStyle(.segmented)
            if page == 0 { presentation } else if page == 1 { media } else { shortcuts }
        }.padding() }
        .navigationTitle("Remote").navigationBarTitleDisplayMode(.inline).toolbar { StopButton() }.onAppear { page = model.host.mode == .media ? 1 : 0 }
    }
    private func mode(_ m: ControlMode) -> some View { Toggle("Use gestures", isOn: Binding(get: { model.host.mode == m }, set: { model.send(.setMode($0 ? m : .off)) })).padding().background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16)) }
    @ViewBuilder private var presentation: some View {
        let t = model.host.timer
        Text(phoneClock(t.elapsed)).font(.system(size: 64, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(t.elapsed > t.duration ? .red : .primary)
        ProgressView(value: min(t.elapsed, t.duration), total: max(1, t.duration)).accessibilityLabel("Time used")
        HStack(spacing: 14) { big("chevron.left", "Previous slide", 120) { model.send(.presentation(.previous)) }; big("chevron.right", "Next slide", 220, prominent: true) { model.send(.presentation(.next)) } }
        HStack { Button("Start", systemImage: "play.fill") { model.send(.presentation(.start)) }; Spacer(); Button(t.isRunning ? "Pause Timer" : "Run Timer") { model.send(.timer(running: !t.isRunning, reset: false)) }; Button("Reset") { model.send(.timer(running: false, reset: true)) }; Spacer(); Button("End", systemImage: "stop.fill") { model.send(.presentation(.end)) } }.buttonStyle(.bordered)
        mode(.presentation)
    }
    @ViewBuilder private var media: some View {
        VStack(spacing: 4) { Text(model.host.track?.title ?? "Now Playing").font(.title2.bold()).lineLimit(1); Text(model.host.track?.artist ?? "Controls the app that’s playing on your Mac").foregroundStyle(.secondary).lineLimit(1) }.padding(.top, 20)
        HStack(spacing: 14) { big("backward.fill", "Previous track", 110) { model.send(.media(.previous)) }; big(model.host.track.map { $0.isPlaying ? "pause.fill" : "play.fill" } ?? "playpause.fill", "Play or pause", 110, prominent: true) { model.send(.media(.playPause)) }; big("forward.fill", "Next track", 110) { model.send(.media(.next)) } }
        if let v = model.host.volume { HStack { Button("Volume down", systemImage: "speaker.minus.fill") { model.send(.media(.volumeDown)) }; ProgressView(value: v).accessibilityLabel("Volume"); Button("Volume up", systemImage: "speaker.plus.fill") { model.send(.media(.volumeUp)) } }.labelStyle(.iconOnly).font(.title2) }
        else { Text("The Mac’s current sound output doesn’t allow volume control.").font(.callout).foregroundStyle(.secondary) }
        mode(.media)
    }
    @ViewBuilder private var shortcuts: some View {
        Text(model.host.profileName).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], spacing: 12) { ForEach(model.host.shortcuts) { s in
            Button { model.tap(); model.send(.shortcut(s.id)) } label: { VStack(alignment: .leading, spacing: 14) { Image(systemName: s.symbol).font(.title2); Text(s.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading) }.frame(maxWidth: .infinity, minHeight: 84, alignment: .leading).padding().background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18)) }.buttonStyle(.plain)
        } }
        if model.host.shortcuts.isEmpty { Text("Add shortcuts to this profile on your Mac.").foregroundStyle(.secondary) }
    }
    private func big(_ s: String, _ l: String, _ h: CGFloat, prominent: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button { model.tap(); a() } label: { Image(systemName: s).font(.system(size: 34, weight: .semibold)).frame(maxWidth: .infinity, minHeight: h).background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemBackground)), in: .rect(cornerRadius: 24)).foregroundStyle(prominent ? .white : .primary) }.buttonStyle(.plain).accessibilityLabel(l)
    }
}
func phoneClock(_ t: TimeInterval) -> String { let s = Int(t); return String(format: "%d:%02d", s / 60, s % 60) }

struct DevicesView: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        List {
            if model.networkBlocked { Section { Text("WristDeck can’t look for your Mac because Local Network access is off."); Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } } }
            Section {
                ForEach(model.macs) { m in
                    let known = model.paired.contains { $0.id == m.id }
                    Button { if !(model.isConnected && known) { model.connect(m) } } label: { HStack { Image(systemName: "laptopcomputer").frame(width: 30); VStack(alignment: .leading) { Text(m.name); Text(state(m, known)).font(.subheadline).foregroundStyle(.secondary) }; Spacer(); if case .connecting(m.name) = model.phase { ProgressView() } } }.foregroundStyle(.primary)
                }
                if model.macs.isEmpty { HStack { ProgressView(); Text("Looking for Macs nearby").foregroundStyle(.secondary).padding(.leading, 6) } }
                if model.isConnected { Button("Disconnect", role: .destructive) { model.disconnect() } }
            } header: { Text("Macs") } footer: { Text(model.problem ?? "On your Mac, open WristDeck, go to Devices and choose Add Device. Then tap the Mac here.") }
            if !model.paired.isEmpty { Section("Paired") { ForEach(model.paired) { p in Text(p.name).swipeActions { Button("Forget", role: .destructive) { model.forget(p) } } } } }
            Section { LabeledContent("Apple Watch", value: !model.watchPaired ? "No Watch paired" : !model.watchInstalled ? "App not installed" : model.watchReachable ? "Ready" : "Open WristDeck on the Watch") } footer: { Text("Your Watch controls the Mac through this iPhone. Keep WristDeck open here while you use it.") }
            Section { NavigationLink { AirPodsView() } label: { LabeledContent("AirPods", value: model.headphonesConnected ? "Connected" : "Not connected") } }
        }.navigationTitle("Devices")
    }
    private func state(_ m: DiscoveredMac, _ known: Bool) -> String { if known, model.isConnected { return model.latency.map { $0 < 1 ? "Connected, <1 ms" : "Connected, \(Int($0)) ms" } ?? "Connected" }; return known ? "Paired. Tap to connect." : "Tap to pair" }
}
struct AirPodsView: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        List {
            if let s = model.headphoneSupport { Text(s) } else {
                Section { row("Pitch", model.headOrientation?.pitch); row("Roll", model.headOrientation?.roll); row("Yaw", model.headOrientation?.yaw) } header: { Text("Head position") } footer: { Text(model.headphoneError ?? (model.headOrientation == nil ? "Put in AirPods with motion sensors that are connected to this iPhone." : "Live from your AirPods.")) }
                Section { Button("Calibrate for the Mac") { model.send(.calibrate(.headphones)) }.disabled(!model.isConnected || model.headOrientation == nil) } footer: { Text("Look straight ahead and keep still for two seconds. If your AirPods are connected to the Mac instead, it reads them directly.") }
            }
        }.navigationTitle("AirPods").onAppear { model.previewsHead = true }.onDisappear { model.previewsHead = false }
    }
    private func row(_ t: String, _ v: Double?) -> some View { LabeledContent(t, value: v.map { "\(Int($0.degrees.rounded()))°" } ?? "–").monospacedDigit() }
}
struct SettingsView: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section("Trackpad") { VStack(alignment: .leading) { Text("Pointer speed"); Slider(value: $model.pointerSpeed, in: 0.4...2.5).accessibilityLabel("Pointer speed") }; Toggle("Haptics", isOn: $model.hapticsOn) }
            Section { Toggle("Require Face ID", isOn: Binding(get: { model.requiresUnlock }, set: { model.setRequiresUnlock($0) })) } header: { Text("Security") } footer: { Text("Asks for Face ID or your passcode when WristDeck opens, and again after two minutes away.") }
            Section { Toggle("Connect automatically", isOn: $model.autoConnect) } footer: { Text("Connects to a paired Mac when WristDeck opens and after a dropped connection.") }
            Section("Motion mouse") { Text("To steer with this iPhone, open Air Mouse on the Mac and choose iPhone.").foregroundStyle(.secondary); Button("Calibrate iPhone") { model.send(.calibrate(.iPhone)) }.disabled(!model.isConnected) }
            Section { HStack(spacing: 14) { BrandMark().frame(width: 44, height: 44); VStack(alignment: .leading) { Text("WristDeck").font(.headline); Text("Control beyond touch.").foregroundStyle(.secondary) } } } footer: { Text("Motion and touch go only to your paired Mac, over an encrypted local connection.") }
        }.navigationTitle("Settings")
    }
}
