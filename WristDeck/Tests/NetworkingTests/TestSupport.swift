import Foundation

/// Transport that delivers requests straight into an `APIHandler`, with failure injection.
final class InProcessTransport: HTTPTransport, @unchecked Sendable {
    let handler: APIHandler
    var remoteAddress = "192.168.1.42"
    private let lock = NSLock()
    private var _failuresRemaining = 0
    private var _requests: [String] = []
    private var _captured: [TransportRequest] = []
    var tamper: ((inout HTTPRequest) -> Void)?

    init(handler: APIHandler) { self.handler = handler }

    func failNext(_ n: Int) { lock.lock(); _failuresRemaining = n; lock.unlock() }
    var requestPaths: [String] { lock.lock(); defer { lock.unlock() }; return _requests }
    var captured: [TransportRequest] { lock.lock(); defer { lock.unlock() }; return _captured }

    func send(_ request: TransportRequest) async throws -> TransportResponse {
        let fail = lock.withLock { () -> Bool in
            _requests.append(request.url.path)
            _captured.append(request)
            let f = _failuresRemaining > 0
            if f { _failuresRemaining -= 1 }
            return f
        }
        if fail { throw TransportError.unreachable }
        var req = HTTPRequest(method: request.method, path: request.url.path, headers: request.headers, body: request.body, remoteAddress: remoteAddress)
        tamper?(&req)
        let resp = await handler.handle(req)
        return TransportResponse(status: resp.status, headers: resp.headers, body: resp.body)
    }

    /// Replays a previously captured request verbatim.
    func replay(_ request: TransportRequest) async -> HTTPResponse {
        await handler.handle(HTTPRequest(method: request.method, path: request.url.path, headers: request.headers, body: request.body, remoteAddress: remoteAddress))
    }
}

/// Minimal backend that records events and acknowledges them.
final class RecordingBackend: ControllerBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [InputEvent] = []
    private var _selected: [UUID?] = []
    var events: [InputEvent] { lock.lock(); defer { lock.unlock() }; return _events }
    var selected: [UUID?] { lock.lock(); defer { lock.unlock() }; return _selected }
    let profileID = UUID()
    var revision = 1

    func currentStatus() async -> DeviceStatus {
        DeviceStatus(serverName: "Test Mac", isPaused: false, watchInputEnabled: true, activeProfileID: profileID, activeProfileName: "General",
                     profileIsManual: false, frontmostAppName: nil, airPodsConnected: false, accessibilityGranted: true, profileRevision: revision)
    }

    func watchConfiguration() async -> WatchConfiguration {
        let s = WatchConfiguration.ProfileSummary(id: profileID, name: "General", symbol: "circle")
        return WatchConfiguration(revision: revision, activeProfile: s, profileIsManual: false, profiles: [s], crownMode: .verticalScroll,
                                  crown: CrownSettings(), pages: [], wristGesturesEnabled: false)
    }

    func selectProfile(_ id: UUID?) async -> WatchConfiguration {
        lock.withLock { _selected.append(id) }
        return await watchConfiguration()
    }

    func handleEvents(_ events: [InputEvent], from device: PairedDevice) async -> [EventAck] {
        lock.withLock { _events.append(contentsOf: events) }
        return events.map { EventAck(sequence: $0.sequence, outcome: .executed(actionName: "test")) }
    }

    func sessionStarted(device: PairedDevice, sessionID: UUID) async {}
    func sessionEnded(device: PairedDevice) async {}
    func deviceUnpaired(device: PairedDevice) async {}
    func transportEvent(_ message: String, isError: Bool) async {}
    func noteActivity(deviceID: String) async {}
}

final class UpdateRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _updates: [ClientUpdate] = []
    func record(_ u: ClientUpdate) { lock.lock(); _updates.append(u); lock.unlock() }
    var states: [ClientState] {
        lock.lock(); defer { lock.unlock() }
        return _updates.compactMap { if case .state(let s) = $0 { return s } else { return nil } }
    }
    var acks: [EventAck] {
        lock.lock(); defer { lock.unlock() }
        return _updates.flatMap { u -> [EventAck] in if case .acks(let a) = u { return a } else { return [] } }
    }
}

struct TestStack {
    let clock: ManualClock
    let pairing: PairingManager
    let handler: APIHandler
    let backend: RecordingBackend
    let transport: InProcessTransport
    let client: ControllerClient
    let store: InMemoryCredentialStore
    let updates: UpdateRecorder

    static func make(tuning: ControllerClient.Tuning = .init(backoffBase: 0.01, backoffMax: 0.05)) -> TestStack {
        let clock = ManualClock(Date())
        let pairing = PairingManager(serverID: UUID(), serverName: "Test Mac", clock: clock, secrets: InMemorySecretStore(), persistence: InMemoryDeviceRecords())
        let backend = RecordingBackend()
        let handler = APIHandler(pairing: pairing, backend: backend, clock: clock, serverName: { "Test Mac" })
        let transport = InProcessTransport(handler: handler)
        let store = InMemoryCredentialStore()
        let updates = UpdateRecorder()
        let client = ControllerClient(transport: transport, store: store, clock: clock, deviceID: "watch-1", deviceName: "Test Watch",
                                      tuning: tuning, onUpdate: { updates.record($0) })
        return TestStack(clock: clock, pairing: pairing, handler: handler, backend: backend, transport: transport, client: client, store: store, updates: updates)
    }

    /// Runs the whole pairing flow including user approval on the Mac.
    func pair() async throws {
        let code = await pairing.generateCode().code
        _ = try await client.startPairing(host: "192.168.1.10", port: 47621, code: code)
        guard let pending = await pairing.snapshot().pending.first else { throw TransportError.pairingNotFound }
        try await pairing.approve(pending.id)
        let state = try await client.pollPairingApproval()
        guard state == .approved else { throw TransportError.pairingRejected }
    }
}
