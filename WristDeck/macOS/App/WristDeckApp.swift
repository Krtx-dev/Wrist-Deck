import SwiftUI

@main
struct WristDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var env = AppEnvironment.shared

    var body: some Scene {
        Window("WristDeck", id: "main") {
            MainView()
                .injecting(env)
                .frame(minWidth: 880, minHeight: 600)
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(env.router.isPaused ? "Resume All Input" : "Pause All Input") { env.router.togglePause() }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarView().injecting(env)
        } label: {
            MenuBarIcon(router: env.router, settings: env.settings)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppEnvironment.shared.start() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private struct MenuBarIcon: View {
    @ObservedObject var router: InputEventRouter
    @ObservedObject var settings: SettingsStore

    var body: some View {
        let armed = !router.isPaused && (settings.settings.watchInputEnabled || settings.settings.airPodsGesturesEnabled)
        Image(systemName: router.isPaused ? "pause.circle" : (armed ? "applewatch.radiowaves.left.and.right" : "applewatch"))
            .accessibilityLabel(router.isPaused ? "WristDeck paused" : (armed ? "WristDeck armed" : "WristDeck idle"))
    }
}
