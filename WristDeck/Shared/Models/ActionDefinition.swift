import Foundation

/// Keyboard modifier flags, independent of AppKit so the model can be shared with watchOS.
struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt
    init(rawValue: UInt) { self.rawValue = rawValue }

    static let command = KeyModifiers(rawValue: 1 << 0)
    static let shift = KeyModifiers(rawValue: 1 << 1)
    static let option = KeyModifiers(rawValue: 1 << 2)
    static let control = KeyModifiers(rawValue: 1 << 3)
    static let function = KeyModifiers(rawValue: 1 << 4)

    /// Standard macOS ordering: ⌃⌥⇧⌘
    var symbols: String {
        var s = ""
        if contains(.function) { s += "fn " }
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// A key combination identified by its macOS virtual key code (kVK_* values).
struct KeyShortcut: Codable, Hashable, Sendable {
    var keyCode: UInt16
    var modifiers: KeyModifiers

    init(_ keyCode: UInt16, _ modifiers: KeyModifiers = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    var displayString: String { modifiers.symbols + KeyCodeNames.name(for: keyCode) }
}

enum MouseButtonKind: String, Codable, CaseIterable, Sendable {
    case left, right
}

enum MediaKey: String, Codable, CaseIterable, Sendable {
    case playPause, nextTrack, previousTrack, volumeUp, volumeDown, mute
}

enum SystemCommand: String, Codable, CaseIterable, Sendable {
    case lockScreen
    case screenshot            // full screen to Desktop
    case screenshotSelection   // interactive selection
    case showDesktop
    case missionControl
    case previousApp
    case nextDesktop
    case previousDesktop
    case applicationWindows
    case pauseAllInput
}

/// One step of a user-defined macro.
struct MacroStep: Codable, Hashable, Sendable {
    var action: ActionKind
    /// Delay before this step runs, in milliseconds (clamped to 0...5000 on execution).
    var delayMs: Int = 0
}

/// What an action does. Only these locally defined kinds can ever be executed:
/// nothing arriving over the network is interpreted as code or a command line.
indirect enum ActionKind: Codable, Hashable, Sendable {
    case none
    case keyShortcut(KeyShortcut)
    case keyRepeat(KeyShortcut, count: Int)
    case scroll(dx: Double, dy: Double)
    case mouseClick(MouseButtonKind)
    case media(MediaKey)
    case system(SystemCommand)
    case launchApp(bundleID: String)
    /// Runs a script from the local allowlist by identifier. The path and arguments live
    /// only in the Mac's settings; the identifier alone carries no executable content.
    case runScript(scriptID: UUID)
    case macro([MacroStep])

    /// Actions that always require explicit confirmation on the Mac before running.
    var isInherentlySensitive: Bool {
        switch self {
        case .runScript, .system(.lockScreen): return true
        case .macro(let steps): return steps.contains { $0.action.isInherentlySensitive }
        default: return false
        }
    }

    /// Whether execution posts synthetic input events and therefore needs Accessibility access.
    var requiresAccessibility: Bool {
        switch self {
        case .keyShortcut, .keyRepeat, .scroll, .mouseClick, .media: return true
        case .system(let c):
            switch c {
            case .lockScreen, .screenshot, .screenshotSelection, .nextDesktop, .previousDesktop, .applicationWindows: return true
            case .showDesktop, .missionControl, .previousApp, .pauseAllInput: return false
            }
        case .macro(let steps): return steps.contains { $0.action.requiresAccessibility }
        case .none, .launchApp, .runScript: return false
        }
    }

    var category: ActionCategory {
        switch self {
        case .none: return .none
        case .keyShortcut, .keyRepeat: return .keyboard
        case .scroll, .mouseClick: return .mouse
        case .media: return .media
        case .system: return .system
        case .launchApp: return .apps
        case .runScript: return .developer
        case .macro: return .macros
        }
    }
}

enum ActionCategory: String, Codable, CaseIterable, Sendable {
    case keyboard, mouse, media, system, apps, developer, macros, none

    var title: String {
        switch self {
        case .keyboard: return "Keyboard"
        case .mouse: return "Mouse & Scrolling"
        case .media: return "Media & Volume"
        case .system: return "System"
        case .apps: return "Applications"
        case .developer: return "Developer"
        case .macros: return "Macros"
        case .none: return "None"
        }
    }

    var symbol: String {
        switch self {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .media: return "playpause"
        case .system: return "macwindow"
        case .apps: return "square.grid.2x2"
        case .developer: return "chevron.left.forwardslash.chevron.right"
        case .macros: return "list.bullet.rectangle"
        case .none: return "circle.slash"
        }
    }
}

/// A named, presentable action that can be bound to a button, gesture or Crown direction.
struct ActionDefinition: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    /// SF Symbol name.
    var symbol: String
    var kind: ActionKind
    /// User-requested confirmation in addition to inherently sensitive kinds.
    var requiresConfirmation: Bool

    init(id: UUID = UUID(), name: String, symbol: String, kind: ActionKind, requiresConfirmation: Bool = false) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.kind = kind
        self.requiresConfirmation = requiresConfirmation
    }

    var needsConfirmation: Bool { requiresConfirmation || kind.isInherentlySensitive }

    static let none = ActionDefinition(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
                                       name: "No Action", symbol: "circle.slash", kind: .none)
}

/// Human-readable names for macOS virtual key codes (Carbon kVK_* values).
enum KeyCodeNames {
    static let table: [UInt16: String] = [
        0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E", 0x03: "F", 0x05: "G", 0x04: "H",
        0x22: "I", 0x26: "J", 0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N", 0x1F: "O", 0x23: "P",
        0x0C: "Q", 0x0F: "R", 0x01: "S", 0x11: "T", 0x20: "U", 0x09: "V", 0x0D: "W", 0x07: "X",
        0x10: "Y", 0x06: "Z",
        0x1D: "0", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7",
        0x1C: "8", 0x19: "9",
        0x18: "=", 0x1B: "-", 0x1E: "]", 0x21: "[", 0x27: "'", 0x29: ";", 0x2A: "\\", 0x2B: ",",
        0x2C: "/", 0x2F: ".", 0x32: "`",
        0x24: "↩", 0x30: "⇥", 0x31: "Space", 0x33: "⌫", 0x35: "⎋", 0x75: "⌦",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
        0x73: "Home", 0x77: "End", 0x74: "Page Up", 0x79: "Page Down",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
    ]

    static func name(for keyCode: UInt16) -> String {
        table[keyCode] ?? "Key \(keyCode)"
    }
}

/// Frequently used virtual key codes.
enum VK {
    static let a: UInt16 = 0x00, c: UInt16 = 0x08, q: UInt16 = 0x0C, r: UInt16 = 0x0F, t: UInt16 = 0x11
    static let three: UInt16 = 0x14, four: UInt16 = 0x15, five: UInt16 = 0x17
    static let equal: UInt16 = 0x18, minus: UInt16 = 0x1B
    static let rightBracket: UInt16 = 0x1E, leftBracket: UInt16 = 0x21
    static let grave: UInt16 = 0x32, tab: UInt16 = 0x30, space: UInt16 = 0x31, returnKey: UInt16 = 0x24
    static let escape: UInt16 = 0x35
    static let left: UInt16 = 0x7B, right: UInt16 = 0x7C, down: UInt16 = 0x7D, up: UInt16 = 0x7E
    static let j: UInt16 = 0x26, k: UInt16 = 0x28, l: UInt16 = 0x25, i: UInt16 = 0x22, o: UInt16 = 0x1F
    static let period: UInt16 = 0x2F, comma: UInt16 = 0x2B, p: UInt16 = 0x23
    static let pageUp: UInt16 = 0x74, pageDown: UInt16 = 0x79
}
