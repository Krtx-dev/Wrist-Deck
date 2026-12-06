import SwiftUI
import AppKit

struct DiagnosticsView: View {
    @EnvironmentObject private var diagnostics: DiagnosticsManager
    @EnvironmentObject private var devices: DeviceManager
    @EnvironmentObject private var permissions: PermissionsManager
    @EnvironmentObject private var airPods: AirPodsMotionService
    @EnvironmentObject private var router: InputEventRouter
    @EnvironmentObject private var simulator: DevelopmentSimulator
    @EnvironmentObject private var profiles: ProfileManager
    @State private var category: DiagnosticEntry.Category?
    @State private var errorsOnly = false
    @State private var hideSimulated = false

    private var filtered: [DiagnosticEntry] {
        diagnostics.entries.filter {
            (category == nil || $0.category == category) && (!errorsOnly || $0.isError) && (!hideSimulated || !$0.isSimulated)
        }
    }

    var body: some View {
        Page(title: "Diagnostics", subtitle: "Connection state, permissions and a local event log. Nothing here leaves this Mac.") {
            HStack(alignment: .top, spacing: 16) {
                Card("Connection", systemImage: "network") {
                    switch devices.serverState {
                    case .listening(let p): KeyValueRow(key: "Server", value: "Listening on \(p)", tone: .good)
                    case .failed(let m): KeyValueRow(key: "Server", value: m, tone: .bad)
                    case .starting: KeyValueRow(key: "Server", value: "Starting", tone: .warning)
                    case .stopped: KeyValueRow(key: "Server", value: "Stopped", tone: .neutral)
                    }
                    KeyValueRow(key: "Addresses", value: devices.addresses.map(\.address).joined(separator: ", ").ifEmpty("None"))
                    KeyValueRow(key: "Paired Watches", value: "\(devices.pairing.devices.count)")
                    KeyValueRow(key: "Connected", value: devices.connectedWatch?.device.name ?? "None", tone: devices.connectedWatch == nil ? .neutral : .good)
                    KeyValueRow(key: "Latency median / p95",
                                value: diagnostics.watchLatency.median.map { m in String(format: "%.0f / %.0f ms (%d samples)", m, diagnostics.watchLatency.p95 ?? m, diagnostics.watchLatency.count) } ?? "No data")
                    Text("Latency is input-to-Mac time using the Watch's synchronised clock; it is measured, not assumed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Card("Permissions", systemImage: "lock.shield") {
                    PermissionRow(title: "Accessibility", detail: "Keyboard, mouse, scroll and media events.", state: permissions.accessibility,
                                  actionTitle: "Open…") { permissions.openAccessibilitySettings() }
                    PermissionRow(title: "Motion", detail: "Headphone motion.", state: airPods.isSupported ? permissions.motion : .unavailable("n/a"),
                                  actionTitle: "Open…") { permissions.openMotionSettings() }
                    PermissionRow(title: "Local Network / Firewall", detail: "If the Watch cannot connect, allow incoming connections for WristDeck in the macOS firewall.",
                                  state: .unavailable("Not inspectable"), actionTitle: nil)
                    Button("Firewall Settings…") { permissions.openFirewallSettings() }.buttonStyle(.link)
                }
            }

            simulatorCard

            Card("Event Log", systemImage: "list.bullet.rectangle", trailing: AnyView(HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(diagnostics.exportText(), forType: .string)
                }
                Button("Clear", role: .destructive) { diagnostics.clear() }
            })) {
                HStack {
                    Picker("Category", selection: $category) {
                        Text("All").tag(DiagnosticEntry.Category?.none)
                        ForEach(DiagnosticEntry.Category.allCases, id: \.self) { Text($0.rawValue).tag(DiagnosticEntry.Category?.some($0)) }
                    }
                    .frame(width: 200)
                    Toggle("Errors only", isOn: $errorsOnly)
                    Toggle("Hide simulated", isOn: $hideSimulated)
                    Spacer()
                    Text("\(filtered.count) entries").font(.caption).foregroundStyle(.secondary)
                }
                if filtered.isEmpty {
                    EmptyStateView(systemImage: "tray", title: "No events", message: "Events appear here as devices connect and send input.")
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered.prefix(300)) { e in
                            LogRow(entry: e)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private var simulatorCard: some View {
        Card("Development Simulator", systemImage: "hammer", trailing: AnyView(SimulatedBadge())) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Generates mock Watch and AirPods events to exercise routing without hardware. Simulated events are always labelled and never shown as real device status.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Dry run — resolve actions but do not execute them", isOn: $router.simulatorDryRun)
                HStack(spacing: 6) {
                    Text("Crown").frame(width: 70, alignment: .leading)
                    Button("−0.2") { simulator.crown(-0.2) }
                    Button("−0.05") { simulator.crown(-0.05) }
                    Button("+0.05") { simulator.crown(0.05) }
                    Button("+0.2") { simulator.crown(0.2) }
                }
                HStack(spacing: 6) {
                    Text("Buttons").frame(width: 70, alignment: .leading)
                    ForEach(profiles.activeProfile.buttonPages.first?.buttons ?? []) { b in
                        Button { simulator.button(b.id) } label: { Image(systemName: b.action.symbol) }.help(b.action.name)
                    }
                }
                HStack(spacing: 6) {
                    Text("Head").frame(width: 70, alignment: .leading)
                    ForEach(HeadGesture.allCases) { g in
                        Button { simulator.headGesture(g) } label: { Image(systemName: g.symbol) }.help(g.title)
                    }
                }
                HStack(spacing: 6) {
                    Text("Pointer").frame(width: 70, alignment: .leading)
                    Button("←") { simulator.pointer(dx: -40, dy: 0) }
                    Button("→") { simulator.pointer(dx: 40, dy: 0) }
                    Button("↑") { simulator.pointer(dx: 0, dy: -40) }
                    Button("↓") { simulator.pointer(dx: 0, dy: 40) }
                    Button("Click") { simulator.click(.left) }
                    Spacer()
                    Button("Pause All") { simulator.pauseAll() }
                }
                if let o = simulator.lastOutcome {
                    HStack { StatusDot(tone: o.tone); Text(o.summary).font(.caption) }
                }
            }
            .controlSize(.small)
        }
    }
}

private struct LogRow: View {
    let entry: DiagnosticEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.timestamp.shortTime).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(entry.category.rawValue).font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if entry.isError { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption) }
                    Text(entry.title).font(.callout)
                    if entry.isSimulated { SimulatedBadge() }
                }
                if !entry.detail.isEmpty { Text(entry.detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if let l = entry.latencyMs { Text(String(format: "%.0f ms", l)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 5)
        .textSelection(.enabled)
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
