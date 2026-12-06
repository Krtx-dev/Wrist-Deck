import SwiftUI

extension View {
    /// Supplies every observable service to a view hierarchy.
    func injecting(_ env: AppEnvironment) -> some View {
        self
            .environmentObject(env)
            .environmentObject(env.settings)
            .environmentObject(env.diagnostics)
            .environmentObject(env.permissions)
            .environmentObject(env.profiles)
            .environmentObject(env.router)
            .environmentObject(env.airPods)
            .environmentObject(env.devices)
            .environmentObject(env.simulator)
    }
}
