import AppKit
import ApplicationServices
import WristDeckCore

/// Posts pointer and keyboard events with CGEvent. Does nothing until the person grants Accessibility.
final class InputInjector: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private let source = CGEventSource(stateID: .hidSystemState)
    private var position: CGPoint?, held: Set<PointerButton> = []
    private var lastClick: (time: TimeInterval, button: PointerButton, at: CGPoint, count: Int)?
    static var isTrusted: Bool { AXIsProcessTrusted() }
    private var blocked = false
    /// Set while the Mac is locked or asleep. Releasing a held button is still allowed.
    var isBlocked: Bool { get { lock.withLock { blocked } } set { lock.withLock { blocked = newValue; if newValue { releaseEverything() } } } }
    private var mayPost: Bool { Self.isTrusted && !isBlocked }

    var currentLocation: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private static func displays() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n); return ids.prefix(Int(n)).map(CGDisplayBounds)
    }
    /// Keeps the cursor on a real display, sliding along edges and crossing where displays touch.
    static func constrain(_ p: CGPoint, to rects: [CGRect]) -> CGPoint {
        guard !rects.contains(where: { $0.contains(p) }) else { return p }
        func nearest(_ r: CGRect) -> CGPoint { CGPoint(x: min(max(p.x, r.minX), r.maxX - 1), y: min(max(p.y, r.minY), r.maxY - 1)) }
        return rects.map(nearest).min { hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y) } ?? p
    }

    func move(dx: Double, dy: Double) {
        guard mayPost else { return }
        lock.withLock {
            let real = currentLocation
            // Keep sub-pixel precision unless something else moved the cursor.
            let base = position.map { hypot($0.x - real.x, $0.y - real.y) < 2 ? $0 : real } ?? real
            post(at: Self.constrain(CGPoint(x: base.x + dx, y: base.y + dy), to: Self.displays()), from: base)
        }
    }
    func centre() {
        guard mayPost else { return }
        lock.withLock { let real = currentLocation, r = Self.displays().first { $0.contains(real) } ?? CGDisplayBounds(CGMainDisplayID()); post(at: CGPoint(x: r.midX, y: r.midY), from: real) }
    }
    private func post(at p: CGPoint, from b: CGPoint) {
        position = p
        let (type, button): (CGEventType, CGMouseButton) = held.contains(.left) ? (.leftMouseDragged, .left) : held.contains(.right) ? (.rightMouseDragged, .right) : (.mouseMoved, .left)
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - b.x).rounded())); e.setIntegerValueField(.mouseEventDeltaY, value: Int64((p.y - b.y).rounded()))
        e.flags = []; e.post(tap: .cghidEventTap)
    }
    func button(_ b: PointerButton, down: Bool, clicks: Int) {
        guard mayPost || !down else { return }
        lock.withLock {
            guard down != held.contains(b) else { return }
            let at = currentLocation, now = ProcessInfo.processInfo.systemUptime
            if down {
                var n = clicks
                if n == 1, let l = lastClick, l.button == b, now - l.time < NSEvent.doubleClickInterval, hypot(l.at.x - at.x, l.at.y - at.y) < 6 { n = min(3, l.count + 1) }
                lastClick = (now, b, at, n); held.insert(b)
            } else { held.remove(b) }
            let type: CGEventType = b == .left ? (down ? .leftMouseDown : .leftMouseUp) : (down ? .rightMouseDown : .rightMouseUp)
            let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: b == .left ? .left : .right)
            e?.setIntegerValueField(.mouseEventClickState, value: Int64(lastClick?.count ?? 1)); e?.flags = []; e?.post(tap: .cghidEventTap)
        }
    }
    func click(_ b: PointerButton, count: Int = 1) {
        for i in 1...max(1, count) { button(b, down: true, clicks: i); button(b, down: false, clicks: i) }
    }
    var isDragging: Bool { lock.withLock { held.contains(.left) } }

    func scroll(dx: Double, dy: Double) {
        guard mayPost else { return }
        CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)?.post(tap: .cghidEventTap)
    }
    func key(_ k: KeyCombo) {
        guard mayPost else { return }
        var f: CGEventFlags = []
        if k.modifiers.contains(.command) { f.insert(.maskCommand) }; if k.modifiers.contains(.shift) { f.insert(.maskShift) }
        if k.modifiers.contains(.option) { f.insert(.maskAlternate) }; if k.modifiers.contains(.control) { f.insert(.maskControl) }
        if k.modifiers.contains(.function) { f.insert(.maskSecondaryFn) }
        // Real arrow keys carry these flags, and Spaces shortcuts look for them.
        if (123...126).contains(k.keyCode) { f.insert(.maskSecondaryFn); f.insert(.maskNumericPad) }
        // Modifiers travel only as flags on this pair of events, so none can be left held down.
        for down in [true, false] { let e = CGEvent(keyboardEventSource: source, virtualKey: k.keyCode, keyDown: down); e?.flags = f; e?.post(tap: .cghidEventTap) }
    }
    func type(_ text: String) {
        guard mayPost else { return }
        for ch in text {
            if ch == "\n" { key(.init(.return)); continue }; if ch == "\t" { key(.init(.tab)); continue }
            let u = Array(String(ch).utf16)
            for down in [true, false] { let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down); e?.flags = []; e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u); e?.post(tap: .cghidEventTap) }
        }
    }
    func releaseEverything() { lock.withLock { for b in held { button(b, down: false, clicks: 1) }; held = []; position = nil } }
}
