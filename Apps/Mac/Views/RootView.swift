import SwiftUI
import WristDeckCore

enum Destination: String, CaseIterable, Identifiable {
    case overview, devices, airMouse, gestures, motion, profiles, sequences, presentation, media, activity, settings
    var id: String { rawValue }
    var title: String { switch self { case .overview: "Overview"; case .devices: "Devices"; case .airMouse: "Air Mouse"; case .gestures: "Gesture Studio"; case .motion: "Motion Lab"; case .profiles: "Application Profiles"; case .sequences: "Action Sequences"; case .presentation: "Presentation"; case .media: "Media"; case .activity: "Activity"; case .settings: "Settings" } }
    var symbol: String { switch self { case .overview: "house"; case .devices: "laptopcomputer.and.iphone"; case .airMouse: "cursorarrow.motionlines"; case .gestures: "hand.wave"; case .motion: "gyroscope"; case .profiles: "square.stack"; case .sequences: "list.number"; case .presentation: "play.rectangle"; case .media: "music.note"; case .activity: "list.bullet.rectangle"; case .settings: "gearshape" } }
    static let sections: [(String, [Destination])] = [("", [.overview, .devices]), ("Control", [.airMouse, .presentation, .media]), ("Customise", [.gestures, .profiles, .sequences]), ("Inspect", [.motion, .activity]), ("", [.settings])]
}
@MainActor @Observable final class Navigation { static let shared = Navigation(); var selection: Destination = .overview }

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Bindable private var nav = Navigation.shared
    var body: some View {
        Group {
            if model.config.preferences.onboardingComplete { main } else { OnboardingView() }
        }
        .sheet(isPresented: Binding(get: { model.pairing != nil }, set: { if !$0, model.pairing != nil { model.cancelPairing() } })) { PairingSheet() }
        .alert("Settings were reset", isPresented: Binding(get: { model.configNotice != nil }, set: { if !$0 { model.dismissNotice() } })) { Button("OK") {} } message: { Text(model.configNotice ?? "") }
    }
    private var main: some View {
        NavigationSplitView {
            List(selection: Binding(get: { nav.selection }, set: { if let d = $0 { nav.selection = d } })) {
                ForEach(Destination.sections, id: \.1) { s in Section(s.0) { ForEach(s.1) { d in Label(d.title, systemImage: d.symbol).tag(d) } } }
            }.navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 280)
        } detail: {
            page.navigationTitle(nav.selection.title)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Picker("Mode", selection: Binding(get: { model.mode }, set: { model.setMode($0) })) { ForEach(ControlMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } }.pickerStyle(.menu).labelStyle(.titleAndIcon).help("Control mode")
                        Button { model.setPaused(!model.isPaused) } label: { Label(model.isPaused ? "Resume" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") }.help(model.isPaused ? "Resume input" : "Pause all input")
                        Button(role: .destructive) { model.emergencyStop() } label: { Label("Stop Everything", systemImage: "hand.raised.fill").foregroundStyle(.red) }.help("Stop everything (\(model.config.preferences.emergencyStop.label))")
                    }
                }
        }
    }
    @ViewBuilder private var page: some View {
        switch nav.selection {
        case .overview: OverviewView(); case .devices: DevicesView(); case .airMouse: AirMouseView(); case .gestures: GestureStudioView(); case .motion: MotionLabView()
        case .profiles: ProfilesView(); case .sequences: SequencesView(); case .presentation: PresentationView(); case .media: MediaView(); case .activity: ActivityView(); case .settings: SettingsView()
        }
    }
}

/// The code is typed, never just approved, so pairing with the wrong device can't happen by clicking through.
struct PairingSheet: View {
    @Environment(AppModel.self) private var model
    @State private var typed = ""
    @FocusState private var focused: Bool
    var body: some View {
        if let p = model.pairing {
            VStack(spacing: 20) {
                Image(systemName: "iphone.and.arrow.forward").font(.system(size: 40, weight: .light)).foregroundStyle(.tint)
                Text("Pair with \(p.peer.name)?").font(.title2.weight(.semibold))
                if p.confirmedHere {
                    Label("Code accepted", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.headline)
                    HStack { ProgressView().controlSize(.small); Text("Now tap Confirm on the iPhone") }
                } else {
                    Text("Type the six-digit code showing on your iPhone. A paired device can control this Mac.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                    TextField("Code", text: $typed, prompt: Text("000 000")).textFieldStyle(.roundedBorder).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().multilineTextAlignment(.center).frame(width: 200)
                        .focused($focused).onAppear { focused = true }.onSubmit(submit)
                    Text("If your iPhone isn’t showing a code, cancel. Another device is asking.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                HStack {
                    Button("Cancel", role: .cancel) { model.cancelPairing() }.keyboardShortcut(.cancelAction)
                    if !p.confirmedHere { Button("Pair", action: submit).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(digits.count != 6) }
                }
            }.padding(32).frame(width: 400)
        }
    }
    private var digits: String { typed.filter(\.isWholeNumber) }
    private func submit() { if digits.count == 6 { model.submitCode(digits) } }
}

/// Shown wherever a feature depends on Accessibility.
struct AccessibilityNotice: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if !model.isTrusted {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "lock").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) { Text("Allow WristDeck to control this Mac").font(.headline); Text("macOS needs your permission before any app can move the pointer or press keys.").foregroundStyle(.secondary) }
                Spacer(); Button("Allow…") { model.requestAccessibility() }
            }.padding(.vertical, 4)
        }
    }
}
