import SwiftUI
import UniformTypeIdentifiers
import WristDeckCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    private var connected: Bool { !model.devices.isEmpty || model.headphones.isConnected }
    /// Prefers whatever is live, so the preview shows real motion.
    private var source: InputSource { model.simulating ?? (model.devices.contains { $0.info.kind == .watch } ? .watch : model.headphones.isConnected && model.devices.isEmpty ? .headphones : .iPhone) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                AccessibilityNotice()
                HStack(alignment: .center, spacing: 32) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(headline).font(.system(size: 34, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        Text(subhead).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            if connected { Button(model.mode == .off ? "Start Air Mouse" : "Turn Motion Off") { model.setMode(model.mode == .off ? .airMouse : .off) }.buttonStyle(.borderedProminent) }
                            else { Button("Connect a Device") { Navigation.shared.selection = .devices; model.openPairing() }.buttonStyle(.borderedProminent) }
                            Button("Demonstration Guide") { openWindow(id: "guide") }
                        }.controlSize(.large).padding(.top, 6)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    LiveModel(source: source).frame(width: 300, height: 240)
                }
                if !model.devices.isEmpty || model.headphones.isConnected {
                    GroupBox("Connected") { VStack(spacing: 0) {
                        ForEach(model.devices) { d in DeviceSummary(device: d); Divider() }
                        HStack { Label("AirPods", systemImage: "airpodspro"); Spacer(); Text(model.headphones.isConnected ? "Head motion ready" : "Not connected").foregroundStyle(.secondary) }.padding(8)
                    } }
                }
                HStack(alignment: .top, spacing: 20) {
                    GroupBox("Now") { Grid(alignment: .leading, verticalSpacing: 9) {
                        row("Mode", model.isPaused ? "Paused" : model.mode.title); row("Profile", model.activeProfile?.name ?? "None"); row("Active app", model.frontmost?.name ?? "None")
                        row("Calibration", calibration)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    GroupBox("Recent gestures") {
                        VStack(alignment: .leading, spacing: 9) {
                            if model.recentGestures.isEmpty { Text("Gestures you make appear here.").foregroundStyle(.secondary) }
                            ForEach(model.recentGestures.prefix(4)) { g in HStack { Label(g.kind.title, systemImage: g.kind.symbol); Spacer(); Text(g.isSimulated ? "Simulated" : "\(Int(g.confidence * 100))%").foregroundStyle(.secondary).monospacedDigit() } }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                }
                GroupBox("What works right now") { VStack(alignment: .leading, spacing: 9) {
                    feature("Pointer and keyboard control", model.isTrusted, "Needs Accessibility permission")
                    feature("iPhone trackpad", model.devices.contains { $0.info.kind == .iPhone }, "Connect an iPhone")
                    feature("Wrist control", model.devices.contains { $0.info.kind == .watch }, "Open WristDeck on Apple Watch while its iPhone is connected")
                    feature("Head gestures", model.headphones.isConnected, model.headphones.isSupported ? "Connect AirPods with motion sensors to this Mac" : "This Mac doesn’t support headphone motion")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(8) }
            }.padding(28).frame(maxWidth: 940).frame(maxWidth: .infinity)
        }
    }
    private var headline: String { !connected ? "Control this Mac with what you’re wearing" : model.isPaused ? "Input is paused" : model.mode == .off ? "Ready when you are" : "\(model.mode.title) is on" }
    private var subhead: String { !connected ? "Pair your iPhone to use it as a trackpad, then add Apple Watch and AirPods for motion." : model.isPaused ? "Nothing can control this Mac until you resume." : model.mode == .off ? "Touch controls work now. Choose a mode to use motion." : "Press \(model.config.preferences.emergencyStop.label) to stop everything." }
    private var calibration: String {
        let s = model.config.preferences.cursorSource; guard let c = model.config.calibrations[s] else { return "\(s.title) not calibrated yet" }
        return "\(s.title), \(c.date.formatted(.relative(presentation: .named)))"
    }
    private func row(_ a: String, _ b: String) -> some View { GridRow { Text(a).foregroundStyle(.secondary); Text(b).lineLimit(1) } }
    private func feature(_ t: String, _ on: Bool, _ need: String) -> some View {
        HStack { Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(on ? .green : .secondary); Text(t); Spacer(); if !on { Text(need).foregroundStyle(.secondary) } }.accessibilityElement(children: .combine)
    }
}

struct DeviceSummary: View {
    let device: ConnectedDevice
    var body: some View {
        HStack {
            Label(device.info.name, systemImage: device.info.kind == .watch ? "applewatch" : "iphone"); Spacer()
            if let b = device.status?.battery { Label("\(Int(b * 100))%", systemImage: device.status?.isCharging == true ? "battery.100percent.bolt" : "battery.75percent").foregroundStyle(.secondary) }
            if let l = device.latency { Text(l < 1 ? "<1 ms" : "\(Int(l)) ms").foregroundStyle(.secondary).frame(width: 60, alignment: .trailing) }
        }.monospacedDigit().padding(8)
    }
}

struct DevicesView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<UUID> = []
    @State private var forgetting: TrustedDevice?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in content(model.hub.snapshot()) }
    }
    private func content(_ s: InputHub.Snapshot) -> some View {
        Form {
            Section { AccessibilityNotice(); pairing }
            Section("Paired iPhones") {
                if model.config.trustedDevices.isEmpty { Text("No iPhone is paired yet.").foregroundStyle(.secondary) }
                ForEach(model.config.trustedDevices) { t in phone(t, s) }
            }
            Section { watch(s) } header: { Text("Apple Watch") } footer: { Text("Apple Watch reaches this Mac through its iPhone, because watchOS doesn’t let apps connect directly.") }
            Section("AirPods") { airPods(s) }
        }.formStyle(.grouped)
        .confirmationDialog("Forget \(forgetting?.name ?? "device")?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting) { d in Button("Forget", role: .destructive) { model.forget(d.id) } } message: { _ in Text("It won’t be able to connect until you pair it again.") }
    }
    @ViewBuilder private var pairing: some View {
        if let until = model.pairingOpenUntil {
            LabeledContent { Button("Stop") { model.closePairing() } } label: {
                HStack(spacing: 12) { ProgressView().controlSize(.small); VStack(alignment: .leading) { Text("Waiting for an iPhone"); Text("Open WristDeck on the iPhone and choose this Mac. Closes \(until, style: .relative).").font(.callout).foregroundStyle(.secondary) } }
            }
        } else {
            LabeledContent { Button("Add Device…") { model.openPairing() } } label: { Text("Add an iPhone"); Text(model.pairingMessage ?? "The iPhone can be on the same Wi-Fi network or simply nearby.") }
        }
        if case .failed(let why) = model.listener { LabeledContent { Button("Try Again") { model.startListening() } } label: { Label("This Mac can’t be found by other devices", systemImage: "exclamationmark.triangle").foregroundStyle(.orange); Text(why) } }
    }
    @ViewBuilder private func phone(_ t: TrustedDevice, _ s: InputHub.Snapshot) -> some View {
        let d = model.devices.first { $0.id == t.id }
        let open = expanded.contains(t.id)
        Button { if open { expanded.remove(t.id) } else { expanded.insert(t.id) } } label: {
            HStack { state(t.name, "iphone", d != nil ? "Connected" : "Not connected. Open WristDeck on the iPhone.", d != nil); Spacer(); Image(systemName: "chevron.down").foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0)) }.contentShape(.rect)
        }.buttonStyle(.plain).accessibilityValue(open ? "Expanded" : "Collapsed")
        if open {
            if let d {
                if let l = d.latency { LabeledContent("Round trip", value: l < 1 ? "<1 ms" : "\(Int(l)) ms") }
                if let b = d.status?.battery { LabeledContent("Battery", value: "\(Int(b * 100))%") }
                if !d.info.model.isEmpty { LabeledContent("Model", value: "\(d.info.model), \(d.info.system)") }
                LabeledContent("Motion", value: d.status.map { $0.motionActive ? "Streaming" : $0.motionAvailable ? "Available" : $0.motionError ?? "Unavailable" } ?? "Unknown")
                motion(.iPhone, s)
            }
            Toggle("Allow pointer control", isOn: Binding(get: { t.allowsCursor }, set: { model.setAllowsCursor(t.id, $0) }))
            Toggle("Allow keyboard and shortcuts", isOn: Binding(get: { t.allowsKeyboard }, set: { v in if let i = model.config.trustedDevices.firstIndex(where: { $0.id == t.id }) { model.config.trustedDevices[i].allowsKeyboard = v } }))
            HStack { if d != nil { Button("Disconnect") { model.disconnect(t.id) }; Button("Calibrate") { model.calibrate(.iPhone) }.disabled(model.calibrating != nil) }; Button("Forget…", role: .destructive) { forgetting = t } }
        }
    }
    @ViewBuilder private func watch(_ s: InputHub.Snapshot) -> some View {
        if let d = model.devices.first(where: { $0.info.kind == .watch }) {
            state(d.info.name, "applewatch", "Connected through iPhone", true)
            if let l = d.latency { LabeledContent("Round trip", value: l < 1 ? "<1 ms" : "\(Int(l)) ms") }
            if let b = d.status?.battery { LabeledContent("Battery", value: "\(Int(b * 100))%") }
            motion(.watch, s)
            allow(.watch)
            HStack { Button("Calibrate") { model.calibrate(.watch) }.disabled(model.calibrating != nil); if let m = model.calibrationMessage { Text(m).foregroundStyle(.secondary) } }
        } else { state("Apple Watch", "applewatch", "Open WristDeck on the Watch while its iPhone is connected.", false); allow(.watch) }
    }
    @ViewBuilder private func airPods(_ s: InputHub.Snapshot) -> some View {
        let h = model.headphones
        state("AirPods", "airpodspro", !h.isSupported ? "Headphone motion isn’t available on this Mac." : h.isAuthorised == false ? "Motion access is off for WristDeck." : h.isConnected ? "Connected to this Mac" : "Connect AirPods Pro, AirPods Max or AirPods with motion sensors to this Mac, then put them in.", h.isConnected)
        if h.isAuthorised == false { Button("Open Privacy Settings") { AppModel.openSettings("Privacy_Motion") } }
        if h.isSupported, h.isAuthorised != false {
            if let e = h.error { Text(e).foregroundStyle(.orange) }
            motion(.headphones, s); allow(.headphones)
            HStack { if !h.isRunning { Button("Start Head Motion") { model.startHeadphones() } }; Button("Calibrate") { model.calibrate(.headphones) }.disabled(model.calibrating != nil || !h.isConnected) }
        }
    }
    private func allow(_ x: InputSource) -> some View {
        Toggle("Allow \(x.title) to control this Mac", isOn: Binding(get: { model.config.preferences.allowedSources.contains(x) }, set: { if $0 { model.config.preferences.allowedSources.insert(x) } else { model.config.preferences.allowedSources.remove(x) } }))
    }
    @ViewBuilder private func motion(_ x: InputSource, _ s: InputHub.Snapshot) -> some View {
        if let st = s.status[x], st.received > 0 {
            LabeledContent("Motion samples", value: s.live.contains(x) ? "\(Int(st.sampleRate.rounded())) per second\(st.isSimulated ? ", simulated" : "")" : "Paused")
            LabeledContent("Samples lost", value: st.lossFraction.formatted(.percent.precision(.fractionLength(1))))
        }
        LabeledContent("Calibration", value: model.calibrating == x ? "Hold still…" : model.config.calibrations[x].map { $0.date.formatted(.relative(presentation: .named)) } ?? "Not calibrated")
    }
    private func state(_ n: String, _ sym: String, _ d: String, _ on: Bool) -> some View {
        HStack(spacing: 12) { Image(systemName: sym).font(.title2).frame(width: 30).foregroundStyle(on ? .primary : .secondary); VStack(alignment: .leading) { Text(n); Text(d).font(.callout).foregroundStyle(on ? .green : .secondary) } }.accessibilityElement(children: .combine)
    }
}

struct DemoGuide: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Form {
            Section { Text("Each step ticks itself when it really happens on this Mac.").foregroundStyle(.secondary) }
            Section("Connect") {
                step("Discover and pair an iPhone", !model.config.trustedDevices.isEmpty) { Navigation.shared.selection = .devices; model.openPairing(); openWindow(id: "main") }
                step("Connect a device", !model.devices.isEmpty || model.headphones.isConnected)
                step("Watch live motion", logged(.calibration) || model.devices.contains { $0.status?.motionActive == true }) { Navigation.shared.selection = .motion; openWindow(id: "main") }
            }
            Section("Control") {
                step("Steer the cursor with your wrist", model.mode == .airMouse) { model.setMode(.airMouse) }
                step("Click, scroll and drag", false) { openWindow(id: "practice") }
                step("Switch apps", logged(.action, "Switch")) { model.perform(.system(.missionControl), from: "Guide") }
                step("Change slides", logged(.action, "Next Slide")) { model.setMode(.presentation); openWindow(id: "demo"); model.demo.restart() }
                step("Control playback", logged(.action, "Play")) { model.setMode(.media) }
            }
            Section("Make it yours") {
                step("Change what a gesture does", false) { Navigation.shared.selection = .gestures; openWindow(id: "main") }
                step("Switch profile with the active app", logged(.profile))
                step("Stop everything", logged(.safety, "Emergency")) { model.emergencyStop() }
            }
            Section { 
                ForEach(InputSource.allCases) { s in Button(model.simulating == s ? "Stop Simulated \(s.title)" : "Simulate \(s.title)") { model.simulating == s ? model.stopSimulation() : model.startSimulation(s) } }
            } header: { Text("Without hardware") } footer: { Text("Simulated motion is labelled everywhere it appears. It never moves the cursor or runs an action.") }
        }.formStyle(.grouped)
    }
    private func logged(_ k: ActivityEntry.Kind, _ t: String = "") -> Bool { model.log.entries.contains { $0.kind == k && !$0.isSimulated && (t.isEmpty || $0.title.hasPrefix(t)) } }
    private func step(_ t: String, _ done: Bool, _ go: (() -> Void)? = nil) -> some View {
        LabeledContent { if let go { Button("Open", action: go) } } label: { Label { Text(t) } icon: { Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .secondary) } }
    }
}
