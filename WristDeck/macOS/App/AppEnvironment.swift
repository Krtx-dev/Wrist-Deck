import AppKit
import Combine

/// Composition root: constructs and wires every service once, with real implementations.
/// Tests construct the individual components with mocks instead.
@MainActor
final class AppEnvironment: ObservableObject {
    static let shared = AppEnvironment()

    let fileStore: JSONFileStore
    let settings: SettingsStore
    let diagnostics: DiagnosticsManager
    let permissions: PermissionsManager
    let profiles: ProfileManager
    let appLauncher: AppLauncher
    let executor: ShortcutExecutor
    let router: InputEventRouter
    let airPods: AirPodsMotionService
    let pairing: PairingManager
    let api: APIHandler
    let server: WatchHTTPServer
    let devices: DeviceManager
    let simulator: DevelopmentSimulator
    private let foreground = ForegroundAppMonitor()
    private let hotKey = EmergencyHotKey()
    private let confirmer = AlertConfirmationPresenter()
    private var cancellables: Set<AnyCancellable> = []
    @Published private(set) var hotKeyError: String?
    @Published var launchAtLoginError: String?
    private var started = false

    private init() {
        fileStore = JSONFileStore()
        settings = SettingsStore(store: fileStore)
        diagnostics = DiagnosticsManager()
        diagnostics.limit = settings.settings.diagnosticsLimit
        permissions = PermissionsManager()
        profiles = ProfileManager(store: fileStore)
        appLauncher = AppLauncher()
        let settings = self.settings
        let permissions = self.permissions
        executor = ShortcutExecutor(poster: CGEventPoster(), apps: appLauncher,
                                    isAccessibilityTrusted: { permissions.isAccessibilityTrusted },
                                    scriptLookup: { settings.script(withID: $0) })
        router = InputEventRouter(profiles: profiles, executor: executor, confirmer: confirmer, diagnostics: diagnostics,
                                  settingsProvider: { settings.settings })
        router.scriptLookup = { settings.script(withID: $0) }
        airPods = AirPodsMotionService(provider: CoreMotionHeadphoneProvider(), diagnostics: diagnostics)

        let serverID = Self.loadServerID()
        let computerName = Host.current().localizedName ?? "Mac"
        pairing = PairingManager(serverID: serverID, serverName: computerName,
                                 secrets: KeychainSecretStore(service: "com.wristdeck.mac.paired-watches"),
                                 persistence: FileDeviceRecords(store: fileStore))
        api = APIHandler(pairing: pairing, backend: nil, serverName: { computerName })
        server = WatchHTTPServer(handler: api)
        let airPods = self.airPods
        devices = DeviceManager(pairingManager: pairing, router: router, profiles: profiles, settings: settings,
                                diagnostics: diagnostics, confirmer: confirmer,
                                statusProvider: { (airPods.isConnected, permissions.isAccessibilityTrusted) })
        simulator = DevelopmentSimulator(router: router, airPods: airPods, profiles: profiles)
    }

    private static func loadServerID() -> UUID {
        let key = "server.id"
        if let s = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: s) { return id }
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return id
    }

    func start() {
        guard !started else { return }
        started = true

        executor.onPauseRequested = { [weak self] in self?.router.pause(reason: "Pause action") }
        airPods.onGesture = { [weak self] event in
            guard let self else { return }
            Task { await self.router.route(event) }
        }

        // Profiles follow the frontmost app.
        foreground.onChange = { [weak self] bundleID, name in
            self?.profiles.setFrontmostApp(bundleID: bundleID, name: name)
        }
        foreground.start()

        // Settings → dependent services.
        settings.$settings
            .sink { [weak self] s in self?.apply(s) }
            .store(in: &cancellables)
        profiles.$revision
            .sink { [weak self] _ in self?.applyGestureBindings() }
            .store(in: &cancellables)

        hotKey.onTrigger = { [weak self] in
            guard let self else { return }
            self.router.togglePause()
        }

        // Network server.
        server.onStateChange = { [weak self] state in
            Task { @MainActor in self?.devices.setServerState(state) }
        }
        Task {
            await api.setBackend(devices)
            devices.start()
            server.start()
        }
        diagnostics.log(.system, "WristDeck started", detail: "Accessibility: \(permissions.accessibility.title), Motion: \(permissions.motion.title)")
        if !permissions.isAccessibilityTrusted {
            diagnostics.log(.permission, "Accessibility permission not granted",
                            detail: "Keyboard, mouse, scroll and media actions will fail until WristDeck is enabled in System Settings › Privacy & Security › Accessibility.",
                            isError: true)
        }
        if !airPods.isSupported {
            diagnostics.log(.airpods, "Headphone motion is not available on this Mac", detail: "AirPods gestures are disabled.")
        }
    }

    private var lastHotKey: (Bool, HotKeyChoice)?

    private func apply(_ s: AppSettings) {
        profiles.defaultProfileID = s.defaultProfileID
        profiles.autoSwitching = s.autoProfileSwitching
        diagnostics.limit = s.diagnosticsLimit
        applyGestureBindings(s)
        if lastHotKey.map({ $0 != (s.emergencyHotKeyEnabled, s.emergencyHotKey) }) ?? true {
            lastHotKey = (s.emergencyHotKeyEnabled, s.emergencyHotKey)
            if s.emergencyHotKeyEnabled {
                hotKey.register(s.emergencyHotKey.shortcut)
                hotKeyError = hotKey.lastError
            } else {
                hotKey.unregister()
                hotKeyError = nil
            }
        }
    }

    private func applyGestureBindings(_ s: AppSettings? = nil) {
        let s = s ?? settings.settings
        let enabled = Set(profiles.activeProfile.headGestures.filter(\.isEnabled).map(\.gesture))
        airPods.configure(thresholds: s.head, enabledGestures: enabled, gesturesEnabled: s.airPodsGesturesEnabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            settings.settings.launchAtLogin = LaunchAtLogin.isEnabled
            launchAtLoginError = nil
        } catch {
            settings.settings.launchAtLogin = LaunchAtLogin.isEnabled
            launchAtLoginError = error.localizedDescription
        }
    }

    /// Master "armed" state: something can currently control the Mac.
    var isArmed: Bool {
        !router.isPaused && (settings.settings.watchInputEnabled || settings.settings.airPodsGesturesEnabled)
    }
}

/// Paired-device metadata (names, dates) in Application Support. Keys live in the Keychain.
final class FileDeviceRecords: DeviceRecordPersisting, @unchecked Sendable {
    private let store: JSONFileStore
    init(store: JSONFileStore) { self.store = store }
    func loadDevices() -> [PairedDevice] { store.load([PairedDevice].self, from: "devices.json") ?? [] }
    func saveDevices(_ devices: [PairedDevice]) { try? store.save(devices, to: "devices.json") }
}
