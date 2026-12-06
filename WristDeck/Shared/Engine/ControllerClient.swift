import Foundation
import CryptoKit

/// Credentials for an approved pairing, stored in the Keychain on the Watch.
struct ServerCredentials: Codable, Equatable, Sendable {
    var host: String
    var port: UInt16
    var serverID: UUID
    var serverName: String
    var deviceID: String
    var sessionKey: Data
    var pairedAt: Date
}

protocol CredentialStore: Sendable {
    func load() -> ServerCredentials?
    func save(_ credentials: ServerCredentials) throws
    func delete()
}

final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: ServerCredentials?
    init(_ value: ServerCredentials? = nil) { self.value = value }
    func load() -> ServerCredentials? { lock.lock(); defer { lock.unlock() }; return value }
    func save(_ credentials: ServerCredentials) throws { lock.lock(); value = credentials; lock.unlock() }
    func delete() { lock.lock(); value = nil; lock.unlock() }
}

enum ClientState: Equatable, Sendable {
    case unpaired
    case pairing
    case awaitingApproval(sas: String)
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case authFailed(TransportError)
    case disconnected

    var title: String {
        switch self {
        case .unpaired: return "Not Paired"
        case .pairing: return "Pairing…"
        case .awaitingApproval: return "Approve on Mac"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .reconnecting: return "Reconnecting…"
        case .authFailed: return "Pair Again"
        case .disconnected: return "Disconnected"
        }
    }

    var canSendInput: Bool { self == .connected }
}

enum ClientUpdate: Sendable {
    case state(ClientState)
    case configuration(WatchConfiguration)
    case status(DeviceStatus)
    case acks([EventAck])
    case latency(TimeInterval)
    case error(TransportError)
    case dropped(InputPayload)
}

/// Platform-neutral Watch-side client: pairing, authentication, event transport,
/// acknowledgements, coalescing and reconnection with backoff.
///
/// Invariant: input is only transmitted in `.connected`. Any authentication failure moves
/// the client to `.authFailed` and clears pending input, so no commands are issued after
/// a failure until the user pairs again.
actor ControllerClient {
    struct Tuning: Sendable {
        var requestTimeout: TimeInterval = 3
        var maxBatch = 24
        var backoffBase: TimeInterval = 0.5
        var backoffMax: TimeInterval = 15
        var maxReconnectAttempts = 8
    }

    private let transport: HTTPTransport
    private let store: CredentialStore
    private let clock: WDClock
    private let deviceID: String
    private let deviceName: String
    private let appVersion: String
    private var tuning: Tuning
    private let onUpdate: @Sendable (ClientUpdate) -> Void

    let sessionID = UUID()
    private(set) var state: ClientState = .unpaired
    private(set) var credentials: ServerCredentials?
    private(set) var configuration: WatchConfiguration?
    private(set) var lastStatus: DeviceStatus?
    private(set) var lastLatency: TimeInterval?
    private(set) var clockOffset: TimeInterval = 0
    private var outbox = EventOutbox()
    private var sequence: UInt64 = 0
    private var inFlight = false
    private var reconnectAttempt = 0
    private var reconnectTask: Task<Void, Never>?
    private var pending: PendingPairing?

    private struct PendingPairing {
        var host: String
        var port: UInt16
        var pairingID: UUID
        var serverID: UUID
        var serverName: String
        var sessionKey: Data
        var sas: String
    }

    init(transport: HTTPTransport, store: CredentialStore, clock: WDClock = SystemClock(),
         deviceID: String, deviceName: String, appVersion: String = "1.0", tuning: Tuning = Tuning(),
         onUpdate: @escaping @Sendable (ClientUpdate) -> Void = { _ in }) {
        self.transport = transport
        self.store = store
        self.clock = clock
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.appVersion = appVersion
        self.tuning = tuning
        self.onUpdate = onUpdate
        self.credentials = store.load()
        self.state = credentials == nil ? .unpaired : .disconnected
    }

    // MARK: - State

    private func setState(_ s: ClientState) {
        guard s != state else { return }
        state = s
        onUpdate(.state(s))
    }

    var serverTimeNow: Date { clock.now().addingTimeInterval(clockOffset) }

    static func baseURL(host: String, port: UInt16) -> URL? {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let h = trimmed.contains(":") && !trimmed.hasPrefix("[") ? "[\(trimmed)]" : trimmed
        return URL(string: "http://\(h):\(port)")
    }

    // MARK: - Pairing

    /// Step 1: proves knowledge of the pairing code and performs the key agreement.
    /// Returns the short authentication string the user must compare with the Mac.
    func startPairing(host: String, port: UInt16, code: String) async throws -> String {
        reconnectTask?.cancel()
        setState(.pairing)
        do {
            guard let base = Self.baseURL(host: host, port: port) else { throw TransportError.badRequest }
            // Health check: verifies reachability and protocol compatibility, and syncs clocks.
            let healthResp = try await transport.send(TransportRequest(method: "GET", url: base.appendingPathComponent(WDEndpoint.health),
                                                                       headers: [WDHeader.protocolVersion: String(ProtocolVersion.current)],
                                                                       body: Data(), timeout: tuning.requestTimeout))
            guard healthResp.status == 200 else { throw Self.decodeError(healthResp) }
            let health = try WireCoding.decode(HealthResponse.self, from: healthResp.body)
            guard ProtocolVersion.isSupported(health.protocolVersion) || health.minimumProtocolVersion <= ProtocolVersion.current else {
                throw TransportError.protocolMismatch
            }
            clockOffset = health.serverTime.timeIntervalSince(clock.now())

            let key = Curve25519.KeyAgreement.PrivateKey()
            let pub = key.publicKey.rawRepresentation.base64EncodedString()
            let nonce = PairingCrypto.randomBytes(16).base64EncodedString()
            let normalizedCode = code.filter(\.isNumber)
            let req = PairRequest(protocolVersion: ProtocolVersion.current, deviceID: deviceID, deviceName: deviceName,
                                  clientPublicKey: pub, clientNonce: nonce,
                                  codeProof: PairingCrypto.codeProof(code: normalizedCode, deviceID: deviceID, clientPublicKey: pub, clientNonce: nonce))
            let body = try WireCoding.encode(req)
            let resp = try await transport.send(TransportRequest(method: "POST", url: base.appendingPathComponent(WDEndpoint.pairRequest),
                                                                 headers: [WDHeader.protocolVersion: String(ProtocolVersion.current), "Content-Type": "application/json"],
                                                                 body: body, timeout: tuning.requestTimeout))
            guard resp.status == 200 else { throw Self.decodeError(resp) }
            let pr = try WireCoding.decode(PairResponse.self, from: resp.body)
            let secrets = try PairingCrypto.derive(privateKey: key, peerPublicKey: pr.serverPublicKey, clientNonce: nonce,
                                                   serverNonce: pr.serverNonce, code: normalizedCode)
            pending = PendingPairing(host: host, port: port, pairingID: pr.pairingID, serverID: pr.serverID,
                                     serverName: pr.serverName, sessionKey: secrets.sessionKey, sas: secrets.sas)
            setState(.awaitingApproval(sas: secrets.sas))
            return secrets.sas
        } catch {
            pending = nil
            setState(credentials == nil ? .unpaired : .disconnected)
            throw Self.normalize(error)
        }
    }

    /// Step 2: polls once for the user's decision on the Mac.
    func pollPairingApproval() async throws -> PairingState {
        guard let p = pending, let base = Self.baseURL(host: p.host, port: p.port) else { throw TransportError.pairingNotFound }
        do {
            let resp: PairStatusResponse = try await signedRequest(base: base, path: WDEndpoint.pairStatus,
                                                                   body: PairStatusRequest(pairingID: p.pairingID), key: p.sessionKey)
            switch resp.state {
            case .approved:
                let creds = ServerCredentials(host: p.host, port: p.port, serverID: p.serverID, serverName: resp.serverName,
                                              deviceID: deviceID, sessionKey: p.sessionKey, pairedAt: clock.now())
                try store.save(creds)
                credentials = creds
                pending = nil
                setState(.connecting)
                await connect()
            case .rejected, .expired:
                pending = nil
                setState(credentials == nil ? .unpaired : .disconnected)
            case .pending:
                break
            }
            return resp.state
        } catch TransportError.pairingPending {
            return .pending
        } catch {
            let e = Self.normalize(error)
            if e == .pairingRejected || e == .pairingNotFound || e == .pairingCodeExpired {
                pending = nil
                setState(credentials == nil ? .unpaired : .disconnected)
            }
            throw e
        }
    }

    func cancelPairing() {
        pending = nil
        setState(credentials == nil ? .unpaired : .disconnected)
    }

    // MARK: - Session

    /// Authenticated hello: syncs the clock and downloads configuration.
    func connect() async {
        guard let creds = credentials, let base = Self.baseURL(host: creds.host, port: creds.port) else {
            setState(.unpaired); return
        }
        if state != .connected { setState(reconnectAttempt > 0 ? .reconnecting(attempt: reconnectAttempt) : .connecting) }
        do {
            let started = clock.now()
            let resp: HelloResponse = try await signedRequest(base: base, path: WDEndpoint.hello,
                                                              body: HelloRequest(sessionID: sessionID, deviceName: deviceName, appVersion: appVersion),
                                                              key: creds.sessionKey)
            let rtt = clock.now().timeIntervalSince(started)
            // Estimate offset assuming symmetric latency.
            clockOffset = resp.serverTime.timeIntervalSince(started.addingTimeInterval(rtt / 2))
            lastLatency = rtt
            onUpdate(.latency(rtt))
            reconnectAttempt = 0
            configuration = resp.configuration
            lastStatus = resp.status
            onUpdate(.configuration(resp.configuration))
            onUpdate(.status(resp.status))
            setState(.connected)
            await flush()
        } catch {
            await handleFailure(Self.normalize(error))
        }
    }

    private func handleFailure(_ error: TransportError) async {
        onUpdate(.error(error))
        if error.requiresRepair {
            outbox.clear()
            reconnectTask?.cancel()
            setState(.authFailed(error))
            return
        }
        // Never keep streaming continuous input into a broken connection.
        outbox.dropContinuous()
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectAttempt += 1
        guard reconnectAttempt <= tuning.maxReconnectAttempts else {
            outbox.clear()
            setState(.disconnected)
            return
        }
        setState(.reconnecting(attempt: reconnectAttempt))
        let delay = min(tuning.backoffBase * pow(2, Double(reconnectAttempt - 1)), tuning.backoffMax) * Double.random(in: 0.85...1.15)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.connect()
        }
    }

    /// Manual retry, resetting the backoff schedule.
    func reconnectNow() async {
        reconnectTask?.cancel()
        reconnectAttempt = 0
        await connect()
    }

    // MARK: - Input

    /// Queues input for delivery. Returns false (and drops the input) when not connected.
    @discardableResult
    func send(_ payload: InputPayload) async -> Bool {
        guard state.canSendInput else {
            onUpdate(.dropped(payload))
            return false
        }
        outbox.enqueue(payload, at: clock.now())
        await flush()
        return true
    }

    /// Sends queued events. At most one request is in flight; anything arriving meanwhile is
    /// coalesced and sent as soon as the current request completes.
    private func flush() async {
        guard !inFlight else { return }
        inFlight = true
        defer { inFlight = false }
        while state == .connected, let creds = credentials, let base = Self.baseURL(host: creds.host, port: creds.port) {
            let batch = outbox.takeBatch(max: tuning.maxBatch, now: clock.now())
            if batch.isEmpty { break }
            let events = batch.map { item -> InputEvent in
                sequence += 1
                return InputEvent(source: .watch, sessionID: sessionID, sequence: sequence,
                                  timestamp: item.createdAt.addingTimeInterval(clockOffset), payload: item.payload)
            }
            do {
                let started = clock.now()
                let resp: EventBatchResponse = try await signedRequest(base: base, path: WDEndpoint.events,
                                                                       body: EventBatch(events: events), key: creds.sessionKey)
                let rtt = clock.now().timeIntervalSince(started)
                lastLatency = rtt
                onUpdate(.latency(rtt))
                lastStatus = resp.status
                onUpdate(.acks(resp.acks))
                onUpdate(.status(resp.status))
                if let config = configuration, resp.status.profileRevision != config.revision {
                    await refreshConfiguration()
                }
            } catch {
                let e = Self.normalize(error)
                if !e.requiresRepair { outbox.requeueDiscrete(batch) }
                await handleFailure(e)
                return
            }
        }
    }

    func refreshConfiguration() async {
        guard state == .connected, let creds = credentials, let base = Self.baseURL(host: creds.host, port: creds.port) else { return }
        do {
            let config: WatchConfiguration = try await signedRequest(base: base, path: WDEndpoint.profile, body: EmptyBody(), key: creds.sessionKey)
            configuration = config
            onUpdate(.configuration(config))
        } catch {
            await handleFailure(Self.normalize(error))
        }
    }

    func selectProfile(_ id: UUID?) async {
        guard state == .connected, let creds = credentials, let base = Self.baseURL(host: creds.host, port: creds.port) else { return }
        do {
            let config: WatchConfiguration = try await signedRequest(base: base, path: WDEndpoint.selectProfile,
                                                                     body: SelectProfileRequest(profileID: id), key: creds.sessionKey)
            configuration = config
            onUpdate(.configuration(config))
        } catch {
            await handleFailure(Self.normalize(error))
        }
    }

    /// Lightweight health check used as a heartbeat while idle.
    func heartbeat() async {
        guard state == .connected, let creds = credentials, let base = Self.baseURL(host: creds.host, port: creds.port) else { return }
        do {
            let started = clock.now()
            let status: DeviceStatus = try await signedRequest(base: base, path: WDEndpoint.status, body: EmptyBody(), key: creds.sessionKey)
            lastLatency = clock.now().timeIntervalSince(started)
            onUpdate(.latency(lastLatency ?? 0))
            lastStatus = status
            onUpdate(.status(status))
            if let config = configuration, status.profileRevision != config.revision { await refreshConfiguration() }
        } catch {
            await handleFailure(Self.normalize(error))
        }
    }

    /// Graceful disconnect when the app goes inactive. Credentials are kept.
    func disconnect() async {
        reconnectTask?.cancel()
        outbox.clear()
        if state == .connected, let creds = credentials, let base = Self.baseURL(host: creds.host, port: creds.port) {
            let _: EmptyBody? = try? await signedRequest(base: base, path: WDEndpoint.disconnect, body: EmptyBody(), key: creds.sessionKey)
        }
        reconnectAttempt = 0
        setState(credentials == nil ? .unpaired : .disconnected)
    }

    /// Removes this pairing on both sides (best effort on the Mac side).
    func unpair() async {
        reconnectTask?.cancel()
        outbox.clear()
        if let creds = credentials, let base = Self.baseURL(host: creds.host, port: creds.port) {
            let _: EmptyBody? = try? await signedRequest(base: base, path: WDEndpoint.unpair, body: EmptyBody(), key: creds.sessionKey)
        }
        store.delete()
        credentials = nil
        configuration = nil
        pending = nil
        setState(.unpaired)
    }

    var droppedEventCount: Int { outbox.droppedCount }

    // MARK: - Signed requests

    private func signedRequest<Body: Encodable, Response: Decodable>(base: URL, path: String, body: Body, key: Data) async throws -> Response {
        let data = try WireCoding.encode(body)
        let headers = RequestSigner.headers(deviceID: deviceID, method: "POST", path: path, body: data, key: key, now: serverTimeNow)
        let resp = try await transport.send(TransportRequest(method: "POST", url: base.appendingPathComponent(path),
                                                             headers: headers, body: data, timeout: tuning.requestTimeout))
        guard let nonce = headers[WDHeader.nonce] else { throw TransportError.internalError }
        // Responses (including errors other than unauthenticated ones) are signed by the Mac.
        if let sig = resp.header(WDHeader.responseSignature) {
            guard RequestSigner.verify(sig, message: RequestSigner.canonicalResponse(requestNonce: nonce, status: resp.status, body: resp.body), key: key) else {
                throw TransportError.responseSignatureInvalid
            }
        } else if resp.status == 200 {
            throw TransportError.responseSignatureInvalid
        }
        if resp.status == 202 { throw TransportError.pairingPending }
        guard resp.status == 200 else { throw Self.decodeError(resp) }
        do {
            return try WireCoding.decode(Response.self, from: resp.body)
        } catch {
            throw TransportError.invalidResponse
        }
    }

    static func decodeError(_ resp: TransportResponse) -> TransportError {
        if let e = try? WireCoding.decode(ErrorResponse.self, from: resp.body) { return e.error }
        switch resp.status {
        case 401: return .unauthenticated
        case 404: return .notFound
        case 429: return .rateLimited
        default: return .invalidResponse
        }
    }

    static func normalize(_ error: Error) -> TransportError {
        if let e = error as? TransportError { return e }
        if error is CancellationError { return .timeout }
        return .unreachable
    }
}
