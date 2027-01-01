import Foundation

public struct Shortcut: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, title: String, symbol: String, action: WDAction
    public init(id: UUID = UUID(), _ title: String, _ symbol: String, _ action: WDAction) { self.id = id; self.title = title; self.symbol = symbol; self.action = action }
}

public enum CrownFunction: String, Codable, CaseIterable, Sendable, Identifiable {
    case volume, scrollVertical, scrollHorizontal, slides, zoom, cursorSpeed, selection
    public var id: String { rawValue }
    public var title: String {
        switch self { case .volume: "Volume"; case .scrollVertical: "Scroll Vertically"; case .scrollHorizontal: "Scroll Horizontally"; case .slides: "Change Slides"; case .zoom: "Zoom"; case .cursorSpeed: "Cursor Speed"; case .selection: "Move Selection" }
    }
}

public struct AppProfile: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, name: String, symbol: String
    /// Apps that activate this profile. Empty for the general profile.
    public var bundleIDs: [String]
    public var gestureActions: [UUID: WDAction]
    public var shortcuts: [Shortcut]
    public var crown: CrownFunction
    public init(id: UUID = UUID(), name: String, symbol: String, bundleIDs: [String] = [], gestureActions: [UUID: WDAction] = [:], shortcuts: [Shortcut] = [], crown: CrownFunction = .scrollVertical) {
        self.id = id; self.name = name; self.symbol = symbol; self.bundleIDs = bundleIDs; self.gestureActions = gestureActions; self.shortcuts = shortcuts; self.crown = crown
    }
    public func duplicated() -> AppProfile {
        var p = self; p.id = UUID(); p.name += " Copy"; p.bundleIDs = []; p.shortcuts = shortcuts.map { Shortcut($0.title, $0.symbol, $0.action) }; return p
    }
}

/// Chooses a profile: an override first, then the frontmost app, then General.
public struct ProfileSelector: Sendable {
    public var profiles: [AppProfile], automatic: Bool, override: UUID?, fallback: UUID
    public init(profiles: [AppProfile], automatic: Bool, override: UUID?, fallback: UUID) { self.profiles = profiles; self.automatic = automatic; self.override = override; self.fallback = fallback }
    public func select(frontmost bundleID: String?) -> AppProfile? {
        if let o = override, let p = profiles.first(where: { $0.id == o }) { return p }
        if automatic, let b = bundleID, let p = profiles.first(where: { $0.bundleIDs.contains(b) }) { return p }
        return profiles.first { $0.id == fallback } ?? profiles.first
    }
}

/// A profile saved to a file for sharing. Carries the gestures it refers to so that mappings survive on another Mac.
public struct ProfileDocument: Codable, Sendable {
    public static let format = "dev.krtx.wristdeck.profile", currentVersion = 1, maximumBytes = 1_000_000
    public var format = Self.format, version = Self.currentVersion
    public var profile: AppProfile, gestureKinds: [UUID: GestureKind]
    public enum ImportError: Error, Equatable, Sendable, LocalizedError {
        case tooLarge, unreadable, newerVersion, invalid(String)
        public var errorDescription: String? {
            switch self { case .tooLarge: "This file is too large to be a WristDeck profile."; case .unreadable: "This isn’t a WristDeck profile."; case .newerVersion: "This profile was made with a newer version of WristDeck."; case .invalid(let s): "The profile contains an action that can’t be used: \(s)" }
        }
    }
    public init(profile: AppProfile, gestures: [GestureDefinition]) {
        self.profile = profile
        gestureKinds = Dictionary(uniqueKeysWithValues: gestures.filter { profile.gestureActions[$0.id] != nil }.map { ($0.id, $0.kind) })
    }
    public func encoded() throws -> Data { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; return try e.encode(self) }

    /// Validates a file and rebinds its gesture mappings to the gestures on this Mac.
    public static func importProfile(_ data: Data, gestures: [GestureDefinition], validator: ActionValidator) throws(ImportError) -> AppProfile {
        guard data.count <= maximumBytes else { throw .tooLarge }
        guard let doc = try? JSONDecoder().decode(ProfileDocument.self, from: data), doc.format == format else { throw .unreadable }
        guard doc.version <= currentVersion else { throw .newerVersion }
        var p = doc.profile; p.id = UUID(); p.name = String(p.name.prefix(60)); p.bundleIDs = Array(p.bundleIDs.prefix(20))
        if p.name.trimmingCharacters(in: .whitespaces).isEmpty { p.name = "Imported Profile" }
        var mapped: [UUID: WDAction] = [:]
        for (id, action) in p.gestureActions {
            if let g = gestures.first(where: { $0.id == id }) ?? gestures.first(where: { $0.kind == doc.gestureKinds[id] }) { mapped[g.id] = action }
        }
        p.gestureActions = mapped
        p.shortcuts = p.shortcuts.prefix(24).map { Shortcut(String($0.title.prefix(40)), $0.symbol, $0.action) }
        for a in Array(mapped.values) + p.shortcuts.map(\.action) {
            do { try validator.validate(a) } catch { throw .invalid(a.title) }
        }
        return p
    }
}
