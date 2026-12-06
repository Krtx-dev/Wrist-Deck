import Foundation
import WatchKit

/// Keychain-backed storage for the approved Mac's credentials.
final class KeychainCredentialStore: CredentialStore, @unchecked Sendable {
    private let secrets = KeychainSecretStore(service: "com.wristdeck.watch.credentials")
    private let account = "paired-mac"

    func load() -> ServerCredentials? {
        guard let data = secrets.get(account: account) else { return nil }
        return try? WireCoding.decode(ServerCredentials.self, from: data)
    }

    func save(_ credentials: ServerCredentials) throws {
        try secrets.set(WireCoding.encode(credentials), account: account)
    }

    func delete() { secrets.remove(account: account) }
}

/// Main-actor façade over `ControllerClient` for SwiftUI.
@MainActor
final class WatchConnectionClient: ObservableObject {
    @Published private(set) var state: ClientState
    @Published private(set) var configuration: WatchConfiguration?
    @Published private(set) var status: DeviceStatus?
    @Published private(set) var latencyMs: Double?
    @Published private(set) var lastError: TransportError?
    @Published private(set) var lastOutcome: EventOutcome?
    @Published private(set) var serverName: String?

    private let client: ControllerClient
    private let haptics: HapticFeedbackManager
    private var heartbeatTask: Task<Void, Never>?
    private var pairingPoll: Task<Void, Never>?

    static func deviceID() -> String {
        let key = "watch.deviceID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    init(haptics: HapticFeedbackManager) {
        self.haptics = haptics
        let store = KeychainCredentialStore()
        let creds = store.load()
        state = creds == nil ? .unpaired : .disconnected
        serverName = creds?.serverName
        let box = UpdateBox()
        client = ControllerClient(transport: URLSessionTransport(), store: store, deviceID: Self.deviceID(),
                                  deviceName: WKInterfaceDevice.current().name,
                                  appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
                                  onUpdate: { update in box.forward(update) })
        box.target = self
    }

    /// Bridges actor callbacks onto the main actor without retaining the client.
    private final class UpdateBox: @unchecked Sendable {
        weak var target: WatchConnectionClient?
        func forward(_ update: ClientUpdate) {
            Task { @MainActor [weak self] in self?.target?.apply(update) }
        }
    }

    private func apply(_ update: ClientUpdate) {
        switch update {
        case .state(let s):
            let previous = state
            state = s
            if s == .connected && previous != .connected { haptics.play(.connected) }
            if case .authFailed = s { haptics.play(.failure) }
            if case .reconnecting = s, previous == .connected { haptics.play(.failure) }
            if s == .connected { startHeartbeat() } else if s != .connecting { stopHeartbeat() }
        case .configuration(let c): configuration = c
        case .status(let st): status = st; serverName = st.serverName
        case .acks(let acks):
            // Haptics only for discrete actions; continuous input would buzz constantly.
            for ack in acks {
                switch ack.outcome {
                case .executed(let name) where !name.isEmpty && !Self.isContinuousName(name):
                    lastOutcome = ack.outcome; haptics.play(.success)
                case .awaitingConfirmation:
                    lastOutcome = ack.outcome; haptics.play(.notification)
                case .failed, .rejected:
                    lastOutcome = ack.outcome; haptics.play(.failure)
                default: break
                }
            }
        case .latency(let l): latencyMs = l * 1000
        case .error(let e): lastError = e
        case .dropped: break
        }
    }

    private static func isContinuousName(_ name: String) -> Bool {
        CrownMode.allCases.contains { $0.isScroll && $0.title == name } || name == "Move pointer"
    }

    var isPaired: Bool {
        switch state {
        case .unpaired, .pairing, .awaitingApproval: return false
        default: return true
        }
    }

    // MARK: Lifecycle

    func activate() {
        guard isPaired else { return }
        Task { await client.reconnectNow() }
    }

    func deactivate() {
        stopHeartbeat()
        Task { await client.disconnect() }
    }

    func retry() { Task { await client.reconnectNow() } }

    private func startHeartbeat() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                // Battery-aware: slower heartbeats in Low Power Mode.
                let interval: UInt64 = ProcessInfo.processInfo.isLowPowerModeEnabled ? 20 : 10
                try? await Task.sleep(nanoseconds: interval * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.client.heartbeat()
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }

    // MARK: Input

    func send(_ payload: InputPayload) {
        Task { await client.send(payload) }
    }

    func selectProfile(_ id: UUID?) { Task { await client.selectProfile(id) } }

    // MARK: Pairing

    func pair(host: String, port: UInt16, code: String) async -> Result<String, TransportError> {
        do {
            let sas = try await client.startPairing(host: host, port: port, code: code)
            startPolling()
            return .success(sas)
        } catch {
            let e = (error as? TransportError) ?? .unreachable
            lastError = e
            haptics.play(.failure)
            return .failure(e)
        }
    }

    private func startPolling() {
        pairingPoll?.cancel()
        pairingPoll = Task { [weak self] in
            let deadline = Date().addingTimeInterval(180)
            while !Task.isCancelled, Date() < deadline {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                do {
                    let result = try await self.client.pollPairingApproval()
                    if result != .pending {
                        if result == .approved { self.haptics.play(.success) } else { self.haptics.play(.failure) }
                        return
                    }
                } catch {
                    let e = (error as? TransportError) ?? .unreachable
                    self.lastError = e
                    if !e.isTransient { self.haptics.play(.failure); return }
                }
            }
            await self?.client.cancelPairing()
        }
    }

    func cancelPairing() {
        pairingPoll?.cancel()
        Task { await client.cancelPairing() }
    }

    func unpair() {
        stopHeartbeat()
        configuration = nil
        status = nil
        serverName = nil
        Task { await client.unpair() }
    }
}
