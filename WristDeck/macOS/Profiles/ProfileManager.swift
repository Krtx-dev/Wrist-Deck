import Foundation
import Combine

struct ProfileConflict: Identifiable, Equatable, Sendable {
    enum Severity: Int, Comparable, Sendable {
        case info, warning, error
        static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }
    var severity: Severity
    var message: String
    var id: String { "\(severity.rawValue)-\(message)" }
}

enum ProfileImportError: Error, Equatable, LocalizedError {
    case unreadable
    case wrongFormat
    case unsupportedVersion(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .unreadable: return "The file is not valid WristDeck profile JSON."
        case .wrongFormat: return "The file is not a WristDeck profile export."
        case .unsupportedVersion(let v): return "Profile format version \(v) is not supported."
        case .empty: return "The file contains no profiles."
        }
    }
}

/// Profiles, per-application assignment and active-profile resolution.
///
/// Resolution order: manual selection (from the Mac or the Watch) → profile assigned to the
/// frontmost app's bundle identifier (if automatic switching is on) → the default profile →
/// General → first profile.
@MainActor
final class ProfileManager: ObservableObject {
    static let fileName = "profiles.json"
    private let store: JSONFileStore?

    @Published private(set) var profiles: [Profile]
    @Published private(set) var manualProfileID: UUID?
    @Published private(set) var frontmostBundleID: String?
    @Published private(set) var frontmostAppName: String?
    /// Increments on any change that affects what the Watch displays.
    @Published private(set) var revision = 1
    @Published var defaultProfileID: UUID? { didSet { bump() } }
    @Published var autoSwitching = true { didSet { bump() } }
    @Published var lastError: String?

    init(store: JSONFileStore?) {
        self.store = store
        var loaded = store?.load([Profile].self, from: Self.fileName) ?? []
        // Ensure every built-in profile exists (new built-ins appear after upgrades).
        for builtIn in DefaultProfiles.all where !loaded.contains(where: { $0.id == builtIn.id }) {
            loaded.append(builtIn)
        }
        profiles = loaded.isEmpty ? DefaultProfiles.all : loaded
    }

    private func bump() { revision &+= 1 }

    private func persist() {
        bump()
        guard let store else { return }
        do { try store.save(profiles, to: Self.fileName); lastError = nil }
        catch { lastError = "Could not save profiles: \(error.localizedDescription)" }
    }

    // MARK: Resolution

    var activeProfile: Profile { resolve(bundleID: frontmostBundleID) }

    var isManual: Bool { manualProfileID != nil && profiles.contains { $0.id == manualProfileID } }

    func resolve(bundleID: String?) -> Profile {
        if let id = manualProfileID, let p = profiles.first(where: { $0.id == id }) { return p }
        if autoSwitching, let bundleID, let p = profiles.first(where: { $0.appBundleIDs.contains(bundleID) }) { return p }
        if let id = defaultProfileID, let p = profiles.first(where: { $0.id == id }) { return p }
        if let p = profiles.first(where: { $0.id == DefaultProfiles.generalID }) { return p }
        return profiles.first ?? DefaultProfiles.general
    }

    func setFrontmostApp(bundleID: String?, name: String?) {
        guard bundleID != frontmostBundleID else { return }
        let before = activeProfile.id
        frontmostBundleID = bundleID
        frontmostAppName = name
        if activeProfile.id != before { bump() }
    }

    /// `nil` returns to automatic selection.
    func selectManual(_ id: UUID?) {
        if let id, !profiles.contains(where: { $0.id == id }) { return }
        manualProfileID = id
        bump()
    }

    func profile(withID id: UUID) -> Profile? { profiles.first { $0.id == id } }

    // MARK: Editing

    func add(_ profile: Profile) {
        var p = profile
        if profiles.contains(where: { $0.id == p.id }) { p.id = UUID() }
        p.isBuiltIn = false
        profiles.append(p)
        persist()
    }

    func update(_ profile: Profile) {
        guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        var p = profile
        p.isBuiltIn = profiles[idx].isBuiltIn
        p.buttonPages = p.buttonPages.map { ButtonPage(id: $0.id, name: $0.name, buttons: $0.buttons) } // enforce max 6
        profiles[idx] = p
        persist()
    }

    @discardableResult
    func createProfile(named name: String) -> Profile {
        var p = DefaultProfiles.general.duplicated(named: name)
        p.symbol = "person.crop.circle"
        add(p)
        return profiles.last!
    }

    @discardableResult
    func duplicate(_ id: UUID) -> Profile? {
        guard let src = profile(withID: id) else { return nil }
        let copy = src.duplicated(named: uniqueName(src.name + " Copy"))
        add(copy)
        return profiles.last
    }

    /// Built-in profiles cannot be deleted (they can be reset instead).
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard let p = profile(withID: id), !p.isBuiltIn else { return false }
        profiles.removeAll { $0.id == id }
        if manualProfileID == id { manualProfileID = nil }
        if defaultProfileID == id { defaultProfileID = nil }
        persist()
        return true
    }

    func resetBuiltIn(_ id: UUID) {
        guard let original = DefaultProfiles.builtIn(id: id), let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[idx] = original
        persist()
    }

    func resetAll() {
        profiles = DefaultProfiles.all
        manualProfileID = nil
        persist()
    }

    /// Assigns an app to a profile, removing it from any other profile so assignment is unambiguous.
    func assign(bundleID: String, to profileID: UUID) {
        for i in profiles.indices {
            profiles[i].appBundleIDs.removeAll { $0 == bundleID }
            if profiles[i].id == profileID { profiles[i].appBundleIDs.append(bundleID) }
        }
        persist()
    }

    func unassign(bundleID: String, from profileID: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[idx].appBundleIDs.removeAll { $0 == bundleID }
        persist()
    }

    func uniqueName(_ base: String) -> String {
        var name = base
        var n = 2
        while profiles.contains(where: { $0.name == name }) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    // MARK: Import / export

    func exportData(ids: [UUID]? = nil) throws -> Data {
        let selected = ids.map { set in profiles.filter { set.contains($0.id) } } ?? profiles
        return try WireCoding.encode(ProfileExportDocument(exportedAt: Date(), profiles: selected), pretty: true)
    }

    /// Imports profiles; imported profiles always get new identifiers and are never built-in.
    @discardableResult
    func importData(_ data: Data) throws -> [Profile] {
        let doc: ProfileExportDocument
        do { doc = try WireCoding.decode(ProfileExportDocument.self, from: data) } catch { throw ProfileImportError.unreadable }
        guard doc.format == "com.wristdeck.profiles" else { throw ProfileImportError.wrongFormat }
        guard doc.version == 1 else { throw ProfileImportError.unsupportedVersion(doc.version) }
        guard !doc.profiles.isEmpty else { throw ProfileImportError.empty }
        var imported: [Profile] = []
        for p in doc.profiles {
            var copy = p.duplicated(named: uniqueName(p.name))
            copy.appBundleIDs = p.appBundleIDs.filter { id in !profiles.contains { $0.appBundleIDs.contains(id) } }
            copy.symbol = p.symbol
            profiles.append(copy)
            imported.append(copy)
        }
        persist()
        return imported
    }

    // MARK: Conflicts

    func conflicts(in profile: Profile, isAppInstalled: (String) -> Bool = { _ in true }) -> [ProfileConflict] {
        var out: [ProfileConflict] = []
        let pairs: [(HeadGesture, HeadGesture)] = [(.nod, .shake), (.tiltLeft, .tiltRight), (.lookUp, .lookDown)]
        for (a, b) in pairs {
            if let ba = profile.binding(for: a), let bb = profile.binding(for: b), ba.isEnabled, bb.isEnabled,
               ba.action.kind != .none, ba.action.kind == bb.action.kind {
                out.append(ProfileConflict(severity: .warning, message: "\(a.title) and \(b.title) both trigger “\(ba.action.name)”."))
            }
        }
        if profile.crown.mode.usesDirectionalActions, profile.crown.clockwise.kind == profile.crown.counterClockwise.kind,
           profile.crown.clockwise.kind != .none {
            out.append(ProfileConflict(severity: .error, message: "Crown clockwise and counter-clockwise trigger the same action."))
        }
        if profile.crown.mode == .volume, profile.headGestures.contains(where: { $0.isEnabled && ($0.action.kind == .media(.volumeUp) || $0.action.kind == .media(.volumeDown)) }) {
            out.append(ProfileConflict(severity: .info, message: "Both the Crown and a head gesture control volume."))
        }
        for b in profile.headGestures where b.isEnabled && b.action.needsConfirmation {
            out.append(ProfileConflict(severity: .warning, message: "\(b.gesture.title) triggers a sensitive action (“\(b.action.name)”); it will always ask for confirmation."))
        }
        for b in profile.headGestures where b.isEnabled && b.gesture.isExperimental {
            out.append(ProfileConflict(severity: .info, message: "\(b.gesture.title) is experimental and may trigger accidentally."))
        }
        var seenButtons: [ActionKind: String] = [:]
        for page in profile.buttonPages {
            if page.buttons.count > ButtonPage.maxButtons {
                out.append(ProfileConflict(severity: .error, message: "Page “\(page.name)” has more than \(ButtonPage.maxButtons) buttons."))
            }
            for button in page.buttons {
                if case .launchApp(let id) = button.action.kind, !isAppInstalled(id) {
                    out.append(ProfileConflict(severity: .warning, message: "“\(button.action.name)” opens \(id), which is not installed."))
                }
                if button.action.kind != .none, let other = seenButtons[button.action.kind], other != button.action.name {
                    out.append(ProfileConflict(severity: .info, message: "“\(button.action.name)” and “\(other)” perform the same action."))
                }
                seenButtons[button.action.kind] = button.action.name
            }
        }
        for id in profile.appBundleIDs {
            let others = profiles.filter { $0.id != profile.id && $0.appBundleIDs.contains(id) }
            if !others.isEmpty {
                out.append(ProfileConflict(severity: .error, message: "\(id) is also assigned to \(others.map(\.name).joined(separator: ", "))."))
            }
        }
        return out.sorted { $0.severity > $1.severity }
    }
}
