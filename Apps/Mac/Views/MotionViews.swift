import SceneKit
import SwiftUI
import WristDeckCore

/// A 3D model that follows the latest real (or labelled simulated) orientation.
struct LiveModel: View {
    @Environment(AppModel.self) private var model
    let source: InputSource
    var axes = false
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let s = model.hub.snapshot(history: axes), st = s.status[source] ?? .init(), live = s.live.contains(source)
            ModelScene(source: source, status: st, live: live, axes: axes, trail: s.history[source] ?? [])
                .overlay(alignment: .bottom) {
                    if !live { Text("No motion from \(source.title)").font(.callout).foregroundStyle(.secondary) }
                    else if st.isSimulated { Text("Simulated").font(.callout.weight(.semibold)).foregroundStyle(.orange) }
                }
                .accessibilityElement().accessibilityLabel("\(source.title) orientation").accessibilityValue(live ? "Pitch \(Int(st.orientation.pitch.degrees)), roll \(Int(st.orientation.roll.degrees)), yaw \(Int(st.orientation.yaw.degrees)) degrees" : "No motion")
        }.onAppear { model.viewingMotion(true) }.onDisappear { model.viewingMotion(false) }
    }
}

struct ModelScene: NSViewRepresentable {
    let source: InputSource, status: SourceStatus, live: Bool, axes: Bool, trail: [MotionPoint]
    final class Coordinator { var source: InputSource?; let world = SCNNode(), device = SCNNode(), axes = SCNNode(), trail = SCNNode(), marker = SCNNode() }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context c: Context) -> SCNView {
        let v = SCNView(); v.backgroundColor = .clear; v.antialiasingMode = .multisampling4X; v.rendersContinuously = false; v.allowsCameraControl = false
        let scene = SCNScene(), k = c.coordinator; v.scene = scene
        // Core Motion's reference frame is Z-up and SceneKit's is Y-up.
        k.world.eulerAngles.x = -.pi / 2; scene.rootNode.addChildNode(k.world); k.world.addChildNode(k.device); k.device.addChildNode(k.axes); k.world.addChildNode(k.trail); k.world.addChildNode(k.marker)
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.fieldOfView = 34; cam.position = SCNVector3(0, 3.0, 5.6); cam.look(at: SCNVector3(0, 0, 0)); scene.rootNode.addChildNode(cam)
        for (p, i) in [(SCNVector3(3, 6, 4), 900.0), (SCNVector3(-5, 2, 2), 350)] { let l = SCNNode(); l.light = SCNLight(); l.light!.type = .directional; l.light!.intensity = i; l.position = p; l.look(at: SCNVector3(0, 0, 0)); scene.rootNode.addChildNode(l) }
        let a = SCNNode(); a.light = SCNLight(); a.light!.type = .ambient; a.light!.intensity = 350; scene.rootNode.addChildNode(a)
        for (d, col) in [(SCNVector3(1, 0, 0), NSColor.systemRed), (SCNVector3(0, 1, 0), .systemGreen), (SCNVector3(0, 0, 1), .systemBlue)] { k.axes.addChildNode(Self.rod(d, 1.75, col)) }
        let ring = SCNTorus(ringRadius: 1.9, pipeRadius: 0.008); ring.firstMaterial = Self.flat(.tertiaryLabelColor); let r = SCNNode(geometry: ring); r.eulerAngles.x = .pi / 2; k.marker.addChildNode(r)
        let dot = SCNNode(geometry: SCNSphere(radius: 0.05)); dot.geometry!.firstMaterial = Self.flat(.secondaryLabelColor); dot.position = SCNVector3(0, 1.9, 0); k.marker.addChildNode(dot)
        return v
    }
    func updateNSView(_ v: SCNView, context c: Context) {
        let k = c.coordinator
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0
        if k.source != source { k.source = source; k.device.childNodes.filter { $0 !== k.axes }.forEach { $0.removeFromParentNode() }; k.device.addChildNode(Self.model(source)) }
        k.axes.isHidden = !axes; k.marker.isHidden = !axes; v.alphaValue = live ? 1 : 0.45
        if live, let s = status.latest {
            // Turn the scene so the calibrated neutral heading points away from the viewer.
            let neutralYaw = Orientation(sample: s, mount: status.mount).yaw - status.orientation.yaw
            let q = Quaternion(angle: .pi / 2 - neutralYaw, axis: Vector3(0, 0, 1)) * s.attitude
            k.device.simdOrientation = simd_quatf(ix: Float(q.x), iy: Float(q.y), iz: Float(q.z), r: Float(q.w))
        } else { k.device.simdOrientation = simd_quatf(angle: source == .headphones ? 0 : 0.35, axis: [1, 0, 0]) }
        k.trail.geometry = axes && live ? Self.line(trail.suffix(60)) : nil
        SCNTransaction.commit()
    }
    private static func line(_ p: ArraySlice<MotionPoint>) -> SCNGeometry? {
        guard p.count > 2 else { return nil }
        let v = p.map { SCNVector3(-sin($0.orientation.yaw) * cos($0.orientation.pitch) * 1.9, cos($0.orientation.yaw) * cos($0.orientation.pitch) * 1.9, sin($0.orientation.pitch) * 1.9) }
        let idx = (0..<Int32(v.count - 1)).flatMap { [$0, $0 + 1] }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v)], elements: [SCNGeometryElement(indices: idx, primitiveType: .line)]); g.firstMaterial = flat(.controlAccentColor); return g
    }
    private static func flat(_ c: NSColor) -> SCNMaterial { let m = SCNMaterial(); m.diffuse.contents = c; m.lightingModel = .constant; return m }
    private static func solid(_ c: NSColor, metal: Double = 0, rough: Double = 0.6) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .blinn; m.diffuse.contents = c; m.specular.contents = NSColor(white: 1 - rough, alpha: 1); m.shininess = 0.4; return m }
    private static func rod(_ d: SCNVector3, _ l: Double, _ c: NSColor) -> SCNNode {
        let g = SCNCylinder(radius: 0.014, height: l); g.firstMaterial = flat(c); let n = SCNNode(geometry: g); n.position = SCNVector3(d.x * l / 2, d.y * l / 2, d.z * l / 2)
        if d.x == 1 { n.eulerAngles.z = .pi / 2 } else if d.z == 1 { n.eulerAngles.x = .pi / 2 }
        return n
    }
    private static func box(_ w: Double, _ h: Double, _ d: Double, _ r: Double, _ m: SCNMaterial, at p: SCNVector3 = SCNVector3(0, 0, 0)) -> SCNNode {
        // A rounded outline extruded along Z, because SCNBox can only chamfer by half its thinnest side.
        let path = NSBezierPath(roundedRect: .init(x: -w / 2, y: -h / 2, width: w, height: h), xRadius: r, yRadius: r); path.flatness = 0.002
        let s = SCNShape(path: path, extrusionDepth: d); s.chamferRadius = min(d, r) * 0.22; s.firstMaterial = m
        let n = SCNNode(geometry: s); n.position = p; return n
    }
    /// Models are built in each device's own axes: X right, Y toward the top, Z out of the screen.
    private static func model(_ s: InputSource) -> SCNNode {
        let n = SCNNode(), body = solid(NSColor(white: 0.36, alpha: 1), rough: 0.3), glass = solid(NSColor(white: 0.03, alpha: 1), rough: 0.1), band = solid(NSColor(white: 0.2, alpha: 1), rough: 0.9), blue = flat(NSColor(red: 0.29, green: 0.5, blue: 1, alpha: 1))
        switch s {
        case .watch:
            n.addChildNode(box(1.25, 1.5, 0.36, 0.36, body)); n.addChildNode(box(1.1, 1.35, 0.06, 0.3, glass, at: SCNVector3(0, 0, 0.19)))
            for y in [1.15, -1.15] { let b = box(0.92, 0.95, 0.12, 0.08, band, at: SCNVector3(0, y, -0.1)); b.eulerAngles.x = y > 0 ? -0.28 : 0.28; n.addChildNode(b) }
            let c = SCNNode(geometry: SCNCylinder(radius: 0.13, height: 0.1)); c.geometry!.firstMaterial = body; c.eulerAngles.z = .pi / 2; c.position = SCNVector3(0.66, 0.28, 0); n.addChildNode(c)
            n.addChildNode(box(0.5, 0.07, 0.01, 0.03, blue, at: SCNVector3(0, 0.3, 0.225)))
        case .iPhone:
            n.addChildNode(box(1.15, 2.35, 0.13, 0.2, body)); n.addChildNode(box(1.06, 2.26, 0.03, 0.17, glass, at: SCNVector3(0, 0, 0.065))); n.addChildNode(box(0.32, 0.08, 0.01, 0.04, blue, at: SCNVector3(0, 0.95, 0.085)))
        case .headphones:
            let skin = solid(NSColor(white: 0.55, alpha: 1), rough: 0.8), white = solid(.white, rough: 0.2)
            let h = SCNNode(geometry: SCNSphere(radius: 0.8)); h.geometry!.firstMaterial = skin; h.scale = SCNVector3(0.82, 0.95, 1.12); n.addChildNode(h)
            let nose = SCNNode(geometry: SCNCone(topRadius: 0.02, bottomRadius: 0.13, height: 0.28)); nose.geometry!.firstMaterial = skin; nose.position = SCNVector3(0, 0.82, -0.05); n.addChildNode(nose)
            for x in [-0.68, 0.68] { let e = SCNNode(geometry: SCNSphere(radius: 0.14)); e.geometry!.firstMaterial = white; e.position = SCNVector3(x, 0, 0); n.addChildNode(e)
                let st = SCNNode(geometry: SCNCapsule(capRadius: 0.05, height: 0.4)); st.geometry!.firstMaterial = white; st.eulerAngles.x = .pi / 2; st.position = SCNVector3(x * 1.06, 0.06, -0.2); n.addChildNode(st) }
        }
        return n
    }
}

struct MotionLabView: View {
    @Environment(AppModel.self) private var model
    @State private var source = InputSource.watch
    @State private var showsRaw = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Picker("Device", selection: $source) { ForEach(InputSource.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)
                    Spacer()
                    Button("Recenter") { model.recenter() }
                    Button(model.calibrating == source ? "Hold Still…" : "Calibrate") { model.calibrate(source) }.disabled(model.calibrating != nil)
                    Toggle("Simulate", isOn: Binding(get: { model.simulating == source }, set: { $0 ? model.startSimulation(source) : model.stopSimulation() })).toggleStyle(.switch).help("Plays labelled synthetic motion. It never controls the Mac.")
                }
                if let m = model.calibrationMessage { Text(m).foregroundStyle(.secondary) }
                LiveModel(source: source, axes: true).frame(height: 320).background(.quinary, in: .rect(cornerRadius: 14))
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { _ in readouts(model.hub.snapshot(history: true)) }
            }.padding(24).frame(maxWidth: 980).frame(maxWidth: .infinity)
        }
    }
    @ViewBuilder private func readouts(_ s: InputHub.Snapshot) -> some View {
        let st = s.status[source] ?? .init(), live = s.live.contains(source), h = s.history[source] ?? []
        HStack(spacing: 0) {
            value("Pitch", live ? st.orientation.pitch.degrees : nil, .red); value("Roll", live ? st.orientation.roll.degrees : nil, .green); value("Yaw", live ? st.orientation.yaw.degrees : nil, .blue)
            Spacer()
            VStack(alignment: .trailing, spacing: 3) { Text(live ? "\(Int(st.sampleRate.rounded())) samples per second" : "No samples"); Text(st.isTrackingGesture ? "Tracking a movement" : live ? "Watching for gestures" : "Waiting for \(source.title)").foregroundStyle(.secondary) }.monospacedDigit()
        }
        Chart3(title: "Orientation", unit: "°", span: 60, points: live ? h.map { [$0.orientation.pitch.degrees, $0.orientation.roll.degrees, $0.orientation.yaw.degrees] } : [], names: ["Pitch", "Roll", "Yaw"])
        HStack(spacing: 16) {
            Chart3(title: "Rotation rate", unit: " rad/s", span: 4, points: live ? h.map { [$0.rotation.x, $0.rotation.y, $0.rotation.z] } : [], names: ["X", "Y", "Z"])
            Chart3(title: "User acceleration", unit: " g", span: 1, points: live ? h.map { [$0.acceleration.x, $0.acceleration.y, $0.acceleration.z] } : [], names: ["X", "Y", "Z"])
        }
        DisclosureGroup("All sensor values", isExpanded: $showsRaw) {
            if live, let m = st.latest {
                Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 6) {
                    GridRow { Text("").gridColumnAlignment(.leading); Text("X"); Text("Y"); Text("Z"); Text("W") }.foregroundStyle(.secondary)
                    raw("Accelerometer (g)", m.accelerometer); raw("Gravity (g)", m.gravity); raw("User acceleration (g)", m.userAcceleration); raw("Rotation rate (rad/s)", m.rotationRate)
                    GridRow { Text("Quaternion"); ForEach([m.attitude.x, m.attitude.y, m.attitude.z, m.attitude.w], id: \.self) { Text($0, format: .number.precision(.fractionLength(3))) } }
                    GridRow { Text("Timestamp (s)"); Text(m.timestamp, format: .number.precision(.fractionLength(3)).grouping(.never)).gridCellColumns(3) }
                }.monospacedDigit().padding(.top, 8)
            } else { Text("Values appear when \(source.title) sends motion.").foregroundStyle(.secondary).padding(.top, 8) }
        }
    }
    private func raw(_ t: String, _ v: Vector3) -> some View { GridRow { Text(t); ForEach(Array([v.x, v.y, v.z].enumerated()), id: \.offset) { Text($0.element, format: .number.precision(.fractionLength(3))) } } }
    private func value(_ t: String, _ v: Double?, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) { HStack(spacing: 5) { Circle().fill(c).frame(width: 7, height: 7); Text(t).foregroundStyle(.secondary) }; Text(v.map { "\(Int($0.rounded()))°" } ?? "–").font(.system(size: 30, weight: .medium, design: .rounded)).monospacedDigit() }.frame(width: 110, alignment: .leading)
    }
}

/// Three-line live chart drawn in one pass.
struct Chart3: View {
    let title: String, unit: String, span: Double, points: [[Double]], names: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(title).font(.headline); Spacer(); ForEach(Array(names.enumerated()), id: \.offset) { i, n in HStack(spacing: 4) { Circle().fill([Color.red, .green, .blue][i]).frame(width: 6, height: 6); Text(n).font(.caption).foregroundStyle(.secondary) } } }
            Canvas { g, z in
                let top = max(span, (points.flatMap { $0 }.map(abs).max() ?? 0) * 1.1)
                for f in [0.0, 0.5, 1] { g.stroke(Path { $0.move(to: .init(x: 0, y: z.height * f)); $0.addLine(to: .init(x: z.width, y: z.height * f)) }, with: .color(.primary.opacity(0.1))) }
                g.draw(Text("\(top, format: .number.precision(.fractionLength(top < 10 ? 1 : 0)))\(unit)").font(.caption2).foregroundStyle(.secondary), at: .init(x: 4, y: 8), anchor: .leading)
                guard points.count > 1 else { return }
                for i in 0..<3 { g.stroke(Path { p in for (n, v) in points.enumerated() { let q = CGPoint(x: z.width * Double(n + 240 - points.count) / 239, y: z.height * (0.5 - v[i] / top / 2)); n == 0 ? p.move(to: q) : p.addLine(to: q) } }, with: .color([Color.red, .green, .blue][i]), lineWidth: 1.5) }
            }.frame(height: 110)
        }.padding(12).background(.quinary, in: .rect(cornerRadius: 12)).accessibilityElement(children: .ignore).accessibilityLabel("\(title) chart")
    }
}
