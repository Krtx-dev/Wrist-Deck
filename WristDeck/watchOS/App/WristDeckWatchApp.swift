import SwiftUI

@main
struct WristDeckWatchApp: App {
    @StateObject private var model = WatchAppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.connection)
                .environmentObject(model.settings)
                .environmentObject(model.motion)
        }
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(phase)
        }
    }
}
