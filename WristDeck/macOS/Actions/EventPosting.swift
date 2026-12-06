import AppKit
import CoreGraphics

/// Low-level synthetic input via Core Graphics. Requires the Accessibility permission;
/// without it macOS silently discards posted events, so callers check first.
protocol EventPosting: AnyObject {
    func postKey(_ shortcut: KeyShortcut)
    func postScroll(dx: Int32, dy: Int32, unit: CGScrollEventUnit)
    func moveCursor(dx: Double, dy: Double)
    func setCursor(to point: CGPoint)
    func click(_ button: MouseButtonKind)
    func postMediaKey(_ key: MediaKey)
    var cursorLocation: CGPoint { get }
}

final class CGEventPoster: EventPosting {
    private let source = CGEventSource(stateID: .hidSystemState)

    private func flags(_ m: KeyModifiers) -> CGEventFlags {
        var f: CGEventFlags = []
        if m.contains(.command) { f.insert(.maskCommand) }
        if m.contains(.shift) { f.insert(.maskShift) }
        if m.contains(.option) { f.insert(.maskAlternate) }
        if m.contains(.control) { f.insert(.maskControl) }
        if m.contains(.function) { f.insert(.maskSecondaryFn) }
        return f
    }

    func postKey(_ shortcut: KeyShortcut) {
        let f = flags(shortcut.modifiers)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false) else { return }
        // Arrow and navigation keys carry the function/numeric-pad flags on real keyboards.
        var extra: CGEventFlags = []
        if [VK.left, VK.right, VK.up, VK.down].contains(shortcut.keyCode) { extra = [.maskNumericPad, .maskSecondaryFn] }
        if [VK.pageUp, VK.pageDown, 0x73, 0x77].contains(shortcut.keyCode) { extra = [.maskSecondaryFn] }
        down.flags = f.union(extra)
        up.flags = f.union(extra)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    func postScroll(dx: Int32, dy: Int32, unit: CGScrollEventUnit) {
        guard dx != 0 || dy != 0,
              let e = CGEvent(scrollWheelEvent2Source: source, units: unit, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
        e.post(tap: .cghidEventTap)
    }

    var cursorLocation: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// Union of all display bounds in global (top-left origin) coordinates.
    private var desktopBounds: CGRect {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ids.reduce(CGRect.null) { $0.union(CGDisplayBounds($1)) }
    }

    func moveCursor(dx: Double, dy: Double) {
        let p = cursorLocation
        setCursor(to: CGPoint(x: p.x + dx, y: p.y + dy))
    }

    func setCursor(to point: CGPoint) {
        let b = desktopBounds
        guard !b.isNull else { return }
        let clamped = CGPoint(x: min(max(point.x, b.minX), b.maxX - 1), y: min(max(point.y, b.minY), b.maxY - 1))
        // If a mouse button is held this should be a drag; WristDeck only moves.
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: clamped, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    func click(_ button: MouseButtonKind) {
        let p = cursorLocation
        let (downType, upType, cgButton): (CGEventType, CGEventType, CGMouseButton) =
            button == .left ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
        CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: p, mouseButton: cgButton)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: p, mouseButton: cgButton)?.post(tap: .cghidEventTap)
    }

    /// Media keys are delivered as NX_SYSDEFINED events (subtype 8), the same mechanism the
    /// hardware media keys use, so volume HUD and Now Playing routing behave natively.
    func postMediaKey(_ key: MediaKey) {
        let code: Int32
        switch key {
        case .volumeUp: code = 0       // NX_KEYTYPE_SOUND_UP
        case .volumeDown: code = 1     // NX_KEYTYPE_SOUND_DOWN
        case .mute: code = 7           // NX_KEYTYPE_MUTE
        case .playPause: code = 16     // NX_KEYTYPE_PLAY
        case .nextTrack: code = 17     // NX_KEYTYPE_NEXT
        case .previousTrack: code = 18 // NX_KEYTYPE_PREVIOUS
        }
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((code << 16) | ((down ? 0xA : 0xB) << 8))
            let ev = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                        windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            ev?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
