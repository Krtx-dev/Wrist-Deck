import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WristDeckCore

/// Chooses any supported action and edits its details inline.
struct ActionEditor: View {
    @Environment(AppModel.self) private var model
    let label: String
    @Binding var action: WDAction
    var insideSequence = false
    var body: some View {
        LabeledContent(label) {
            VStack(alignment: .trailing, spacing: 6) {
                Menu(model.title(of: action)) { menu }.fixedSize()
                detail
                if let e = problem { Text(e).font(.callout).foregroundStyle(.orange) }
                else if action.isSensitive { Text("Asks for confirmation each time").font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
    private var problem: String? { do { try model.config.validator.validate(action, insideSequence: insideSequence); return nil } catch { return error.errorDescription } }
    private func pick(_ a: WDAction) -> some View { Button(model.title(of: a)) { action = a } }
    @ViewBuilder private var menu: some View {
        pick(.none)
        Menu("Pointer") { ForEach(PointerAction.allCases, id: \.self) { pick(.pointer($0)) }; Divider(); pick(.toggleClutch); pick(.recenter); ForEach(InputSource.allCases) { pick(.temporaryCursor($0, seconds: 5)) } }
        Menu("Keyboard") { Button("Keyboard Shortcut…") { action = .key(.init(.space, .command)) }; Button("Type Text…") { action = .text("Hello") }; Divider(); ForEach([KeyCombo.Key.return, .escape, .space, .tab, .left, .right, .up, .down], id: \.self) { pick(.key(.init($0))) } }
        Menu("Apps and Files") {
            Button("Choose App…") { if let u = choose([.application], "/Applications"), let b = Bundle(url: u)?.bundleIdentifier { action = .launchApp(bundleID: b, name: FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")) } }
            Button("Choose File or Folder…") { if let u = choose([.item, .folder], nil) { action = .openPath(u.path) } }
            Button("Open Website…") { action = .openURL("https://www.apple.com") }
        }
        Menu("Windows") { ForEach(WindowAction.allCases, id: \.self) { pick(.window($0)) } }
        Menu("Media") { ForEach(MediaAction.allCases, id: \.self) { pick(.media($0)) } }
        Menu("Presentation") { ForEach(PresentationAction.allCases, id: \.self) { pick(.presentation($0)) } }
        Menu("System") { ForEach(SystemAction.allCases, id: \.self) { pick(.system($0)) } }
        Menu("WristDeck") {
            ForEach(ControlMode.allCases) { pick(.setMode($0)) }; pick(.pauseInput); Divider()
            ForEach(model.config.profiles) { pick(.switchProfile($0.id)) }
            if !insideSequence, !model.config.sequences.isEmpty { Divider(); ForEach(model.config.sequences) { pick(.runSequence($0.id)) } }
        }
    }
    @ViewBuilder private var detail: some View {
        switch action {
        case .key(let k): KeyRecorder(combo: k) { action = .key($0) }
        case .text(let t): TextField("Text", text: Binding(get: { t }, set: { action = .text($0) })).labelsHidden().frame(width: 220)
        case .openURL(let u): TextField("Address", text: Binding(get: { u }, set: { action = .openURL($0) })).labelsHidden().frame(width: 220)
        case .temporaryCursor(let s, let t): Stepper("\(Int(t)) seconds", value: Binding(get: { t }, set: { action = .temporaryCursor(s, seconds: $0) }), in: 1...30)
        default: EmptyView()
        }
    }
    private func choose(_ types: [UTType], _ dir: String?) -> URL? {
        let p = NSOpenPanel(); p.allowedContentTypes = types; p.canChooseDirectories = types.contains(.folder); if let dir { p.directoryURL = URL(filePath: dir) }
        return p.runModal() == .OK ? p.url : nil
    }
}

/// Click, then press a shortcut. Listens only while recording and only inside WristDeck's own window.
struct KeyRecorder: View {
    let combo: KeyCombo, set: (KeyCombo) -> Void
    @State private var monitor: Any?
    var body: some View {
        Button(monitor == nil ? combo.label : "Press keys…") { monitor == nil ? start() : stop() }.monospaced().onDisappear(perform: stop)
            .accessibilityLabel("Shortcut").accessibilityValue(monitor == nil ? combo.label : "Recording")
    }
    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            var m: KeyModifiers = []; let f = e.modifierFlags
            if f.contains(.command) { m.insert(.command) }; if f.contains(.shift) { m.insert(.shift) }; if f.contains(.option) { m.insert(.option) }; if f.contains(.control) { m.insert(.control) }
            set(.init(e.keyCode, m)); stop(); return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
}
struct SliderRow: View {
    let title: String; @Binding var value: Double; let range: ClosedRange<Double>; var format: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
    var body: some View { LabeledContent(title) { HStack { Slider(value: $value, in: range).frame(minWidth: 140).accessibilityLabel(title).accessibilityValue(format(value)); Text(format(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 74, alignment: .trailing) } } }
}
