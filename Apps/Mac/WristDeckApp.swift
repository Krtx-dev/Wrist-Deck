import SwiftUI
import WristDeckCore

@main struct WristDeckApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("WristDeck", id: "main") {
            RootView().environment(model).frame(minWidth: 860, minHeight: 560)
                .onAppear { model.openWindow = { openWindow(id: $0) } }
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .appInfo) { Button("About WristDeck") { openWindow(id: "about") } }
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Control") {
                Button(model.isPaused ? "Resume Input" : "Pause Input") { model.setPaused(!model.isPaused) }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Recenter") { model.recenter() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                ForEach(ControlMode.allCases) { m in Toggle(m.title, isOn: Binding(get: { model.mode == m }, set: { if $0 { model.setMode(m) } })) }
                Divider()
                Button("Stop Everything") { model.emergencyStop() }
            }
            CommandGroup(replacing: .help) {
                Button("Demonstration Guide") { openWindow(id: "guide") }
                Button("Demo Presentation") { openWindow(id: "demo") }
                Button("Practice Area") { openWindow(id: "practice") }
                Divider()
                Button("Show Setup Again") { model.config.preferences.onboardingComplete = false; openWindow(id: "main") }
            }
        }
        Window("Demo Presentation", id: "demo") { DemoPresentation(demo: model.demo).frame(minWidth: 960, minHeight: 600) }.defaultSize(width: 1200, height: 750)
        Window("Practice Area", id: "practice") { PracticeView() }.windowResizability(.contentMinSize)
        Window("Demonstration", id: "guide") { DemoGuide().environment(model) }.defaultSize(width: 460, height: 640)
        Window("About WristDeck", id: "about") { AboutView() }.windowResizability(.contentSize)
        MenuBarExtra { MenuBarView().environment(model) } label: { MenuBarLabel().environment(model) }.menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var overlay: OverlayController?
    func applicationDidFinishLaunching(_ n: Notification) { MainActor.assumeIsolated { overlay = OverlayController(model: .shared) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { AppModel.shared.prepareToQuit() } }
}

struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Image(systemName: model.isPaused ? "pause.circle" : model.mode == .off ? "applewatch" : "applewatch.radiowaves.left.and.right")
            .accessibilityLabel("WristDeck, \(model.isPaused ? "paused" : model.mode.title)")
    }
}

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    private func open(_ d: Destination?) { if let d { Navigation.shared.selection = d }; openWindow(id: "main"); NSApp.activate() }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("WristDeck").font(.headline); Spacer(); Text(model.statusLine).font(.callout).foregroundStyle(model.isPaused ? .orange : .secondary) }
            Button { model.isPaused ? model.setPaused(false) : model.setPaused(true) } label: { Label(model.isPaused ? "Resume Input" : "Pause All Input", systemImage: model.isPaused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity) }
                .controlSize(.large).buttonStyle(.borderedProminent).tint(model.isPaused ? .green : .accentColor)
            VStack(spacing: 2) { ForEach(ControlMode.allCases) { m in
                Button { model.setMode(m) } label: {
                    HStack { Image(systemName: m.symbol).frame(width: 22); Text(m.title); Spacer(); if model.mode == m { Image(systemName: "checkmark").foregroundStyle(.tint) } }.contentShape(.rect).padding(.vertical, 5)
                }.buttonStyle(.plain).accessibilityAddTraits(model.mode == m ? .isSelected : [])
            } }
            Divider()
            LabeledContent("Profile", value: model.activeProfile?.name ?? "None")
            if model.devices.isEmpty && !model.headphones.isConnected { Text("No devices connected").foregroundStyle(.secondary) }
            ForEach(model.devices) { d in LabeledContent { if let l = d.latency { Text("\(Int(l)) ms").monospacedDigit() } } label: { Label(d.info.name, systemImage: d.info.kind == .watch ? "applewatch" : "iphone") } }
            if model.headphones.isConnected { Label("AirPods", systemImage: "airpodspro") }
            Divider()
            HStack { Button("Recenter") { model.recenter() }; Spacer(); Button("Open") { open(nil) }; Button("Settings") { open(.settings) }; Button("Quit") { NSApp.terminate(nil) } }.controlSize(.small)
        }.padding(14).frame(width: 290)
    }
}
extension AppModel {
    var statusLine: String { isPaused ? "Paused" : !isTrusted ? "Needs permission" : mode == .off ? "Ready" : mode.title }
}

// MARK: Overlay

@MainActor final class OverlayController {
    private let panel: NSPanel
    init(model: AppModel) {
        panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 420, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.level = .statusBar; panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]; panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: OverlayView(place: { [weak panel] in
            guard let panel, let s = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
            panel.setFrameOrigin(.init(x: s.frame.midX - 210, y: s.visibleFrame.minY + 48)); panel.orderFrontRegardless()
        }, hide: { [weak panel] in panel?.orderOut(nil) }).environment(model))
    }
}
struct OverlayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let place: () -> Void, hide: () -> Void
    @State private var shown: OverlayMessage?
    var body: some View {
        ZStack {
            if let m = shown {
                HStack(spacing: 12) {
                    Image(systemName: m.symbol).font(.title2).foregroundStyle(m.tint).frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) { Text(m.title).font(.headline).lineLimit(1); if !m.detail.isEmpty { Text(m.detail).font(.callout).foregroundStyle(.secondary).lineLimit(2) } }
                }.padding(.horizontal, 18).padding(.vertical, 12).surface(Capsule())
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
            }
        }.frame(width: 420, height: 120)
            .onChange(of: model.overlay) { _, m in
                if m != nil { place() }
                withAnimation(.spring(duration: 0.28)) { shown = m } completion: { if model.overlay == nil { hide() } }
            }
    }
}
extension View {
    /// Liquid Glass where the system has it, standard material elsewhere.
    @ViewBuilder func surface(_ s: some Shape) -> some View {
        if #available(macOS 26, *) { glassEffect(.regular, in: s) } else { background(.regularMaterial, in: s).overlay(s.stroke(.separator)) }
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 14) {
            BrandMark().frame(width: 96, height: 96)
            Text("WristDeck").font(.largeTitle.weight(.semibold)); Text("Control beyond touch.").foregroundStyle(.secondary)
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")").font(.callout).monospacedDigit()
            Text("WristDeck is an independent app. Apple Watch, AirPods, iPhone and Mac are trademarks of Apple Inc.").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(36).frame(width: 340)
    }
}
