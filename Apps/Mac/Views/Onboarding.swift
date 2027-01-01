import SwiftUI
import WristDeckCore

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var start = CGPoint.zero
    @State private var moved = false
    private let last = 9
    var body: some View {
        VStack(spacing: 0) {
            Group { page }.id(step).transition(.asymmetric(insertion: .opacity, removal: .identity)).frame(maxWidth: 560, maxHeight: .infinity).padding(40)
            Divider()
            HStack {
                if step > 0 { Button("Back") { go(-1) } }
                Spacer(); Text("\(step + 1) of \(last + 1)").foregroundStyle(.secondary).monospacedDigit(); Spacer()
                if step < last { if optional { Button("Skip") { go(1) } }; Button("Continue") { go(1) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
                else { Button("Start Using WristDeck") { model.config.preferences.onboardingComplete = true }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
            }.controlSize(.large).padding(18)
        }
        .onChange(of: step) { _, s in model.setTesting(s == 7); if s == 6 { start = NSEvent.mouseLocation; moved = false }; if s != 3 { model.closePairing() } }
        .onDisappear { model.setTesting(false) }
    }
    private var optional: Bool { (2...7).contains(step) }
    private func go(_ d: Int) { withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { step += d } }
    private func text(_ t: String, _ b: String) -> some View { VStack(spacing: 10) { Text(t).font(.largeTitle.weight(.semibold)).multilineTextAlignment(.center); Text(b).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) } }
    private func status(_ on: Bool, _ yes: String, _ no: String) -> some View { Label(on ? yes : no, systemImage: on ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(on ? .green : .secondary) }

    @ViewBuilder private var page: some View {
        @Bindable var model = model
        VStack(spacing: 28) {
            switch step {
            case 0: BrandMark().frame(width: 128, height: 128); text("Welcome to WristDeck", "Control beyond touch.")
            case 1: text("Three ways to control this Mac", "Use one, or combine them.")
                VStack(alignment: .leading, spacing: 16) { way("iphone", "iPhone", "A trackpad and keyboard. Also connects your Watch."); way("applewatch", "Apple Watch", "Point with your wrist, tap to click, turn the Crown."); way("airpodspro", "AirPods", "Nod, shake or tilt your head, on models with motion sensors.") }
            case 2: Image(systemName: "accessibility").font(.system(size: 54, weight: .light)).foregroundStyle(.tint); text("Allow control of this Mac", "macOS asks you to switch on WristDeck under Accessibility. It’s needed to move the pointer and press keys. You can turn it off at any time.")
                status(model.isTrusted, "Allowed", "Not allowed yet"); if !model.isTrusted { Button("Open Accessibility Settings") { model.requestAccessibility() }; Text("If WristDeck is already switched on there, switch it off and on again.").font(.callout).foregroundStyle(.secondary) }
            case 3: Image(systemName: "iphone.and.arrow.forward").font(.system(size: 54, weight: .light)).foregroundStyle(.tint); text("Pair your iPhone", "Open WristDeck on your iPhone and choose this Mac. Then type the code from your iPhone here.")
                if model.config.trustedDevices.isEmpty { if model.pairingOpenUntil == nil { Button("Look for iPhone") { model.openPairing() } } else { HStack { ProgressView().controlSize(.small); Text("Waiting for an iPhone") } }
                    if let m = model.pairingMessage { Text(m).foregroundStyle(.orange) }
                    Text("Can’t see this Mac on the iPhone? Allow Local Network for WristDeck on both devices, and keep Wi-Fi and Bluetooth on.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else { status(true, model.config.trustedDevices.map(\.name).joined(separator: ", ") + " paired", "") }
            case 4: text("What should steer the pointer?", "You can change this later in Air Mouse."); Picker("Steer with", selection: $model.config.preferences.cursorSource) { ForEach(InputSource.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } }.pickerStyle(.radioGroup).labelsHidden()
                if model.config.preferences.cursorSource == .headphones || model.headphones.isAuthorised == nil { Button("Allow AirPods Motion") { model.startHeadphones() }.disabled(!model.headphones.isSupported) }
            case 5: let s = model.config.preferences.cursorSource; LiveModel(source: s).frame(width: 280, height: 200); text("Set your neutral position", s == .headphones ? "Look straight at the screen and keep still." : "Rest your arm comfortably, point ahead and keep still.")
                Button(model.calibrating != nil ? "Hold Still…" : "Calibrate") { model.calibrate(s) }.disabled(model.calibrating != nil); if let m = model.calibrationMessage { Text(m).foregroundStyle(.secondary) }
            case 6: text("Move the pointer", "Turn on Air Mouse, then move your \(model.config.preferences.cursorSource == .headphones ? "head" : "wrist"). You can also use the iPhone trackpad.")
                Button(model.mode == .airMouse ? "Turn Off Air Mouse" : "Turn On Air Mouse") { model.setMode(model.mode == .airMouse ? .off : .airMouse) }.disabled(!model.isTrusted)
                if !model.isTrusted { Text("This needs the Accessibility permission from step 3.").foregroundStyle(.orange) }
                Text("Press \(model.config.preferences.emergencyStop.label) at any time to stop everything.").font(.callout).foregroundStyle(.secondary)
            case 7: text("Try a gesture", "Flick your wrist, twist it, or nod with AirPods in. Nothing runs during this test.")
                if let g = model.testEvents.first { Label(g.kind.title, systemImage: g.kind.symbol).font(.title.weight(.semibold)).foregroundStyle(.tint) } else { Text("Waiting for a gesture").foregroundStyle(.secondary) }
            case 8: Image(systemName: "square.stack").font(.system(size: 54, weight: .light)).foregroundStyle(.tint); text("Gestures follow the app you’re using", "A flick goes back in Safari and changes track in Spotify. Edit this in Application Profiles.")
            default: Image(systemName: "checkmark.circle").font(.system(size: 60, weight: .light)).foregroundStyle(.green); text("You’re set", "WristDeck stays in the menu bar. Motion control is off until you choose a mode.")
            }
        }
    }
    private func way(_ s: String, _ t: String, _ b: String) -> some View { HStack(spacing: 16) { Image(systemName: s).font(.title).frame(width: 40).foregroundStyle(.tint); VStack(alignment: .leading) { Text(t).font(.headline); Text(b).foregroundStyle(.secondary) } } }
}
