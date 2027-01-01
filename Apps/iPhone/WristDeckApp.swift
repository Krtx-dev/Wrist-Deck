import SwiftUI
import WristDeckCore

@main struct WristDeckApp: App {
    @State private var model = PhoneModel.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup { RootView().environment(model).tint(Color("AccentColor")) }
            .onChange(of: phase, initial: true) { _, p in if p == .active { model.becameActive() } else if p == .background { model.becameInactive() } }
    }
}

struct RootView: View {
    @Environment(PhoneModel.self) private var model
    @State private var tab = Tab.control
    enum Tab { case control, remote, devices, settings }
    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("Trackpad", systemImage: "rectangle.and.hand.point.up.left", value: Tab.control) { NavigationStack { gate { TrackpadView() } } }
            SwiftUI.Tab("Remote", systemImage: "square.grid.2x2", value: Tab.remote) { NavigationStack { gate { RemoteView() } } }
            SwiftUI.Tab("Devices", systemImage: "laptopcomputer.and.iphone", value: Tab.devices) { NavigationStack { DevicesView() } }
            SwiftUI.Tab("Settings", systemImage: "gearshape", value: Tab.settings) { NavigationStack { SettingsView() } }
        }
        .overlay { if model.isLocked { LockView() } }
        .sheet(isPresented: Binding(get: { if case .pairing = model.phase { true } else { false } }, set: { if !$0 { model.confirm(false) } })) { PairingView().presentationDetents([.medium]).interactiveDismissDisabled() }
        .alert("Confirm on your Mac?", isPresented: Binding(get: { model.host.pendingConfirmation != nil }, set: { _ in })) { Button(model.host.pendingConfirmation ?? "Confirm") { model.send(.confirm(true)) }; Button("Cancel", role: .cancel) { model.send(.confirm(false)) } } message: { Text("This action needs a second tap.") }
    }
    @ViewBuilder private func gate(@ViewBuilder _ c: () -> some View) -> some View {
        if model.isConnected { c() } else {
            ContentUnavailableView { Label(title, systemImage: "laptopcomputer") } description: { Text(model.problem ?? "Open WristDeck on your Mac, then choose it in Devices.") } actions: { Button("Show Devices") { tab = .devices }.buttonStyle(.borderedProminent) }
        }
    }
    private var title: String { if case .connecting(let n) = model.phase { "Connecting to \(n)" } else { "Not connected" } }
}

/// Covers everything until the owner proves it's them.
struct LockView: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        ContentUnavailableView { Label("WristDeck is locked", systemImage: "lock.fill") } description: { Text(model.unlockProblem ?? "This iPhone can control your Mac, so confirm it’s you.") } actions: { Button("Unlock") { model.unlock() }.buttonStyle(.borderedProminent) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(uiColor: .systemBackground)).accessibilityAddTraits(.isModal)
    }
}
struct PairingView: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        if case .pairing(let code, let mac, let accepted, let done) = model.phase {
            VStack(spacing: 20) {
                Text("Pair with \(mac)?").font(.title2.bold())
                Text("\(code.prefix(3)) \(code.suffix(3))").font(.system(size: 52, weight: .semibold, design: .rounded)).monospacedDigit().accessibilityLabel("Code " + code.map(String.init).joined(separator: " "))
                Text(accepted ? "Does your Mac say “Code accepted”? Confirm only if it does." : "Type this code on your Mac.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                if done { HStack { ProgressView(); Text("Finishing") } } else { Button { model.confirm(true) } label: { Text("Confirm").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!accepted) }
                Button("Cancel", role: .cancel) { model.confirm(false) }
            }.padding(28)
        }
    }
}

struct ConnectionBar: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        HStack {
            Circle().fill(model.host.isPaused ? .orange : model.host.canControl ? .green : .orange).frame(width: 8, height: 8)
            Text(model.host.resumeOnMacOnly ? "Stopped at the Mac. Resume there" : model.host.isPaused ? "Paused" : model.host.canControl ? model.host.macName : "Allow Accessibility on the Mac").lineLimit(1)
            Spacer(); if let l = model.latency { Text(l < 1 ? "<1 ms" : "\(Int(l)) ms").foregroundStyle(.secondary).monospacedDigit() }
        }.font(.subheadline).accessibilityElement(children: .combine)
    }
}
struct StopButton: ToolbarContent {
    @Environment(PhoneModel.self) private var model
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if model.host.isPaused { Button("Resume", systemImage: "play.fill") { model.send(.setPaused(false)) }.disabled(model.host.resumeOnMacOnly) }
            else { Button("Stop Everything", systemImage: "hand.raised.fill", role: .destructive) { model.send(.emergencyStop) }.tint(.red) }
        }
    }
}
