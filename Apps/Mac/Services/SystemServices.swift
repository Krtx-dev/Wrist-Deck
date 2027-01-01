import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreAudio
import AudioToolbox
import CoreMotion
import IOKit.hidsystem
import WristDeckCore

struct ActionFailure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

// MARK: Windows

/// Moves the focused window of the frontmost app through the Accessibility API.
@MainActor final class WindowController {
    private var saved: [(element: AXUIElement, frame: CGRect)] = []

    private func focusedWindow() throws -> AXUIElement {
        guard AXIsProcessTrusted() else { throw ActionFailure("Accessibility permission is needed to move windows.") }
        guard let app = NSWorkspace.shared.frontmostApplication else { throw ActionFailure("No app is active.") }
        let a = AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(a, 1)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(a, kAXFocusedWindowAttribute as CFString, &v) == .success, let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { throw ActionFailure("\(app.localizedName ?? "This app") has no window to move.") }
        return v as! AXUIElement
    }
    private func frame(_ w: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?, o = CGPoint.zero, z = CGSize.zero
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &p) == .success, AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &s) == .success, let p, let s,
              AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
        return CGRect(origin: o, size: z)
    }
    private func set(_ w: AXUIElement, _ r: CGRect) throws {
        var o = r.origin, z = r.size
        // Size, position, size: apps clamp to the display they are on, so the last pass settles the final size.
        let size = AXValueCreate(.cgSize, &z)!, pos = AXValueCreate(.cgPoint, &o)!
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, size)
        guard AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pos) == .success else { throw ActionFailure("This window can’t be moved.") }
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, size)
    }
    /// Visible areas in Accessibility coordinates, whose origin is the top left of the primary display.
    private func areas() -> [CGRect] {
        let h = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map { CGRect(x: $0.visibleFrame.minX, y: h - $0.visibleFrame.maxY, width: $0.visibleFrame.width, height: $0.visibleFrame.height) }
    }
    func perform(_ a: WindowAction) throws {
        let w = try focusedWindow()
        if a == .minimise { guard AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { throw ActionFailure("This window can’t be minimised.") }; return }
        guard let f = frame(w) else { throw ActionFailure("This window can’t be moved.") }
        if a == .restore {
            guard let i = saved.lastIndex(where: { CFEqual($0.element, w) }) else { throw ActionFailure("There is no earlier position to restore.") }
            try set(w, saved.remove(at: i).frame); return
        }
        let all = areas(), centre = CGPoint(x: f.midX, y: f.midY)
        guard let i = all.firstIndex(where: { $0.contains(centre) }) ?? all.indices.first else { return }
        let r = all[i], target: CGRect
        switch a {
        case .maximise: target = r
        case .centre: target = CGRect(x: r.midX - f.width / 2, y: r.midY - f.height / 2, width: f.width, height: f.height)
        case .leftHalf: target = CGRect(x: r.minX, y: r.minY, width: (r.width / 2).rounded(), height: r.height)
        case .rightHalf: target = CGRect(x: r.minX + (r.width / 2).rounded(), y: r.minY, width: (r.width / 2).rounded(), height: r.height)
        case .nextDisplay:
            guard all.count > 1 else { throw ActionFailure("Only one display is connected.") }
            let n = all[(i + 1) % all.count], width = min(f.width, n.width), height = min(f.height, n.height)
            target = CGRect(x: n.midX - width / 2, y: n.midY - height / 2, width: width, height: height)
        default: return
        }
        // Keep the first position, so Restore undoes a chain of moves.
        if !saved.contains(where: { CFEqual($0.element, w) }) { saved.append((w, f)); if saved.count > 40 { saved.removeFirst() } }
        try set(w, target)
    }
}

// MARK: Volume

enum SystemVolume {
    private static func device() -> AudioObjectID? {
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }
    private static let volume = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static let mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    /// nil when the current output has no software volume, such as many HDMI displays.
    static var level: Double? {
        guard let d = device() else { return nil }
        var a = volume, v = Float32(0), n = UInt32(4); return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? Double(v) : nil
    }
    static var isMuted: Bool {
        guard let d = device() else { return false }
        var a = mute, v = UInt32(0), n = UInt32(4); return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr && v == 1
    }
    static func set(_ x: Double) throws {
        guard let d = device() else { throw ActionFailure("No sound output is available.") }
        var a = volume, v = Float32(x.clamped(0...1))
        guard AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v) == noErr else { throw ActionFailure("The current sound output doesn’t allow volume control.") }
        if x > 0, isMuted { try setMuted(false) }
    }
    static func adjust(_ by: Double) throws { guard let l = level else { throw ActionFailure("The current sound output doesn’t allow volume control.") }; try set(l + by) }
    static func setMuted(_ m: Bool) throws {
        guard let d = device() else { throw ActionFailure("No sound output is available.") }
        var a = mute, v = UInt32(m ? 1 : 0)
        guard AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v) == noErr else { throw ActionFailure("The current sound output can’t be muted.") }
    }
}

// MARK: Media

/// Generic playback uses the keyboard's media keys. Music and Spotify can also be scripted, which allows track details.
@MainActor final class MediaController {
    struct App: Identifiable, Hashable { let id: String, name: String }
    static let scriptable = [App(id: "com.apple.Music", name: "Music"), App(id: "com.spotify.client", name: "Spotify")]
    private(set) var permission: [String: OSStatus] = [:]

    static func installed(_ id: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil }
    static func isRunning(_ id: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }

    /// Checks, and the first time asks for, permission to control the app. Runs off the main thread because the prompt blocks.
    func authorise(_ id: String, prompt: Bool) async -> Bool {
        guard Self.isRunning(id) else { return false }
        let s: OSStatus = await Task.detached {
            let t = NSAppleEventDescriptor(bundleIdentifier: id)
            return AEDeterminePermissionToAutomateTarget(t.aeDesc, typeWildCard, typeWildCard, prompt)
        }.value
        permission[id] = s; return s == noErr
    }
    func perform(_ a: MediaAction, app: String) async throws {
        switch a {
        case .volumeUp: try SystemVolume.adjust(1.0 / 16)
        case .volumeDown: try SystemVolume.adjust(-1.0 / 16)
        case .mute: try SystemVolume.setMuted(!SystemVolume.isMuted)
        case .playPause, .next, .previous:
            if app != "system" {
                guard Self.isRunning(app) else { throw ActionFailure("Open \(Self.scriptable.first { $0.id == app }?.name ?? "the media app") first.") }
                guard await authorise(app, prompt: true) else { throw ActionFailure("Allow WristDeck to control this app in System Settings > Privacy & Security > Automation.") }
                _ = try script("tell application id \"\(app)\" to \(a == .playPause ? "playpause" : a == .next ? "next track" : "previous track")")
            } else { try mediaKey(a == .playPause ? NX_KEYTYPE_PLAY : a == .next ? NX_KEYTYPE_NEXT : NX_KEYTYPE_PREVIOUS) }
        }
    }
    private func mediaKey(_ k: Int32) throws {
        guard AXIsProcessTrusted() else { throw ActionFailure("Accessibility permission is needed for playback keys.") }
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: 0, windowNumber: 0, context: nil,
                               subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS), data1: Int(k) << 16 | state << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
    private func script(_ s: String) throws -> NSAppleEventDescriptor {
        var e: NSDictionary?
        guard let r = NSAppleScript(source: "with timeout of 2 seconds\n\(s)\nend timeout")?.executeAndReturnError(&e), e == nil else { throw ActionFailure(e?[NSAppleScript.errorMessage] as? String ?? "The media app didn’t respond.") }
        return r
    }
    /// nil unless the app is running, permission is already granted and something is loaded.
    func track(_ id: String) async -> TrackInfo? {
        guard let app = Self.scriptable.first(where: { $0.id == id }), await authorise(id, prompt: false),
              let r = try? script("tell application id \"\(id)\"\nif player state is stopped then return {}\nreturn {name of current track, artist of current track, (player state is playing)}\nend tell"), r.numberOfItems == 3 else { return nil }
        return TrackInfo(title: r.atIndex(1)?.stringValue ?? "", artist: r.atIndex(2)?.stringValue ?? "", app: app.name, isPlaying: r.atIndex(3)?.booleanValue ?? false)
    }
}

// MARK: Emergency stop key

/// A system-wide hot key. RegisterEventHotKey needs no Accessibility permission, so the stop works regardless.
final class HotKey {
    private var ref: EventHotKeyRef?, handler: EventHandlerRef?
    var action: () -> Void = {}
    @discardableResult func register(_ k: KeyCombo) -> Bool {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, _, me in Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue().action(); return noErr }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var m = 0
        if k.modifiers.contains(.command) { m |= cmdKey }; if k.modifiers.contains(.shift) { m |= shiftKey }; if k.modifiers.contains(.option) { m |= optionKey }; if k.modifiers.contains(.control) { m |= controlKey }
        return RegisterEventHotKey(UInt32(k.keyCode), UInt32(m), EventHotKeyID(signature: 0x57_44_45_53, id: 1), GetEventDispatcherTarget(), 0, &ref) == noErr
    }
}

// MARK: AirPods

/// Head motion from compatible AirPods connected to this Mac.
final class HeadphoneMotion: NSObject, CMHeadphoneMotionManagerDelegate {
    struct State: Equatable { var isSupported = false, isAuthorised: Bool?, isConnected = false, isRunning = false, error: String? }
    private let manager = CMHeadphoneMotionManager(), queue = OperationQueue()
    private var sequence: UInt64 = 0
    private(set) var state = State() { didSet { if state != oldValue { let s = state; DispatchQueue.main.async { self.onState(s) } } } }
    var onState: (State) -> Void = { _ in }, onBatch: (MotionBatch) -> Void = { _ in }
    override init() { super.init(); queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .userInteractive; manager.delegate = self; refresh() }
    func refresh() {
        state.isSupported = manager.isDeviceMotionAvailable
        state.isAuthorised = switch CMHeadphoneMotionManager.authorizationStatus() { case .authorized: true; case .denied, .restricted: false; default: nil }
    }
    func start() {
        refresh()
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive, state.isAuthorised != false else { return }
        state.isRunning = true; state.error = nil
        manager.startDeviceMotionUpdates(to: queue) { [weak self] m, e in
            guard let self else { return }
            guard let m else { let t = e?.localizedDescription; DispatchQueue.main.async { self.state.error = t; self.refresh() }; return }
            let a = m.attitude.quaternion, t = m.timestamp
            let s = MotionSample(timestamp: t, attitude: .init(w: a.w, x: a.x, y: a.y, z: a.z), rotationRate: .init(m.rotationRate.x, m.rotationRate.y, m.rotationRate.z),
                                 gravity: .init(m.gravity.x, m.gravity.y, m.gravity.z), userAcceleration: .init(m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z))
            self.onBatch(MotionBatch(source: .headphones, mount: .plusY, sequence: self.sequence, sentAt: t, samples: [s])); self.sequence += 1
            if !self.state.isConnected { DispatchQueue.main.async { self.state.isConnected = true; self.refresh() } }
        }
    }
    func stop() { manager.stopDeviceMotionUpdates(); state.isRunning = false }
    func headphoneMotionManagerDidConnect(_ m: CMHeadphoneMotionManager) { DispatchQueue.main.async { self.state.isConnected = true } }
    func headphoneMotionManagerDidDisconnect(_ m: CMHeadphoneMotionManager) { DispatchQueue.main.async { self.state.isConnected = false } }
}
