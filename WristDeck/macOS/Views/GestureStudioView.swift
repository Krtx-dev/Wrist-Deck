import SwiftUI

struct GestureStudioView: View {
    @EnvironmentObject private var airPods: AirPodsMotionService
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var simulator: DevelopmentSimulator
    @State private var flash = false

    var body: some View {
        Page(title: "Gesture Studio", subtitle: "Watch the live sensor signal, see what is recognised, and tune thresholds safely.") {
            Card("Live Signal", systemImage: "waveform.path.ecg",
                 trailing: AnyView(HStack {
                     if airPods.lastGestureWasSimulated && simulator.isPlaying { SimulatedBadge() }
                     StatusPill(text: airPods.isStreaming ? "Streaming" : "No live data", tone: airPods.isStreaming ? .good : .neutral)
                 })) {
                MotionTraceChart(trace: airPods.trace, thresholds: settings.settings.head)
                    .frame(height: 220)
                HStack(spacing: 16) {
                    legend("Pitch", .blue); legend("Yaw", .teal); legend("Roll", .indigo)
                    Spacer()
                    Text("Dashed lines: current thresholds").font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                Card("Recognised", systemImage: "hand.wave") {
                    VStack(alignment: .leading, spacing: 8) {
                        if let g = airPods.lastGesture {
                            HStack {
                                Image(systemName: g.gesture.symbol).font(.largeTitle)
                                VStack(alignment: .leading) {
                                    Text(g.gesture.title).font(.title2.weight(.semibold))
                                    Text(String(format: "Confidence %.0f%%", g.confidence * 100)).foregroundStyle(.secondary)
                                }
                                if airPods.lastGestureWasSimulated { SimulatedBadge() }
                            }
                            .scaleEffect(flash ? 1.04 : 1)
                            .animation(.easeOut(duration: 0.15), value: flash)
                        } else {
                            Text("Perform a gesture to see it here.").foregroundStyle(.secondary)
                        }
                        Toggle("Test mode — recognise without executing actions", isOn: $settings.settings.trainingMode)
                    }
                }
                Card("Simulator", systemImage: "play.rectangle", trailing: AnyView(SimulatedBadge())) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Plays synthetic head motion through the real recognizer. Output is labelled simulated and is not executed unless you allow it in Diagnostics.")
                            .font(.caption).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(SyntheticHeadMotion.Pattern.allCases) { p in
                                Button(p.title) { simulator.play(p) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(simulator.isPlaying)
                            }
                        }
                    }
                }
            }

            Card("Thresholds", systemImage: "slider.horizontal.3") {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                    GridRow {
                        ValueSlider(title: "Nod swing", value: $settings.settings.head.nodMinSwingDegrees, range: 4...25, format: deg)
                        ValueSlider(title: "Shake swing", value: $settings.settings.head.shakeMinSwingDegrees, range: 4...30, format: deg)
                    }
                    GridRow {
                        ValueSlider(title: "Minimum swing speed", value: $settings.settings.head.minSwingVelocity, range: 15...150, format: { "\(Int($0))°/s" })
                        ValueSlider(title: "Oscillation window", value: $settings.settings.head.oscillationWindow, range: 0.6...3, format: secs)
                    }
                    GridRow {
                        ValueSlider(title: "Tilt angle", value: $settings.settings.head.tiltDegrees, range: 8...40, format: deg)
                        ValueSlider(title: "Tilt hold", value: $settings.settings.head.tiltHold, range: 0.05...1, format: secs)
                    }
                    GridRow {
                        ValueSlider(title: "Look up/down angle", value: $settings.settings.head.lookDegrees, range: 10...45, format: deg)
                        ValueSlider(title: "Look hold", value: $settings.settings.head.lookHold, range: 0.2...2, format: secs)
                    }
                    GridRow {
                        Stepper("Nod swings required: \(settings.settings.head.nodSwings)", value: $settings.settings.head.nodSwings, in: 2...6)
                        Stepper("Shake swings required: \(settings.settings.head.shakeSwings)", value: $settings.settings.head.shakeSwings, in: 2...6)
                    }
                    GridRow {
                        ValueSlider(title: "Axis dominance", value: $settings.settings.head.dominanceRatio, range: 1.1...4, format: { String(format: "%.1f×", $0) },
                                    help: "How much the main axis must dominate the others.")
                        Button("Restore Default Thresholds") {
                            var t = HeadGestureThresholds()
                            t.invertPitch = settings.settings.head.invertPitch
                            t.swapTiltDirection = settings.settings.head.swapTiltDirection
                            settings.settings.head = t
                        }
                    }
                }
            }
        }
        .onAppear { airPods.addLiveViewer() }
        .onDisappear { airPods.removeLiveViewer() }
        .onChange(of: airPods.lastGestureDate) { _, _ in
            flash = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { flash = false }
        }
    }

    private func deg(_ v: Double) -> String { String(format: "%.0f°", v) }
    private func secs(_ v: Double) -> String { String(format: "%.2f s", v) }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 4) { Capsule().fill(color).frame(width: 14, height: 3); Text(name).font(.caption) }
    }
}

/// Rolling chart of the last few seconds of pitch / yaw / roll.
struct MotionTraceChart: View {
    let trace: [AirPodsMotionService.TracePoint]
    let thresholds: HeadGestureThresholds

    var body: some View {
        Canvas { ctx, size in
            let range = 45.0
            func y(_ v: Double) -> CGFloat { size.height / 2 - CGFloat(v.clamped(-range, range) / range) * size.height / 2 }
            // Grid
            for v in stride(from: -40.0, through: 40.0, by: 20) {
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(v))); $0.addLine(to: CGPoint(x: size.width, y: y(v))) },
                           with: .color(.secondary.opacity(v == 0 ? 0.5 : 0.15)), lineWidth: 0.5)
            }
            let scale = thresholds.scale
            for t in [thresholds.tiltDegrees * scale, thresholds.lookDegrees * scale] {
                for s in [-1.0, 1.0] {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(s * t))); $0.addLine(to: CGPoint(x: size.width, y: y(s * t))) },
                               with: .color(.orange.opacity(0.5)), style: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
                }
            }
            guard let last = trace.last else {
                ctx.draw(Text("No motion data").font(.callout).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let window = 6.0
            func x(_ t: TimeInterval) -> CGFloat { size.width * CGFloat(1 - (last.t - t) / window) }
            for (key, color) in [(\AirPodsMotionService.TracePoint.pitch, Color.blue), (\.yaw, .teal), (\.roll, .indigo)] {
                var path = Path()
                for (i, p) in trace.enumerated() {
                    let pt = CGPoint(x: x(p.t), y: y(p[keyPath: key]))
                    i == 0 ? path.move(to: pt) : path.addLine(to: pt)
                }
                ctx.stroke(path, with: .color(color), lineWidth: 1.5)
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel("Live head motion chart")
    }
}
