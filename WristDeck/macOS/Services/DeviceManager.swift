import Foundation
import Combine

/// Tracks Watch sessions and pairing, and implements the backend for the Watch API.
@MainActor
final class DeviceManager: ObservableObject, ControllerBackend {
    struct WatchSession: Identifiable, Equatable {
        var device: PairedDevice
        var sessionID: UUID
        var connectedAt: Date
        var lastSeen: Date
        var eventCount: Int
        var id: String { device.id }
    }

    static let sessionTimeout: TimeInterval = 35

    @Published private(set) var pairing = PairingSnapshot(code: nil, pending: [], devices: [])
    @Published private(set) var sessions: [String: WatchSession] = [:]
    @Published private(set) var serverState: WatchHTTPServer.State = .stopped
    @Published private(set) var addresses: [LocalInterfaceAddress] = []
    @Published private(set) var lastWatchEvent: Date?

    let pairingManager: PairingManager
    private let router: InputEventRouter
    private let profiles: ProfileManager
    private let settings: SettingsStore
    private let diagnostics: DiagnosticsManager
    private let confirmer: ConfirmationPresenting?
    private let statusProvider: () -> (airPodsConnected: Bool, accessibility: Bool)
    private var presentedPairings: Set<UUID> = []
    private var sweepTimer: Timer?

    init(pairingManager: PairingManager, router: InputEventRouter, profiles: ProfileManager, settings: SettingsStore,
         diagnostics: DiagnosticsManager, confirmer: ConfirmationPresenting?,
         statusProvider: @escaping () -> (airPodsConnected: Bool, accessibility: Bool)) {
        self.pairingManager = pairingManager
        self.router = router
        self.profiles = profiles
        self.settings = settings
        self.diagnostics = diagnostics
        self.confirmer = confirmer
        self.statusProvider = statusProvider
        refreshAddresses()
    }

    func start() {
        let pm = pairingManager
        let forward: @Sendable (PairingSnapshot) -> Void = { [weak self] snap in
            Task { @MainActor in self?.apply(snap) }
        }
        Task { await pm.setObserver(forward) }
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
    }

    func setServerState(_ state: WatchHTTPServer.State) {
        guard state != serverState else { return }
        serverState = state
        switch state {
        case .listening(let port): diagnostics.log(.connection, "Listening for Apple Watch on port \(port)")
        case .failed(let msg): diagnostics.log(.connection, "Server failed", detail: msg, isError: true)
        default: break
        }
        refreshAddresses()
    }

    func refreshAddresses() { addresses = NetworkInterfaces.localAddresses() }

    var listeningPort: UInt16? {
        if case .listening(let p) = serverState { return p }
        return nil
    }

    var connectedWatch: WatchSession? {
        sessions.values.sorted { $0.lastSeen > $1.lastSeen }.first
    }

    var watchState: DeviceConnectionState {
        if case .failed(let m) = serverState { return .unavailable(reason: m) }
        guard connectedWatch != nil else { return pairing.devices.isEmpty ? .disconnected : .disconnected }
        if router.isPaused || !settings.settings.watchInputEnabled { return .paused }
        return .connected
    }

    private func sweep() {
        let now = Date()
        for (id, s) in sessions where now.timeIntervalSince(s.lastSeen) > Self.sessionTimeout {
            sessions[id] = nil
            router.resetContinuousState()
            diagnostics.log(.connection, "\(s.device.name) timed out", detail: "No requests for \(Int(Self.sessionTimeout)) s.", source: .watch)
        }
    }

    private func apply(_ snap: PairingSnapshot) {
        pairing = snap
        // Drop sessions for devices that were unpaired.
        for id in sessions.keys where !snap.devices.contains(where: { $0.id == id }) { sessions[id] = nil }
        for p in snap.pending where p.state == .pending && !presentedPairings.contains(p.id) {
            presentedPairings.insert(p.id)
            presentApproval(p)
        }
    }

    private func presentApproval(_ p: PendingPairingInfo) {
        guard let confirmer else { return }
        Task { @MainActor in
            let ok = await confirmer.confirm(
                title: "Pair “\(p.deviceName)” with WristDeck?",
                message: "Check that your Watch shows the code \(p.sas).\n\nOnly approve if the codes match and you started pairing. An approved Watch can control this Mac using the actions configured in WristDeck.",
                confirmTitle: "Pair")
            if ok {
                do {
                    try await pairingManager.approve(p.id)
                    diagnostics.log(.pairing, "Approved \(p.deviceName)", detail: "Verification code \(p.sas)")
                } catch {
                    diagnostics.log(.pairing, "Could not approve \(p.deviceName)", detail: (error as? TransportError)?.userMessage ?? "\(error)", isError: true)
                }
            } else {
                await pairingManager.reject(p.id)
                diagnostics.log(.pairing, "Declined \(p.deviceName)")
            }
        }
    }

    // MARK: User actions

    func generatePairingCode() {
        refreshAddresses()
        Task {
            await pairingManager.generateCode()
            diagnostics.log(.pairing, "New pairing code generated", detail: "Valid for \(Int(PairingManager.codeLifetime)) seconds.")
        }
    }

    func cancelPairingCode() { Task { await pairingManager.invalidateCode() } }

    func approve(_ id: UUID) { Task { try? await pairingManager.approve(id) } }
    func reject(_ id: UUID) { Task { await pairingManager.reject(id) } }

    func unpair(_ device: PairedDevice) {
        Task {
            await pairingManager.unpair(deviceID: device.id)
            diagnostics.log(.pairing, "Unpaired \(device.name)")
        }
    }

    func resetAllPairings() {
        Task {
            await pairingManager.resetAll()
            sessions.removeAll()
            diagnostics.log(.pairing, "All pairings reset")
        }
    }

    // MARK: ControllerBackend

    func currentStatus() async -> DeviceStatus {
        let s = statusProvider()
        let active = profiles.activeProfile
        return DeviceStatus(serverName: Host.current().localizedName ?? "Mac", isPaused: router.isPaused,
                            watchInputEnabled: settings.settings.watchInputEnabled,
                            activeProfileID: active.id, activeProfileName: active.name, profileIsManual: profiles.isManual,
                            frontmostAppName: profiles.frontmostAppName, airPodsConnected: s.airPodsConnected,
                            accessibilityGranted: s.accessibility, profileRevision: profiles.revision)
    }

    func watchConfiguration() async -> WatchConfiguration {
        let active = profiles.activeProfile
        func summary(_ p: Profile) -> WatchConfiguration.ProfileSummary { .init(id: p.id, name: p.name, symbol: p.symbol) }
        return WatchConfiguration(
            revision: profiles.revision,
            activeProfile: summary(active),
            profileIsManual: profiles.isManual,
            profiles: profiles.profiles.map(summary),
            crownMode: active.crown.mode,
            crown: settings.settings.crown,
            pages: active.buttonPages.map { page in
                .init(id: page.id, name: page.name, buttons: page.buttons.map {
                    .init(id: $0.id, label: $0.action.name, symbol: $0.action.symbol, needsConfirmation: $0.action.needsConfirmation)
                })
            },
            wristGesturesEnabled: settings.settings.wristGesturesEnabled)
    }

    func selectProfile(_ id: UUID?) async -> WatchConfiguration {
        profiles.selectManual(id)
        diagnostics.log(.input, id == nil ? "Profile set to automatic from Watch" : "Profile “\(profiles.activeProfile.name)” selected from Watch", source: .watch)
        return await watchConfiguration()
    }

    func handleEvents(_ events: [InputEvent], from device: PairedDevice) async -> [EventAck] {
        touch(device)
        lastWatchEvent = Date()
        var acks: [EventAck] = []
        for var e in events {
            // The transport determines the source; a Watch cannot claim to be another device.
            e.source = .watch
            let outcome = await router.route(e)
            acks.append(EventAck(sequence: e.sequence, outcome: outcome))
        }
        if let rtt = events.last.map({ Date().timeIntervalSince($0.timestamp) * 1000 }) {
            diagnostics.recordWatchLatency(rtt)
        }
        sessions[device.id]?.eventCount += events.count
        return acks
    }

    private func touch(_ device: PairedDevice) {
        if sessions[device.id] != nil {
            sessions[device.id]?.lastSeen = Date()
            sessions[device.id]?.device = device
        }
    }

    func sessionStarted(device: PairedDevice, sessionID: UUID) async {
        let isNew = sessions[device.id]?.sessionID != sessionID
        sessions[device.id] = WatchSession(device: device, sessionID: sessionID, connectedAt: sessions[device.id]?.connectedAt ?? Date(),
                                           lastSeen: Date(), eventCount: sessions[device.id]?.eventCount ?? 0)
        if isNew {
            router.resetContinuousState()
            diagnostics.log(.connection, "\(device.name) connected", source: .watch)
            await pairingManager.persistLastSeen()
        }
    }

    func sessionEnded(device: PairedDevice) async {
        sessions[device.id] = nil
        router.resetContinuousState()
        diagnostics.log(.connection, "\(device.name) disconnected", source: .watch)
    }

    func deviceUnpaired(device: PairedDevice) async {
        sessions[device.id] = nil
        diagnostics.log(.pairing, "\(device.name) unpaired itself", source: .watch)
    }

    func transportEvent(_ message: String, isError: Bool) async {
        diagnostics.log(.connection, message, isError: isError)
    }

    /// Called for every authenticated request so heartbeats keep sessions alive.
    func noteActivity(deviceID: String) async {
        sessions[deviceID]?.lastSeen = Date()
    }
}
