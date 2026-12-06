import SwiftUI

struct WatchPageView: View {
    @EnvironmentObject private var devices: DeviceManager
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var profiles: ProfileManager
    @EnvironmentObject private var diagnostics: DiagnosticsManager
    @State private var confirmReset = false

    var body: some View {
        Page(title: "Apple Watch", subtitle: "Pair your Watch and tune how the Digital Crown and Action Pad control this Mac.") {
            pairingCard
            HStack(alignment: .top, spacing: 16) {
                crownCard
                VStack(spacing: 16) {
                    CrownResponsePreview(settings: settings.settings.crown, mode: profiles.activeProfile.crown.mode)
                    pointerCard
                }
            }
            actionPadPreview
        }
        .confirmationDialog("Remove all paired Watches?", isPresented: $confirmReset) {
            Button("Reset Pairing", role: .destructive) { devices.resetAllPairings() }
        } message: { Text("Every Watch will need to pair again.") }
    }

    // MARK: Pairing

    private var pairingCard: some View {
        Card("Pairing", systemImage: "link") {
            VStack(alignment: .leading, spacing: 12) {
                if let code = devices.pairing.code {
                    PairingCodePanel(code: code, addresses: devices.addresses, port: devices.listeningPort) { devices.cancelPairingCode() }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pair a new Watch").font(.body.weight(.medium))
                            Text("Open WristDeck on your Watch, choose Pair, and enter the address and code shown here.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Pair New Watch…") { devices.generatePairingCode() }
                            .buttonStyle(.borderedProminent)
                            .disabled(devices.listeningPort == nil)
                    }
                }

                ForEach(devices.pairing.pending.filter { $0.state == .pending }) { p in
                    HStack {
                        Image(systemName: "exclamationmark.shield").foregroundStyle(.orange)
                        Text("“\(p.deviceName)” wants to pair. Verification code \(p.sas).")
                        Spacer()
                        Button("Decline") { devices.reject(p.id) }
                        Button("Approve") { devices.approve(p.id) }.buttonStyle(.borderedProminent)
                    }
                }

                Divider()
                if devices.pairing.devices.isEmpty {
                    Text("No paired Watches.").foregroundStyle(.secondary)
                } else {
                    ForEach(devices.pairing.devices) { d in
                        HStack {
                            Image(systemName: "applewatch")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(d.name).font(.body.weight(.medium))
                                Text("Paired \(d.pairedAt.formatted(date: .abbreviated, time: .shortened))" + (d.lastSeen.map { " · last seen \($0.formatted(.relative(presentation: .named)))" } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if devices.sessions[d.id] != nil { StatusPill(text: "Connected", tone: .good) }
                            Button("Unpair", role: .destructive) { devices.unpair(d) }
                        }
                    }
                    Button("Reset All Pairings…", role: .destructive) { confirmReset = true }.buttonStyle(.link)
                }
            }
        }
    }

    // MARK: Crown

    private var crownCard: some View {
        Card("Digital Crown", systemImage: "digitalcrown.horizontal.arrow.clockwise") {
            VStack(alignment: .leading, spacing: 12) {
                KeyValueRow(key: "Mode in “\(profiles.activeProfile.name)”", value: profiles.activeProfile.crown.mode.title)
                ValueSlider(title: "Sensitivity", value: $settings.settings.crown.sensitivity, range: 0.1...5, format: { String(format: "%.1f×", $0) })
                ValueSlider(title: "Scroll multiplier", value: $settings.settings.crown.scrollMultiplier, range: 0.25...8, format: { String(format: "%.2f×", $0) })
                ValueSlider(title: "Acceleration", value: $settings.settings.crown.acceleration, range: 0...1, format: { String(format: "%.0f%%", $0 * 100) })
                ValueSlider(title: "Step size (discrete modes)", value: $settings.settings.crown.stepSize, range: 0.02...1, format: { String(format: "%.2f", $0) },
                            help: "Crown travel needed for one volume, tab, slide or timeline step.")
                ValueSlider(title: "Step cooldown", value: $settings.settings.crown.cooldownMs, range: 0...500, step: 10, format: { "\(Int($0)) ms" })
                Toggle("Reverse direction", isOn: $settings.settings.crown.reversed)
                Toggle("Continuous (pixel) scrolling", isOn: $settings.settings.crown.continuousScroll)
                Toggle("Crown haptics on Watch", isOn: $settings.settings.crown.hapticsEnabled)
            }
        }
    }

    private var pointerCard: some View {
        Card("Motion Pointer", systemImage: "cursorarrow.motionlines", trailing: AnyView(ExperimentalBadge())) {
            VStack(alignment: .leading, spacing: 10) {
                ValueSlider(title: "Pointer speed", value: $settings.settings.pointerSpeed, range: 0.25...4, format: { String(format: "%.2f×", $0) })
                Toggle("Allow wrist flick gestures", isOn: $settings.settings.wristGesturesEnabled)
                Text("Dead zone, smoothing and drift correction are adjusted on the Watch, where the sensor data is processed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var actionPadPreview: some View {
        Card("Action Pad · \(profiles.activeProfile.name)", systemImage: "square.grid.2x2") {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(profiles.activeProfile.buttonPages) { page in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(page.name).font(.caption).foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.fixed(84)), GridItem(.fixed(84))], spacing: 6) {
                                ForEach(page.buttons) { b in
                                    VStack(spacing: 4) {
                                        Image(systemName: b.action.symbol).font(.title3)
                                        Text(b.action.name).font(.caption2).lineLimit(1)
                                    }
                                    .frame(width: 84, height: 56)
                                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .foregroundStyle(.white)
                    }
                }
            }
            Text("Edit buttons in Profiles. Changes are pushed to the Watch automatically.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PairingCodePanel: View {
    let code: PairingCode
    let addresses: [LocalInterfaceAddress]
    let port: UInt16?
    let cancel: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let remaining = max(0, Int(code.expiresAt.timeIntervalSince(ctx.date)))
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mac address").font(.caption).foregroundStyle(.secondary)
                    if addresses.isEmpty {
                        Text("No local network").font(.title3).foregroundStyle(.red)
                    } else {
                        ForEach(addresses) { a in
                            Text(a.address).font(.system(.title2, design: .monospaced).weight(.semibold)).textSelection(.enabled)
                            Text(a.displayName).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if let port { Text("Port \(port)").font(.caption).foregroundStyle(.secondary) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pairing code").font(.caption).foregroundStyle(.secondary)
                    Text(code.formatted).font(.system(size: 34, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                    ProgressView(value: Double(remaining), total: PairingManager.codeLifetime)
                        .frame(width: 160)
                    Text("Expires in \(remaining) s · single use").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", action: cancel)
            }
        }
    }
}

/// Visualises how Crown velocity maps to scroll distance for the current settings.
struct CrownResponsePreview: View {
    let settings: CrownSettings
    let mode: CrownMode

    var body: some View {
        Card("Crown Response", systemImage: "chart.xyaxis.line") {
            Canvas { ctx, size in
                let interp = CrownInterpreter(settings: settings)
                var path = Path()
                let maxV = CrownInterpreter.referenceVelocity * 1.25
                let maxY = 1 + 3 * 1.0 // max acceleration factor
                for i in 0...60 {
                    let v = Double(i) / 60 * maxV
                    let f = interp.accelerationFactor(velocity: v)
                    let p = CGPoint(x: size.width * CGFloat(v / maxV), y: size.height * (1 - CGFloat((f - 1) / (maxY - 1)) * 0.9) - 4)
                    i == 0 ? path.move(to: p) : path.addLine(to: p)
                }
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: size.height - 4)); $0.addLine(to: CGPoint(x: size.width, y: size.height - 4)) },
                           with: .color(.secondary.opacity(0.4)), lineWidth: 0.5)
                ctx.stroke(path, with: .color(.accentColor), lineWidth: 2)
            }
            .frame(height: 80)
            .accessibilityLabel("Acceleration curve")
            HStack {
                Text("Slow").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(mode.isScroll ? String(format: "~%.0f px per Crown unit at rest", CrownInterpreter.basePixelsPerUnit * settings.sensitivity * settings.scrollMultiplier)
                     : String(format: "1 step per %.2f Crown units", settings.stepSize / max(settings.sensitivity, 0.1)))
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("Fast").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
