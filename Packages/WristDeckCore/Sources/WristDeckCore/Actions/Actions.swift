import Foundation

public enum ControlMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case off, airMouse, presentation, media, gestures
    public var id: String { rawValue }
    public var title: String {
        switch self { case .off: "Off"; case .airMouse: "Air Mouse"; case .presentation: "Presentation"; case .media: "Media"; case .gestures: "Gestures" }
    }
    public var symbol: String {
        switch self { case .off: "power"; case .airMouse: "cursorarrow.motionlines"; case .presentation: "play.rectangle"; case .media: "music.note"; case .gestures: "hand.wave" }
    }
}

public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let control = KeyModifiers(rawValue: 1), option = KeyModifiers(rawValue: 2)
    public static let shift = KeyModifiers(rawValue: 4), command = KeyModifiers(rawValue: 8), function = KeyModifiers(rawValue: 16)
    public var symbols: String {
        (contains(.function) ? "fn " : "") + (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

/// A key press identified by its macOS virtual key code.
public struct KeyCombo: Codable, Hashable, Sendable {
    public var keyCode: UInt16, modifiers: KeyModifiers
    public init(_ keyCode: UInt16, _ modifiers: KeyModifiers = []) { self.keyCode = keyCode; self.modifiers = modifiers }
    public init(_ key: Key, _ modifiers: KeyModifiers = []) { self.init(key.rawValue, modifiers) }

    /// ANSI virtual key codes, matching Carbon's Events.h.
    public enum Key: UInt16, CaseIterable, Sendable {
        case a = 0, s, d, f, h, g, z, x, c, v
        case b = 11, q, w, e, r, y, t, one, two, three, four, six, five, equal, nine, seven, minus, eight, zero, rightBracket, o, u, leftBracket, i, p, `return`, l, j, quote, k, semicolon, backslash, comma, slash, n, m, period, tab, space, grave, delete
        case escape = 53
        case f5 = 96, f6, f7, f3, f8, f9, f11 = 103, f10 = 109, f12 = 111, home = 115, pageUp, forwardDelete, f4, end, f2, pageDown, f1, left, right, down, up
        public var label: String {
            switch self {
            case .one: "1"; case .two: "2"; case .three: "3"; case .four: "4"; case .five: "5"; case .six: "6"; case .seven: "7"; case .eight: "8"; case .nine: "9"; case .zero: "0"
            case .equal: "="; case .minus: "-"; case .rightBracket: "]"; case .leftBracket: "["; case .quote: "'"; case .semicolon: ";"; case .backslash: "\\"; case .comma: ","; case .slash: "/"; case .period: "."; case .grave: "`"
            case .return: "Return"; case .tab: "Tab"; case .space: "Space"; case .delete: "Delete"; case .escape: "Esc"; case .home: "Home"; case .end: "End"
            case .pageUp: "Page Up"; case .pageDown: "Page Down"; case .forwardDelete: "Fwd Delete"
            case .left: "←"; case .right: "→"; case .up: "↑"; case .down: "↓"
            default: String(describing: self).uppercased()
            }
        }
    }
    public var label: String { modifiers.symbols + (Key(rawValue: keyCode)?.label ?? "Key \(keyCode)") }
}

public enum PointerAction: String, Codable, CaseIterable, Sendable { case leftClick, rightClick, doubleClick, toggleDrag, release, scrollUp, scrollDown, scrollLeft, scrollRight
    public var title: String {
        switch self { case .leftClick: "Click"; case .rightClick: "Right Click"; case .doubleClick: "Double Click"; case .toggleDrag: "Start or End Drag"; case .release: "Release Drag"
        case .scrollUp: "Scroll Up"; case .scrollDown: "Scroll Down"; case .scrollLeft: "Scroll Left"; case .scrollRight: "Scroll Right" }
    }
}
public enum WindowAction: String, Codable, CaseIterable, Sendable { case minimise, maximise, centre, leftHalf, rightHalf, nextDisplay, restore
    public var title: String {
        switch self { case .minimise: "Minimise Window"; case .maximise: "Maximise Window"; case .centre: "Centre Window"; case .leftHalf: "Window to Left Half"; case .rightHalf: "Window to Right Half"; case .nextDisplay: "Window to Next Display"; case .restore: "Restore Window" }
    }
}
public enum MediaAction: String, Codable, CaseIterable, Sendable { case playPause, next, previous, volumeUp, volumeDown, mute
    public var title: String {
        switch self { case .playPause: "Play or Pause"; case .next: "Next Track"; case .previous: "Previous Track"; case .volumeUp: "Volume Up"; case .volumeDown: "Volume Down"; case .mute: "Mute" }
    }
    public var symbol: String {
        switch self { case .playPause: "playpause.fill"; case .next: "forward.fill"; case .previous: "backward.fill"; case .volumeUp: "speaker.wave.3.fill"; case .volumeDown: "speaker.wave.1.fill"; case .mute: "speaker.slash.fill" }
    }
}
public enum SystemAction: String, Codable, CaseIterable, Sendable { case spotlight, missionControl, screenshotTool, nextApp, systemSettings
    public var title: String {
        switch self { case .spotlight: "Open Spotlight"; case .missionControl: "Mission Control"; case .screenshotTool: "Open Screenshot Tool"; case .nextApp: "Switch to Previous App"; case .systemSettings: "Open System Settings" }
    }
}
public enum PresentationAction: String, Codable, CaseIterable, Sendable { case next, previous, start, end
    public var title: String { switch self { case .next: "Next Slide"; case .previous: "Previous Slide"; case .start: "Start Presentation"; case .end: "End Presentation" } }
    public var symbol: String { switch self { case .next: "chevron.right"; case .previous: "chevron.left"; case .start: "play.fill"; case .end: "stop.fill" } }
}

/// Everything WristDeck can do to the Mac. There is deliberately no shell-command case.
public enum WDAction: Codable, Hashable, Sendable {
    case none
    case pointer(PointerAction)
    case key(KeyCombo)
    case text(String)
    case launchApp(bundleID: String, name: String)
    case openURL(String)
    case openPath(String)
    case window(WindowAction)
    case media(MediaAction)
    case system(SystemAction)
    case presentation(PresentationAction)
    case switchProfile(UUID)
    case setMode(ControlMode)
    case runSequence(UUID)
    case recenter
    case toggleClutch
    case pauseInput
    /// Lets another device steer the cursor for a few seconds.
    case temporaryCursor(InputSource, seconds: Double)

    public var title: String {
        switch self {
        case .none: "No Action"
        case .pointer(let a): a.title
        case .key(let k): k.label
        case .text(let t): "Type “\(t.prefix(24))”"
        case .launchApp(_, let n): "Open \(n)"
        case .openURL(let u): "Open \(URL(string: u)?.host() ?? u)"
        case .openPath(let p): "Open \((p as NSString).lastPathComponent)"
        case .window(let a): a.title
        case .media(let a): a.title
        case .system(let a): a.title
        case .presentation(let a): a.title
        case .switchProfile: "Switch Profile"
        case .setMode(let m): m == .off ? "Turn Motion Control Off" : "\(m.title) Mode"
        case .runSequence: "Run Sequence"
        case .recenter: "Recenter"
        case .toggleClutch: "Hold or Resume Cursor"
        case .pauseInput: "Pause All Input"
        case .temporaryCursor(let s, let t): "\(s.title) Cursor for \(Int(t)) s"
        }
    }
    public var needsAccessibility: Bool {
        switch self { case .pointer, .key, .text, .window, .presentation: true
        case .system(let s): s == .spotlight
        default: false }
    }
    /// Actions that can lose work or type into the wrong place need a second, deliberate confirmation.
    public var isSensitive: Bool {
        switch self {
        case .text: true
        case .key(let k):
            switch KeyCombo.Key(rawValue: k.keyCode) {
            case .q, .w, .delete, .forwardDelete: k.modifiers.contains(.command)
            default: false
            }
        default: false
        }
    }
}

public enum ActionValidationError: Error, Equatable, Sendable, LocalizedError {
    case empty, invalidURL, missingFile, runsCode, tooLong, unknownProfile, unknownSequence, nestedSequence, badDuration, tooManySteps
    public var errorDescription: String? {
        switch self {
        case .empty: "Choose an action."
        case .invalidURL: "Enter a web address that starts with https:// or http://."
        case .missingFile: "That file or folder no longer exists."
        case .runsCode: "WristDeck doesn’t open scripts or programs this way. To open an app, choose Open App."
        case .tooLong: "Text is limited to 500 characters."
        case .unknownProfile: "That profile no longer exists."
        case .unknownSequence: "That sequence no longer exists."
        case .nestedSequence: "A sequence can’t run another sequence."
        case .badDuration: "Use a time between 0 and 30 seconds."
        case .tooManySteps: "A sequence can have up to 20 steps."
        }
    }
}

public struct ActionValidator: Sendable {
    public var profiles: Set<UUID>, sequences: Set<UUID>
    public var fileExists: @Sendable (String) -> Bool
    public init(profiles: Set<UUID> = [], sequences: Set<UUID> = [], fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.profiles = profiles; self.sequences = sequences; self.fileExists = fileExists
    }
    private static let codeTypes: Set<String> = ["app", "command", "tool", "sh", "zsh", "bash", "csh", "ksh", "fish", "py", "rb", "pl", "php", "js", "jar", "scpt", "scptd", "applescript", "workflow", "action", "shortcut", "terminal", "pkg", "mpkg", "dmg", "prefpane", "kext", "plugin", "service", "mobileconfig", "fileloc", "inetloc", "webloc", "url", "xcodeproj", "xcworkspace", "playground"]
    /// Opening one of these could run code, which would make a gesture a way to run commands.
    static func runsCode(_ path: String) -> Bool {
        let u = URL(filePath: path).resolvingSymlinksInPath()
        if codeTypes.contains(u.pathExtension.lowercased()) || codeTypes.contains((path as NSString).pathExtension.lowercased()) { return true }
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) && !dir.boolValue && FileManager.default.isExecutableFile(atPath: u.path)
    }
    public func validate(_ a: WDAction, insideSequence: Bool = false) throws(ActionValidationError) {
        switch a {
        case .text(let t): if t.isEmpty { throw .empty }; if t.count > 500 { throw .tooLong }
        case .launchApp(let b, _): if b.isEmpty { throw .empty }
        case .openURL(let s):
            guard let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), !(u.host() ?? "").isEmpty else { throw .invalidURL }
        case .openPath(let p): if !fileExists(p) { throw .missingFile }; if Self.runsCode(p) { throw .runsCode }
        case .switchProfile(let id): if !profiles.contains(id) { throw .unknownProfile }
        case .runSequence(let id): if insideSequence { throw .nestedSequence }; if !sequences.contains(id) { throw .unknownSequence }
        case .temporaryCursor(_, let s): if !(1...30).contains(s) { throw .badDuration }
        default: break
        }
    }
    public func validate(_ s: ActionSequence) throws(ActionValidationError) {
        if s.steps.isEmpty { throw .empty }
        if s.steps.count > ActionSequence.maximumSteps { throw .tooManySteps }
        for step in s.steps {
            guard (0...30).contains(step.delay) else { throw .badDuration }
            if step.action == .none { throw .empty }
            try validate(step.action, insideSequence: true)
        }
    }
}

public struct ActionSequence: Codable, Hashable, Identifiable, Sendable {
    public static let maximumSteps = 20
    public struct Step: Codable, Hashable, Identifiable, Sendable {
        public var id: UUID, action: WDAction
        /// Pause before this step, in seconds.
        public var delay: TimeInterval
        public init(id: UUID = UUID(), action: WDAction, delay: TimeInterval = 0) { self.id = id; self.action = action; self.delay = delay }
    }
    public var id: UUID, name: String, symbol: String, steps: [Step]
    public init(id: UUID = UUID(), name: String, symbol: String = "square.stack.3d.up", steps: [Step] = []) { self.id = id; self.name = name; self.symbol = symbol; self.steps = steps }
}
