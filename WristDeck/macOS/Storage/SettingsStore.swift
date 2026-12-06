import Foundation
import Combine

/// Atomic JSON file persistence in Application Support.
struct JSONFileStore: Sendable {
    let directory: URL

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("WristDeck", isDirectory: true)
    }

    init(directory: URL = JSONFileStore.defaultDirectory) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? WireCoding.decode(type, from: data)
    }

    func save<T: Encodable>(_ value: T, to name: String) throws {
        let data = try WireCoding.encode(value, pretty: true)
        try data.write(to: url(name), options: [.atomic])
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }
}

enum HotKeyChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case controlOptionCommandP
    case controlOptionCommandPeriod
    case controlOptionCommandEscape
    case controlShiftCommandP

    var id: String { rawValue }
    var shortcut: KeyShortcut {
        switch self {
        case .controlOptionCommandP: return KeyShortcut(VK.p, [.control, .option, .command])
        case .controlOptionCommandPeriod: return KeyShortcut(VK.period, [.control, .option, .command])
        case .controlOptionCommandEscape: return KeyShortcut(VK.escape, [.control, .option, .command])
        case .controlShiftCommandP: return KeyShortcut(VK.p, [.control, .shift, .command])
        }
    }
    var title: String { shortcut.displayString }
}

/// All persisted user preferences. Decoding tolerates missing keys so older settings files
/// keep working after upgrades.
struct AppSettings: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var launchAtLogin = false
    var hasCompletedOnboarding = false
    var defaultProfileID: UUID?
    var autoProfileSwitching = true

    var watchInputEnabled = true
    var watchHapticsEnabled = true
    var crown = CrownSettings()
    var pointerSpeed: Double = 1.0
    var wristGesturesEnabled = false

    var airPodsGesturesEnabled = false
    var trainingMode = false
    var head = HeadGestureThresholds()
    var gestureConfidenceThreshold: Double = 0.55

    var emergencyHotKeyEnabled = true
    var emergencyHotKey: HotKeyChoice = .controlOptionCommandPeriod
    /// Minimum time between two executions of the same discrete action from one source.
    var repeatGuardMs: Double = 250
    /// Foreground apps in which external input is never executed.
    var blockedAppBundleIDs: [String] = ["com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password", "com.bitwarden.desktop"]
    var approvedScripts: [ApprovedScript] = []
    var customActions: [ActionDefinition] = []
    var showMockDevices = false
    var diagnosticsLimit = 500

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        schemaVersion = v(.schemaVersion, d.schemaVersion)
        launchAtLogin = v(.launchAtLogin, d.launchAtLogin)
        hasCompletedOnboarding = v(.hasCompletedOnboarding, d.hasCompletedOnboarding)
        defaultProfileID = try? c.decodeIfPresent(UUID.self, forKey: .defaultProfileID)
        autoProfileSwitching = v(.autoProfileSwitching, d.autoProfileSwitching)
        watchInputEnabled = v(.watchInputEnabled, d.watchInputEnabled)
        watchHapticsEnabled = v(.watchHapticsEnabled, d.watchHapticsEnabled)
        crown = v(.crown, d.crown)
        pointerSpeed = v(.pointerSpeed, d.pointerSpeed)
        wristGesturesEnabled = v(.wristGesturesEnabled, d.wristGesturesEnabled)
        airPodsGesturesEnabled = v(.airPodsGesturesEnabled, d.airPodsGesturesEnabled)
        trainingMode = v(.trainingMode, d.trainingMode)
        head = v(.head, d.head)
        gestureConfidenceThreshold = v(.gestureConfidenceThreshold, d.gestureConfidenceThreshold)
        emergencyHotKeyEnabled = v(.emergencyHotKeyEnabled, d.emergencyHotKeyEnabled)
        emergencyHotKey = v(.emergencyHotKey, d.emergencyHotKey)
        repeatGuardMs = v(.repeatGuardMs, d.repeatGuardMs)
        blockedAppBundleIDs = v(.blockedAppBundleIDs, d.blockedAppBundleIDs)
        approvedScripts = v(.approvedScripts, d.approvedScripts)
        customActions = v(.customActions, d.customActions)
        showMockDevices = v(.showMockDevices, d.showMockDevices)
        diagnosticsLimit = v(.diagnosticsLimit, d.diagnosticsLimit)
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let fileName = "settings.json"
    private let store: JSONFileStore
    private var saveWork: DispatchWorkItem?
    @Published var lastSaveError: String?

    @Published var settings: AppSettings {
        didSet { if settings != oldValue { scheduleSave() } }
    }

    init(store: JSONFileStore) {
        self.store = store
        settings = store.load(AppSettings.self, from: Self.fileName) ?? AppSettings()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    func saveNow() {
        saveWork?.cancel()
        do {
            try store.save(settings, to: Self.fileName)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func resetToDefaults() {
        var fresh = AppSettings()
        fresh.hasCompletedOnboarding = settings.hasCompletedOnboarding
        fresh.approvedScripts = settings.approvedScripts
        settings = fresh
        saveNow()
    }

    func script(withID id: UUID) -> ApprovedScript? {
        settings.approvedScripts.first { $0.id == id }
    }
}
