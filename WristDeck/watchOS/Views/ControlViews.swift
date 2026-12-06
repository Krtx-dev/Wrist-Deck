import SwiftUI

/// Full-screen Crown capture. Crown input only works while this view is focused inside the
/// WristDeck app; watchOS does not allow apps to capture the Crown globally.
struct CrownControlView: View {
    @EnvironmentObject private var model: WatchAppModel
    @EnvironmentObject private var connection: WatchConnectionClient
    @EnvironmentObject private var settings: WatchSettings

    var body: some View {
        CrownSurface(crown: model.crown, haptics: settings.hapticsEnabled && (connection.configuration?.crown.hapticsEnabled ?? true))
            .navigationTitle("Crown")
            .onAppear { model.activeMode = .crown }
            .onDisappear { model.activeMode = .none; model.crown.reset() }
    }
}

private struct CrownSurface: View {
    @EnvironmentObject private var model: WatchAppModel
    @EnvironmentObject private var connection: WatchConnectionClient
    @ObservedObject var crown: CrownInputController
    let haptics: Bool
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            ConnectionBadge()
            Image(systemName: connection.configuration?.crownMode.symbol ?? "digitalcrown.horizontal.arrow.clockwise")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(crown.isTurning ? Color.accentColor : .secondary)
                .symbolEffect(.bounce, value: crown.isTurning)
            Text(connection.configuration?.crownMode.title ?? "Crown")
                .font(.headline)
            Text(connection.configuration?.activeProfile.name ?? "")
                .font(.caption2).foregroundStyle(.secondary)
            Text(model.isPaused ? "Paused" : (model.canSend ? "Turn the Digital Crown" : "Not connected"))
                .font(.caption2)
                .foregroundStyle(model.canSend ? Color.secondary : Color.orange)
            Button(model.isPaused ? "Resume" : "Pause") { model.togglePause() }
                .tint(model.isPaused ? .green : .orange)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .focusable(true)
        .focused($focused)
        .digitalCrownRotation($crown.position,
                              from: CrownInputController.range.lowerBound,
                              through: CrownInputController.range.upperBound,
                              sensitivity: .high,
                              isContinuous: false,
                              isHapticFeedbackEnabled: haptics,
                              onChange: { event in crown.handleChange(offset: event.offset, velocity: event.velocity) },
                              onIdle: { crown.handleIdle() })
        .onAppear { focused = true }
        .accessibilityLabel("Crown control surface. Rotate the Digital Crown to control your Mac.")
    }
}

struct ActionPadView: View {
    @EnvironmentObject private var model: WatchAppModel
    @EnvironmentObject private var connection: WatchConnectionClient

    var body: some View {
        Group {
            if let pages = connection.configuration?.pages, !pages.isEmpty {
                TabView {
                    ForEach(pages) { page in
                        ActionPage(page: page)
                    }
                }
                .tabViewStyle(.verticalPage)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2").font(.title2).foregroundStyle(.secondary)
                    Text(connection.state.canSendInput ? "This profile has no buttons." : "Connect to your Mac to load buttons.")
                        .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Actions")
        .onAppear { model.activeMode = .actionPad }
        .onDisappear { model.activeMode = .none }
    }
}

private struct ActionPage: View {
    @EnvironmentObject private var model: WatchAppModel
    let page: WatchConfiguration.Page
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(page.name).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                ConnectionBadge()
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(page.buttons) { b in
                    Button { model.press(b) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: b.symbol).font(.system(size: 18, weight: .semibold))
                            Text(b.label).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(alignment: .topTrailing) {
                            if b.needsConfirmation {
                                Image(systemName: "lock.fill").font(.system(size: 7)).foregroundStyle(.orange).padding(3)
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.canSend)
                    .accessibilityLabel(b.label + (b.needsConfirmation ? ", requires confirmation on Mac" : ""))
                }
            }
        }
        .padding(.horizontal, 2)
    }
}

struct MouseControlView: View {
    @EnvironmentObject private var model: WatchAppModel
    @EnvironmentObject private var motion: WatchMotionService
    @EnvironmentObject private var connection: WatchConnectionClient

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack { ConnectionBadge(); Spacer(); Text("Experimental").font(.system(size: 9)).foregroundStyle(.orange) }
                if !motion.isAvailable {
                    Text("Motion sensors are unavailable on this Watch.").font(.caption).foregroundStyle(.secondary)
                } else if !motion.isCalibrated {
                    NavigationLink { WristCalibrationView() } label: { Label("Calibrate", systemImage: "scope") }
                        .buttonStyle(.borderedProminent)
                    Text("Hold your wrist in a comfortable neutral position, then calibrate.").font(.caption2).foregroundStyle(.secondary)
                } else {
                    TiltIndicator(pitch: motion.relativePitch, roll: motion.relativeRoll, active: motion.state == .running && model.canSend)
                        .frame(height: 54)
                    HStack(spacing: 6) {
                        Button { model.click(.left) } label: { Label("Click", systemImage: "cursorarrow.click").labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 40) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel("Left click")
                        Button { model.click(.right) } label: { Label("Right", systemImage: "cursorarrow.click.2").labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 40) }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Right click")
                    }
                    HStack(spacing: 6) {
                        Button { motion.state == .paused ? motion.resume() : motion.pause() } label: {
                            Image(systemName: motion.state == .paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
                        }
                        .accessibilityLabel(motion.state == .paused ? "Resume pointer" : "Pause pointer")
                        Button { model.recenterPointer() } label: { Image(systemName: "scope").frame(maxWidth: .infinity) }
                            .accessibilityLabel("Recenter")
                    }
                    .buttonStyle(.bordered)
                    NavigationLink("Recalibrate") { WristCalibrationView() }.font(.caption2)
                }
            }
        }
        .navigationTitle("Mouse")
        .onAppear { model.activeMode = .mouse; motion.start() }
        .onDisappear { model.activeMode = .none; motion.stop() }
    }
}

private struct TiltIndicator: View {
    let pitch: Double
    let roll: Double
    let active: Bool

    var body: some View {
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2
            ZStack {
                Circle().stroke(.secondary.opacity(0.4), lineWidth: 1)
                Circle().stroke(.secondary.opacity(0.25), lineWidth: 1).scaleEffect(0.3)
                Circle()
                    .fill(active ? Color.accentColor : .secondary)
                    .frame(width: 10, height: 10)
                    .offset(x: CGFloat(roll / 30).clamped() * r, y: CGFloat(-pitch / 30).clamped() * r)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

private extension CGFloat {
    func clamped() -> CGFloat { Swift.min(Swift.max(self, -1), 1) }
}

struct WristCalibrationView: View {
    @EnvironmentObject private var motion: WatchMotionService
    @EnvironmentObject private var model: WatchAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var countdown: Int?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "applewatch.side.right").font(.title2)
            Text("Rest your wrist in a neutral position and keep it still.").font(.caption).multilineTextAlignment(.center)
            if let c = countdown {
                Text("\(c)").font(.title).monospacedDigit()
            } else {
                Button("Calibrate") { start() }.buttonStyle(.borderedProminent)
            }
        }
        .navigationTitle("Calibrate")
        .onAppear { motion.start() }
    }

    private func start() {
        countdown = 3
        Task { @MainActor in
            for i in stride(from: 2, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                countdown = i
            }
            motion.calibrate()
            model.haptics.play(.success)
            countdown = nil
            dismiss()
        }
    }
}

struct ProfilesView: View {
    @EnvironmentObject private var connection: WatchConnectionClient

    var body: some View {
        List {
            if let config = connection.configuration {
                Button {
                    connection.selectProfile(nil)
                } label: {
                    HStack {
                        Label("Automatic", systemImage: "wand.and.stars")
                        Spacer()
                        if !config.profileIsManual { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                }
                ForEach(config.profiles) { p in
                    Button {
                        connection.selectProfile(p.id)
                    } label: {
                        HStack {
                            Label(p.name, systemImage: p.symbol)
                            Spacer()
                            if config.profileIsManual && config.activeProfile.id == p.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                    }
                }
                Section {
                    Text("Active: \(config.activeProfile.name)").font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("Connect to your Mac to see profiles.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Profiles")
        .disabled(!connection.state.canSendInput)
    }
}
