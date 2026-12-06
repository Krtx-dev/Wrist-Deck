import SwiftUI

struct AirPodsPageView: View {
    @EnvironmentObject private var airPods: AirPodsMotionService
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var profiles: ProfileManager
    @EnvironmentObject private var permissions: PermissionsManager

    var body: some View {
        Page(title: "AirPods", subtitle: "Head gestures from motion-capable headphones connected to this Mac.") {
            statusCard
            HStack(alignment: .top, spacing: 16) {
                Card("Live Orientation", systemImage: "move.3d") {
                    OrientationGauges(angles: airPods.angles, active: airPods.isStreaming)
                    if !airPods.isStreaming {
                        Text("Live data appears while headphones are connected and tracking.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(String(format: "%.0f samples/s", airPods.sampleRateHz)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                calibrationCard
            }
            recognitionCard
            gestureMappingCard
        }
        .onAppear { airPods.addLiveViewer() }
        .onDisappear { airPods.removeLiveViewer() }
    }

    private var statusCard: some View {
        Card("Status", systemImage: "airpodspro") {
            VStack(alignment: .leading, spacing: 10) {
                KeyValueRow(key: "Motion tracking", value: airPods.isSupported ? "Available on this Mac" : "Not available", tone: airPods.isSupported ? .good : .bad)
                KeyValueRow(key: "Permission", value: permissions.motion.title, tone: permissions.motion.isGranted ? .good : (permissions.motion == .notDetermined ? .warning : .bad))
                KeyValueRow(key: "Headphones", value: airPods.isConnected ? "Connected" : "Not connected", tone: airPods.isConnected ? .good : .neutral)
                KeyValueRow(key: "Active profile", value: profiles.activeProfile.name)
                Toggle("Recognise head gestures", isOn: $settings.settings.airPodsGesturesEnabled)
                    .disabled(!airPods.isSupported)
                if permissions.motion == .denied || permissions.motion == .restricted {
                    HStack {
                        Text("Motion access is required. Enable WristDeck in Privacy & Security › Motion & Fitness.").font(.caption).foregroundStyle(.red)
                        Button("Open Settings…") { permissions.openMotionSettings() }
                    }
                } else if permissions.motion == .notDetermined && airPods.isSupported {
                    Text("macOS asks for motion access the first time tracking starts.").font(.caption).foregroundStyle(.secondary)
                }
                if let e = airPods.lastError { Text(e).font(.caption).foregroundStyle(.red) }
                Text("Requires AirPods (3rd gen), AirPods Pro, AirPods Max or Beats with head tracking, connected to this Mac. Stem presses cannot be programmed through public APIs, so WristDeck uses head motion instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var calibrationCard: some View {
        Card("Neutral Pose", systemImage: "scope") {
            VStack(alignment: .leading, spacing: 10) {
                switch airPods.calibration {
                case .uncalibrated:
                    Text("Not calibrated. The first sample is used as a provisional neutral pose.").foregroundStyle(.secondary)
                case .calibrating(let p):
                    ProgressView(value: p) { Text("Hold your head still, looking at the screen…") }
                case .calibrated(let d):
                    Label("Calibrated \(d.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle").foregroundStyle(.green)
                case .failed(let m):
                    Label(m, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                HStack {
                    if case .calibrating = airPods.calibration {
                        Button("Cancel") { airPods.cancelCalibration() }
                    } else {
                        Button("Calibrate Neutral Pose") { airPods.beginCalibration() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!airPods.isSupported || !airPods.isConnected)
                    }
                    Button("Clear") { airPods.clearCalibration() }
                }
                Text("Sit normally and look at the centre of your screen. Gestures are measured relative to this pose.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var recognitionCard: some View {
        Card("Recognition", systemImage: "waveform") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading) {
                        Text("Last gesture").font(.caption).foregroundStyle(.secondary)
                        if let g = airPods.lastGesture {
                            HStack {
                                Label(g.gesture.title, systemImage: g.gesture.symbol).font(.title2.weight(.semibold))
                                if airPods.lastGestureWasSimulated { SimulatedBadge() }
                            }
                        } else {
                            Text("—").font(.title2)
                        }
                    }
                    Spacer()
                    if let g = airPods.lastGesture {
                        VStack(alignment: .trailing) {
                            Text("Confidence").font(.caption).foregroundStyle(.secondary)
                            Gauge(value: g.confidence) { EmptyView() } currentValueLabel: { Text(String(format: "%.0f%%", g.confidence * 100)) }
                                .gaugeStyle(.accessoryCircularCapacity)
                                .tint(g.confidence >= settings.settings.gestureConfidenceThreshold ? .green : .orange)
                        }
                    }
                }
                ValueSlider(title: "Gesture sensitivity", value: $settings.settings.head.sensitivity, range: 0.4...2.5, format: { String(format: "%.1f×", $0) },
                            help: "Higher values accept smaller, slower movements (more accidental triggers).")
                ValueSlider(title: "Cooldown after a gesture", value: $settings.settings.head.cooldown, range: 0.3...3, format: { String(format: "%.1f s", $0) })
                ValueSlider(title: "Minimum confidence", value: $settings.settings.gestureConfidenceThreshold, range: 0.3...0.95, format: { String(format: "%.0f%%", $0 * 100) })
                ValueSlider(title: "Motion smoothing", value: $settings.settings.head.smoothing, range: 0...0.9, format: { String(format: "%.0f%%", $0 * 100) })
                Toggle("Training mode (show gestures without executing)", isOn: $settings.settings.trainingMode)
                Toggle("Swap left/right tilt", isOn: $settings.settings.head.swapTiltDirection)
                Toggle("Invert up/down", isOn: $settings.settings.head.invertPitch)
            }
        }
    }

    private var gestureMappingCard: some View {
        Card("Gestures in “\(profiles.activeProfile.name)”", systemImage: "list.bullet") {
            VStack(spacing: 8) {
                ForEach(profiles.activeProfile.headGestures) { b in
                    HStack {
                        Label(b.gesture.title, systemImage: b.gesture.symbol).frame(width: 180, alignment: .leading)
                        if b.gesture.isExperimental { ExperimentalBadge() }
                        Spacer()
                        Text(b.action.name).foregroundStyle(b.isEnabled ? .primary : .secondary)
                        StatusPill(text: b.isEnabled ? "On" : "Off", tone: b.isEnabled ? .good : .neutral)
                    }
                    .help(b.gesture.explanation)
                }
                Text("Change mappings in Profiles; fine-tune thresholds in Gesture Studio.").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Three horizontal gauges for pitch / yaw / roll relative to neutral.
struct OrientationGauges: View {
    let angles: AirPodsMotionService.Angles
    let active: Bool

    var body: some View {
        VStack(spacing: 10) {
            row("Pitch (nod)", angles.pitch, .blue)
            row("Yaw (turn)", angles.yaw, .teal)
            row("Roll (tilt)", angles.roll, .indigo)
        }
        .opacity(active ? 1 : 0.4)
    }

    private func row(_ title: String, _ value: Double, _ color: Color) -> some View {
        HStack {
            Text(title).font(.caption).frame(width: 80, alignment: .leading)
            GeometryReader { geo in
                let w = geo.size.width
                let x = CGFloat((value.clamped(-45, 45) + 45) / 90) * w
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).frame(height: 6)
                    Rectangle().fill(.secondary).frame(width: 1, height: 12).offset(x: w / 2)
                    Capsule().fill(color).frame(width: abs(x - w / 2), height: 6).offset(x: min(x, w / 2))
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            Text(String(format: "%+5.1f°", value)).font(.caption.monospacedDigit()).frame(width: 56, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(String(format: "%.0f degrees", value))
    }
}
