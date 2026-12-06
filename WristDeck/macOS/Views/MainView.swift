import SwiftUI

struct MainView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var router: InputEventRouter
    @EnvironmentObject private var devices: DeviceManager
    @EnvironmentObject private var airPods: AirPodsMotionService
    @State private var selection: SidebarItem? = .overview
    @State private var showOnboarding = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(SidebarItem.allCases) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .safeAreaInset(edge: .bottom) { SidebarStatus().padding(12) }
        } detail: {
            VStack(spacing: 0) {
                if router.isPaused { PausedBanner() }
                detail
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    router.togglePause()
                } label: {
                    Label(router.isPaused ? "Resume" : "Pause All", systemImage: router.isPaused ? "play.fill" : "pause.fill")
                }
                .help(router.isPaused ? "Resume input from all devices" : "Immediately stop executing input from all devices (\(settings.settings.emergencyHotKey.title))")
            }
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView { showOnboarding = false }
                .injecting(env)
        }
        .onAppear { if !settings.settings.hasCompletedOnboarding { showOnboarding = true } }
    }

    @ViewBuilder private var detail: some View {
        switch selection ?? .overview {
        case .overview: OverviewView(selection: $selection)
        case .watch: WatchPageView()
        case .airpods: AirPodsPageView()
        case .actions: ActionsView()
        case .profiles: ProfilesView()
        case .gestureStudio: GestureStudioView()
        case .diagnostics: DiagnosticsView()
        case .settings: SettingsView(showOnboarding: $showOnboarding)
        }
    }
}

private struct PausedBanner: View {
    @EnvironmentObject private var router: InputEventRouter

    var body: some View {
        HStack {
            Image(systemName: "pause.circle.fill")
            Text("All input is paused").fontWeight(.medium)
            if let r = router.pauseReason { Text("· \(r)").foregroundStyle(.secondary) }
            Spacer()
            Button("Resume") { router.resume() }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.orange.opacity(0.15))
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct SidebarStatus: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var router: InputEventRouter
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var profiles: ProfileManager

    var body: some View {
        let armed = !router.isPaused && (settings.settings.watchInputEnabled || settings.settings.airPodsGesturesEnabled)
        VStack(alignment: .leading, spacing: 4) {
            StatusPill(text: router.isPaused ? "Paused" : (armed ? "Armed" : "Idle"), tone: router.isPaused ? .warning : (armed ? .good : .neutral))
            Text(profiles.activeProfile.name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Scrollable page scaffold with consistent margins.
struct Page<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: title, subtitle: subtitle)
                content
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
