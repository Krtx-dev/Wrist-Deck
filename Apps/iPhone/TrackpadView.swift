import SwiftUI
import UIKit
import WristDeckCore

struct TrackpadView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.verticalSizeClass) private var height
    @State private var typing = false
    @State private var dragging = false
    var body: some View {
        let motionOn = model.host.mode == .airMouse && model.host.cursorSource == .iPhone
        VStack(spacing: 12) {
            if height != .compact { ConnectionBar() }
            TrackpadSurface(speed: model.pointerSpeed, dragging: $dragging, send: model.send, feel: model.tap)
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 24))
                .overlay { VStack(spacing: 6) { if dragging { Text("Dragging. Lift to drop.") } else if motionOn { Text(model.host.isClutched ? "Hold below to steer" : "Point your iPhone at the screen") } }.font(.subheadline).foregroundStyle(.secondary).allowsHitTesting(false) }
                .accessibilityLabel("Trackpad").accessibilityHint("Drag to move the pointer. Tap to click. Tap with two fingers to right-click. Drag with two fingers to scroll. Double-tap and hold to drag.")
                .accessibilityAddTraits(.allowsDirectInteraction)
            HStack(spacing: 12) { MouseButton(title: "Click", button: .left); MouseButton(title: "Right Click", button: .right) }.frame(height: height == .compact ? 44 : 60)
            if motionOn, model.host.touchToSteer { HoldToSteer() }
        }
        .padding().navigationTitle("Trackpad").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button("Keyboard", systemImage: "keyboard") { typing = true }
                Button("Motion Mouse", systemImage: motionOn ? "gyroscope" : "move.3d") { model.send(.setMode(motionOn ? .off : .airMouse)) }.disabled(model.host.cursorSource != .iPhone || !model.motionAvailable).accessibilityValue(motionOn ? "On" : "Off")
            }
            StopButton()
        }
        .sheet(isPresented: $typing) { KeyboardView().presentationDetents([.medium, .large]) }
    }
}
struct HoldToSteer: View {
    @Environment(PhoneModel.self) private var model
    @State private var held = false
    var body: some View {
        Text(held ? "Steering" : "Hold to Steer").font(.headline).frame(maxWidth: .infinity, minHeight: 56).background(held ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemBackground)), in: .rect(cornerRadius: 16)).foregroundStyle(held ? .white : .primary)
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !held { held = true; model.tap(); model.send(.setClutched(false)) } }.onEnded { _ in held = false; model.send(.setClutched(true)) })
            .onDisappear { if held { model.send(.setClutched(true)) } }
    }
}
struct MouseButton: View {
    @Environment(PhoneModel.self) private var model
    let title: String, button: PointerButton
    @State private var down = false
    var body: some View {
        RoundedRectangle(cornerRadius: 16).fill(down ? AnyShapeStyle(.tint.opacity(0.35)) : AnyShapeStyle(Color(.secondarySystemBackground))).overlay { Text(title).font(.headline) }
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !down { down = true; model.tap(); model.send(.button(button, down: true, clicks: 1)) } }.onEnded { _ in release() })
            .onDisappear(perform: release)
            .accessibilityElement().accessibilityLabel(title).accessibilityAddTraits(.isButton).accessibilityAction { model.send(.button(button, down: true, clicks: 1)); model.send(.button(button, down: false, clicks: 1)) }
    }
    private func release() { if down { down = false; model.send(.button(button, down: false, clicks: 1)) } }
}

/// Raw multi-touch input, so that scrolling, tapping and dragging behave like a Mac trackpad.
struct TrackpadSurface: UIViewRepresentable {
    let speed: Double
    @Binding var dragging: Bool
    let send: (LinkMessage) -> Void, feel: () -> Void
    func makeUIView(context: Context) -> Pad { let p = Pad(); p.isMultipleTouchEnabled = true; p.backgroundColor = .clear; return p }
    func updateUIView(_ p: Pad, context: Context) { p.speed = speed; p.send = send; p.feel = feel; p.onDrag = { d in dragging = d } }
    static func dismantleUIView(_ p: Pad, coordinator: ()) { p.finish() }

    final class Pad: UIView {
        var speed = 1.0, send: (LinkMessage) -> Void = { _ in }, feel: () -> Void = {}, onDrag: (Bool) -> Void = { _ in }
        private var active: Set<UITouch> = [], most = 0, began = 0.0, travelled = 0.0, lastTap = (time: -1.0, at: CGPoint.zero), holding = false, link: CADisplayLink?, fling = CGPoint.zero
        override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
            stopFling()
            if active.isEmpty { most = 0; travelled = 0; began = e?.timestamp ?? 0
                // A second touch soon after a tap starts a drag, as on a Mac.
                if let p = t.first?.location(in: self), began - lastTap.time < 0.28, hypot(p.x - lastTap.at.x, p.y - lastTap.at.y) < 50 { holding = true; onDrag(true); feel(); send(.button(.left, down: true, clicks: 1)) } }
            active.formUnion(t); most = max(most, active.count)
        }
        override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) {
            guard !active.isEmpty else { return }
            var dx = 0.0, dy = 0.0
            for x in active { let a = x.location(in: self), b = x.previousLocation(in: self); dx += a.x - b.x; dy += a.y - b.y }
            dx /= Double(active.count); dy /= Double(active.count); travelled += hypot(dx, dy)
            if active.count >= 2, !holding { fling = CGPoint(x: dx, y: dy); send(.scroll(dx: dx * 1.6, dy: dy * 1.6)) }
            else if most == 1 || holding { send(.pointer(dx: dx * speed, dy: dy * speed)) }
        }
        override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {
            let now = e?.timestamp ?? 0, p = t.first?.location(in: self) ?? .zero; active.subtract(t)
            guard active.isEmpty else { return }
            let quick = now - began < 0.24 && travelled < 9
            if holding { holding = false; onDrag(false); send(.button(.left, down: false, clicks: 1)); lastTap = quick ? (now, p) : (-1, .zero); return }
            if quick { let b: PointerButton = most >= 2 ? .right : .left; feel(); send(.button(b, down: true, clicks: 1)); send(.button(b, down: false, clicks: 1)); if most == 1 { lastTap = (now, p) } }
            else if most == 2, hypot(fling.x, fling.y) > 3 { startFling() }
        }
        override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { finish() }
        func finish() { active = []; stopFling(); if holding { holding = false; onDrag(false); send(.button(.left, down: false, clicks: 1)) } }
        override func willMove(toWindow w: UIWindow?) { if w == nil { finish() } }
        private func startFling() { let l = CADisplayLink(target: self, selector: #selector(step)); l.add(to: .main, forMode: .common); link = l }
        private func stopFling() { link?.invalidate(); link = nil; fling = .zero }
        @objc private func step() { fling.x *= 0.94; fling.y *= 0.94; if hypot(fling.x, fling.y) < 0.4 { stopFling(); return }; send(.scroll(dx: fling.x * 1.6, dy: fling.y * 1.6)) }
    }
}

struct KeyboardView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var mods: KeyModifiers = []
    @FocusState private var focused: Bool
    private let keys: [(KeyCombo.Key, String)] = [(.escape, "escape"), (.tab, "arrow.right.to.line"), (.delete, "delete.left"), (.return, "return"), (.left, "arrow.left"), (.down, "arrow.down"), (.up, "arrow.up"), (.right, "arrow.right")]
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                HStack { TextField("Type, then send", text: $text, axis: .vertical).lineLimit(1...4).focused($focused).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Send", systemImage: "arrow.up.circle.fill") { let t = String(text.prefix(500)); text = String(text.dropFirst(500)); model.send(.text(t)); model.tap() }.labelStyle(.iconOnly).font(.title).disabled(text.isEmpty) }
                HStack { mod("control", .control, "Control"); mod("option", .option, "Option"); mod("shift", .shift, "Shift"); mod("command", .command, "Command") }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) { ForEach(keys, id: \.0) { k in key(k.0) { Image(systemName: k.1) } } }
                if !mods.isEmpty { ScrollView { LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7)) { ForEach([KeyCombo.Key.a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z, .space], id: \.self) { k in key(k) { Text(k == .space ? "␣" : k.label) } } } } }
                Spacer(minLength: 0)
            }.padding().navigationTitle("Keyboard").navigationBarTitleDisplayMode(.inline).toolbar { Button("Done") { dismiss() } }.onAppear { focused = true }
        }
    }
    private func mod(_ s: String, _ m: KeyModifiers, _ n: String) -> some View { Button { if mods.contains(m) { mods.remove(m) } else { mods.insert(m) } } label: { Image(systemName: s).frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.bordered).tint(mods.contains(m) ? .accentColor : .secondary).accessibilityLabel(n).accessibilityAddTraits(mods.contains(m) ? .isSelected : []) }
    private func key(_ k: KeyCombo.Key, @ViewBuilder _ l: () -> some View) -> some View { Button { model.send(.key(.init(k, mods))); model.tap(); mods = [] } label: { l().frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.bordered).tint(.primary).accessibilityLabel(k.label) }
}
