import SwiftUI

struct RootView: View {
    @EnvironmentObject private var connection: WatchConnectionClient

    var body: some View {
        NavigationStack {
            if connection.isPaired {
                HomeView()
            } else {
                PairingView()
            }
        }
    }
}

/// Compact connection indicator used on every screen.
struct ConnectionBadge: View {
    @EnvironmentObject private var model: WatchAppModel
    @EnvironmentObject private var connection: WatchConnectionClient

    var color: Color {
        if model.isPaused || connection.status?.isPaused == true { return .orange }
        switch connection.state {
        case .connected: return .green
        case .connecting, .reconnecting, .pairing, .awaitingApproval: return .yellow
        default: return .red
        }
    }

    var label: String {
        if model.isPaused { return "Paused" }
        if connection.status?.isPaused == true { return "Mac Paused" }
        return connection.state.title
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Connection: \(label)")
    }
}

struct HomeView: View {
    @EnvironmentObject private var model: WatchAppModel
    @EnvironmentObject private var connection: WatchConnectionClient

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    ConnectionBadge()
                    Text(connection.serverName ?? "Mac").font(.headline).lineLimit(1)
                    if let profile = connection.configuration?.activeProfile {
                        Label(profile.name, systemImage: profile.symbol).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let mode = connection.configuration?.crownMode {
                        Label(mode.title, systemImage: "digitalcrown.horizontal.arrow.clockwise").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)

                Button {
                    model.togglePause()
                } label: {
                    Label(model.isPaused ? "Resume" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .tint(model.isPaused ? .green : .orange)
                .buttonStyle(.borderedProminent)
                .listRowBackground(Color.clear)

                if case .connected = connection.state {} else if connection.state != .connecting {
                    Button("Reconnect", systemImage: "arrow.clockwise") { connection.retry() }
                }
                if let e = connection.lastError, connection.state != .connected {
                    Text(e.userMessage).font(.caption2).foregroundStyle(.red)
                }
            }

            Section("Control") {
                NavigationLink { CrownControlView() } label: { Label("Crown Control", systemImage: "digitalcrown.horizontal.arrow.clockwise") }
                NavigationLink { ActionPadView() } label: { Label("Action Pad", systemImage: "square.grid.2x2") }
                NavigationLink { MouseControlView() } label: { Label("Mouse Control", systemImage: "cursorarrow.motionlines") }
            }

            Section {
                NavigationLink { ProfilesView() } label: { Label("Profiles", systemImage: "person.2.crop.square.stack") }
                NavigationLink { WatchSettingsView() } label: { Label("Settings", systemImage: "gear") }
                Button(role: .destructive) { model.emergencyStopMac() } label: {
                    Label("Stop All Mac Input", systemImage: "hand.raised.fill")
                }
                .disabled(!connection.state.canSendInput)
            } footer: {
                Text("Stops input from every device. Resume on the Mac.").font(.caption2)
            }
        }
        .navigationTitle("WristDeck")
    }
}
