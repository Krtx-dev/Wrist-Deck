import Foundation

public enum PeerKind: String, Codable, Sendable { case mac, iPhone, watch }

public struct TrustedDevice: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, name: String, kind: PeerKind, pairedAt: Date
    public var allowsCursor = true, allowsKeyboard = true
    public var lastSeen: Date?
    public func isExpired(at now: Date) -> Bool { now.timeIntervalSince(max(lastSeen ?? pairedAt, pairedAt)) > LinkConstants.trustLifetime }
    public init(id: UUID, name: String, kind: PeerKind, pairedAt: Date) { self.id = id; self.name = name; self.kind = kind; self.pairedAt = pairedAt }
}

public enum WristSetting: String, Codable, CaseIterable, Sendable { case automatic, left, right }

public struct Preferences: Codable, Hashable, Sendable {
    public var airMouse = AirMouseSettings()
    public var headMouse: AirMouseSettings = { var s = AirMouseSettings(); s.sensitivity = 0.8; s.smoothing = 0.7; return s }()
    public var trackpadSensitivity = 1.0, scrollSensitivity = 1.0, naturalScrolling = true
    public var cursorSource = InputSource.watch
    public var wrist = WristSetting.automatic
    public var allowedSources: Set<InputSource> = Set(InputSource.allCases)
    public var requireTouchToSteer = false
    public var automaticProfiles = true
    public var overlayEnabled = true, hapticsEnabled = true
    public var emergencyStop = KeyCombo(.escape, [.control, .option])
    public var presentationMinutes = 20
    public var presentationHaptics = true
    public var mediaApp = "system"
    public var headScroll = false
    public var diagnosticLogging = false
    public var onboardingComplete = false
    public init() {}
}

public struct ModeMapping: Codable, Hashable, Sendable {
    public var gestureID: UUID, mode: ControlMode, action: WDAction
    public init(gestureID: UUID, mode: ControlMode, action: WDAction) { self.gestureID = gestureID; self.mode = mode; self.action = action }
}

public struct WristDeckConfiguration: Codable, Hashable, Sendable {
    public static let currentVersion = 2
    public var version = Self.currentVersion
    public var preferences = Preferences()
    public var gestures: [GestureDefinition]
    public var modeMappings: [ModeMapping]
    public var combinations: [GestureCombination] = []
    public var profiles: [AppProfile]
    public var generalProfileID: UUID
    public var sequences: [ActionSequence]
    public var calibrations: [InputSource: Calibration] = [:]
    public var trustedDevices: [TrustedDevice] = []

    /// Mode mapping first, then the active profile, then the gesture's own action.
    public func action(for gestureID: UUID, mode: ControlMode, profile: AppProfile?) -> WDAction {
        if let m = modeMappings.first(where: { $0.gestureID == gestureID && $0.mode == mode }) { return m.action }
        if let a = profile?.gestureActions[gestureID] { return a }
        return gestures.first { $0.id == gestureID }?.action ?? .none
    }
    public var validator: ActionValidator { ActionValidator(profiles: Set(profiles.map(\.id)), sequences: Set(sequences.map(\.id))) }

    public mutating func deleteProfile(_ id: UUID) { if id != generalProfileID { profiles.removeAll { $0.id == id } } }
    public mutating func deleteGesture(_ id: UUID) {
        gestures.removeAll { $0.id == id }; modeMappings.removeAll { $0.gestureID == id }
        combinations.removeAll { $0.first == id || $0.second == id }
        for i in profiles.indices { profiles[i].gestureActions[id] = nil }
    }
}

public extension WristDeckConfiguration {
    static func makeDefault() -> WristDeckConfiguration {
        func h(_ k: GestureKind, on: Bool = true) -> GestureDefinition { GestureDefinition(kind: k, source: .headphones, isEnabled: on, action: .none) }
        func g(_ k: GestureKind, on: Bool = true, _ a: WDAction) -> GestureDefinition { GestureDefinition(kind: k, source: .watch, isEnabled: on, action: a) }
        let left = g(.flickLeft, .key(.init(.left, .control))), right = g(.flickRight, .key(.init(.right, .control)))
        let up = g(.flickUp, .pointer(.scrollUp)), down = g(.flickDown, .pointer(.scrollDown))
        let cw = g(.rotateClockwise, .pointer(.leftClick)), ccw = g(.rotateCounterclockwise, .pointer(.rightClick))
        let nod = h(.nod), shake = h(.shake)
        let hl = h(.headTiltLeft), hr = h(.headTiltRight)
        let extra = [g(.tiltLeft, on: false, .window(.leftHalf)), g(.tiltRight, on: false, .window(.rightHalf)), g(.raise, on: false, .system(.missionControl)),
                     g(.lower, on: false, .window(.minimise)), g(.doubleTwist, on: false, .toggleClutch), g(.steadyHold, on: false, .recenter),
                     h(.headTurnLeft, on: false), h(.headTurnRight, on: false)]
        func map(_ m: ControlMode, _ pairs: [(GestureDefinition, WDAction)]) -> [ModeMapping] { pairs.map { ModeMapping(gestureID: $0.0.id, mode: m, action: $0.1) } }
        let modes = map(.presentation, [(right, .presentation(.next)), (left, .presentation(.previous)), (up, .none), (down, .none), (cw, .presentation(.next)), (ccw, .presentation(.previous)),
                                        (nod, .presentation(.next)), (shake, .presentation(.previous)), (hr, .none), (hl, .none)])
            + map(.media, [(right, .media(.next)), (left, .media(.previous)), (up, .media(.volumeUp)), (down, .media(.volumeDown)), (cw, .media(.playPause)), (ccw, .media(.mute)),
                           (nod, .media(.playPause)), (hr, .media(.next)), (hl, .media(.previous)), (shake, .none)])
        func s(_ t: String, _ i: String, _ a: WDAction) -> Shortcut { Shortcut(t, i, a) }
        func k(_ key: KeyCombo.Key, _ m: KeyModifiers = []) -> WDAction { .key(.init(key, m)) }

        let general = AppProfile(name: "General", symbol: "macbook", gestureActions: [:], shortcuts: [
            s("Mission Control", "rectangle.3.group", .system(.missionControl)), s("Previous App", "arrow.left.arrow.right", .system(.nextApp)),
            s("Spotlight", "magnifyingglass", .system(.spotlight)), s("Left Half", "rectangle.lefthalf.filled", .window(.leftHalf)),
            s("Right Half", "rectangle.righthalf.filled", .window(.rightHalf)), s("Restore", "arrow.uturn.backward", .window(.restore))])
        let safari = AppProfile(name: "Safari", symbol: "safari", bundleIDs: ["com.apple.Safari"],
            gestureActions: [left.id: k(.leftBracket, .command), right.id: k(.rightBracket, .command)], shortcuts: [
            s("Back", "chevron.left", k(.leftBracket, .command)), s("Forward", "chevron.right", k(.rightBracket, .command)), s("New Tab", "plus", k(.t, .command)),
            s("Next Tab", "arrow.right.square", k(.tab, .control)), s("Previous Tab", "arrow.left.square", k(.tab, [.control, .shift])), s("Close Tab", "xmark", k(.w, .command))])
        let slides: [Shortcut] = [s("Next", "chevron.right", .presentation(.next)), s("Previous", "chevron.left", .presentation(.previous)), s("Start", "play.fill", .presentation(.start)), s("End", "stop.fill", .presentation(.end))]
        let slideGestures: [UUID: WDAction] = [right.id: .presentation(.next), left.id: .presentation(.previous)]
        let mediaCuts: [Shortcut] = [.playPause, .next, .previous, .volumeUp, .volumeDown].map { (a: MediaAction) in s(a.title, a.symbol, .media(a)) }
        let mediaGestures: [UUID: WDAction] = [right.id: .media(.next), left.id: .media(.previous), up.id: .media(.volumeUp), down.id: .media(.volumeDown)]
        let code = AppProfile(name: "Visual Studio Code", symbol: "chevron.left.forwardslash.chevron.right", bundleIDs: ["com.microsoft.VSCode"],
            gestureActions: [left.id: k(.leftBracket, [.command, .shift]), right.id: k(.rightBracket, [.command, .shift])], shortcuts: [
            s("Command Palette", "command", k(.p, [.command, .shift])), s("Go to File", "doc.text.magnifyingglass", k(.p, .command)), s("Next Editor", "arrow.right.square", k(.rightBracket, [.command, .shift])),
            s("Previous Editor", "arrow.left.square", k(.leftBracket, [.command, .shift])), s("Save", "square.and.arrow.down", k(.s, .command)), s("Find", "magnifyingglass", k(.f, .command))])
        let finder = AppProfile(name: "Finder", symbol: "folder", bundleIDs: ["com.apple.finder"],
            gestureActions: [left.id: k(.leftBracket, .command), right.id: k(.rightBracket, .command)], shortcuts: [
            s("Open", "arrow.up.forward.app", k(.down, .command)), s("Enclosing Folder", "arrow.up", k(.up, .command)), s("Next Window", "macwindow.on.rectangle", k(.grave, .command)),
            s("Icon View", "square.grid.2x2", k(.one, .command)), s("List View", "list.bullet", k(.two, .command)), s("Column View", "rectangle.split.3x1", k(.three, .command))], crown: .selection)
        let profiles = [general, safari,
            AppProfile(name: "Keynote", symbol: "play.rectangle", bundleIDs: ["com.apple.iWork.Keynote", "com.apple.Keynote"], gestureActions: slideGestures, shortcuts: slides, crown: .slides),
            AppProfile(name: "PowerPoint", symbol: "rectangle.on.rectangle", bundleIDs: ["com.microsoft.Powerpoint"], gestureActions: slideGestures, shortcuts: slides, crown: .slides),
            AppProfile(name: "Apple Music", symbol: "music.note", bundleIDs: ["com.apple.Music"], gestureActions: mediaGestures, shortcuts: mediaCuts, crown: .volume),
            AppProfile(name: "Spotify", symbol: "headphones", bundleIDs: ["com.spotify.client"], gestureActions: mediaGestures, shortcuts: mediaCuts, crown: .volume), code, finder]
        let sequences = [
            ActionSequence(name: "Browse the Web", symbol: "safari", steps: [.init(action: .launchApp(bundleID: "com.apple.Safari", name: "Safari")), .init(action: .openURL("https://www.apple.com"), delay: 0.8)]),
            ActionSequence(name: "Side by Side", symbol: "rectangle.split.2x1", steps: [
                .init(action: .launchApp(bundleID: "com.apple.finder", name: "Finder")), .init(action: .window(.leftHalf), delay: 0.8),
                .init(action: .launchApp(bundleID: "com.apple.Safari", name: "Safari"), delay: 0.5), .init(action: .window(.rightHalf), delay: 1.0)]),
            ActionSequence(name: "Presentation Setup", symbol: "play.rectangle", steps: [.init(action: .setMode(.presentation)), .init(action: .recenter, delay: 0.2)])]
        return WristDeckConfiguration(gestures: [left, right, up, down, cw, ccw, nod, shake, hl, hr] + extra, modeMappings: modes, profiles: profiles, generalProfileID: general.id, sequences: sequences)
    }
}

/// Loads, migrates and atomically saves the configuration. Damaged files are kept aside, never overwritten.
public struct ConfigurationStore: Sendable {
    public enum Outcome: Equatable, Sendable { case created, loaded, migrated(from: Int), recovered(backup: URL) }
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> (WristDeckConfiguration, Outcome) {
        guard let data = try? Data(contentsOf: url) else { return (.makeDefault(), .created) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        do {
            let (d, from) = try Self.migrate(data)
            let c = try JSONDecoder().decode(WristDeckConfiguration.self, from: d)
            return (c, from == WristDeckConfiguration.currentVersion ? .loaded : .migrated(from: from))
        } catch {
            let b = url.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: b)
            return (.makeDefault(), .recovered(backup: b))
        }
    }
    public func save(_ c: WristDeckConfiguration) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(c).write(to: url, options: .atomic)
        // Only this user may read or change the settings.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    enum MigrationError: Error { case unreadable, newer }
    static func migrate(_ data: Data) throws -> (Data, Int) {
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let v = root["version"] as? Int, v >= 1 else { throw MigrationError.unreadable }
        guard v <= WristDeckConfiguration.currentVersion else { throw MigrationError.newer }
        guard v < WristDeckConfiguration.currentVersion else { return (data, v) }
        // Version 1 predates combinations. New preference keys take their defaults.
        if root["combinations"] == nil { root["combinations"] = [Any]() }
        let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences())) as? [String: Any] ?? [:]
        root["preferences"] = defaults.merging(root["preferences"] as? [String: Any] ?? [:]) { $1 }
        root["version"] = WristDeckConfiguration.currentVersion
        return (try JSONSerialization.data(withJSONObject: root), v)
    }
}
