import Foundation
import CryptoKit

struct PairedDevice: Codable, Identifiable, Equatable, Sendable {
    var id: String // device identifier generated on the Watch
    var name: String
    var pairedAt: Date
    var lastSeen: Date?
}

struct PairingCode: Equatable, Sendable {
    var code: String
    var createdAt: Date
    var expiresAt: Date
    var failedAttempts: Int

    func isExpired(at now: Date) -> Bool { now >= expiresAt }
    var formatted: String { "\(code.prefix(3)) \(code.suffix(3))" }
}

struct PendingPairingInfo: Identifiable, Equatable, Sendable {
    var id: UUID
    var deviceID: String
    var deviceName: String
    var sas: String
    var createdAt: Date
    var expiresAt: Date
    var state: PairingState
}

struct PairingSnapshot: Equatable, Sendable {
    var code: PairingCode?
    var pending: [PendingPairingInfo]
    var devices: [PairedDevice]
}

protocol DeviceRecordPersisting: Sendable {
    func loadDevices() -> [PairedDevice]
    func saveDevices(_ devices: [PairedDevice])
}

final class InMemoryDeviceRecords: DeviceRecordPersisting, @unchecked Sendable {
    private let lock = NSLock()
    private var devices: [PairedDevice] = []
    func loadDevices() -> [PairedDevice] { lock.lock(); defer { lock.unlock() }; return devices }
    func saveDevices(_ d: [PairedDevice]) { lock.lock(); devices = d; lock.unlock() }
}

/// Bounded cache of recently seen request nonces for replay protection.
struct NonceCache: Sendable {
    var window: TimeInterval
    private var seen: [String: Date] = [:]
    init(window: TimeInterval) { self.window = window }

    /// Returns false if the nonce was already used within the window.
    mutating func insert(_ key: String, now: Date) -> Bool {
        if seen.count > 4096 || seen.count % 256 == 0 { prune(now: now) }
        if let t = seen[key], now.timeIntervalSince(t) < window * 2 { return false }
        seen[key] = now
        return true
    }

    mutating func prune(now: Date) {
        seen = seen.filter { now.timeIntervalSince($0.value) < window * 2 }
    }
}

/// Pairing, device authorisation and request authentication on the Mac.
///
/// Pairing protocol (see Documentation/Security.md):
/// 1. The Mac shows a 6-digit code valid for two minutes.
/// 2. The Watch sends an ephemeral X25519 public key with an HMAC proving it knows the code.
///    After 5 wrong proofs the code is locked; a valid proof consumes the code (single use).
/// 3. Both sides derive the session key and a 6-digit short authentication string (SAS).
/// 4. The user approves on the Mac after checking the SAS matches the Watch display, which
///    defeats a man-in-the-middle who does not know the ECDH secrets.
/// 5. Every subsequent request is HMAC-signed with the session key, timestamped and nonce'd.
actor PairingManager {
    static let codeLifetime: TimeInterval = 120
    static let pendingLifetime: TimeInterval = 180
    static let maxFailedAttempts = 5

    nonisolated let serverID: UUID
    private(set) var serverName: String
    private let clock: WDClock
    private let secrets: SecretStore
    private let persistence: DeviceRecordPersisting
    private(set) var code: PairingCode?
    private var pending: [UUID: (info: PendingPairingInfo, key: Data)] = [:]
    private(set) var devices: [String: PairedDevice] = [:]
    private var nonces = NonceCache(window: RequestSigner.allowedClockSkew)
    private var observer: (@Sendable (PairingSnapshot) -> Void)?

    init(serverID: UUID, serverName: String, clock: WDClock = SystemClock(), secrets: SecretStore, persistence: DeviceRecordPersisting) {
        self.serverID = serverID
        self.serverName = serverName
        self.clock = clock
        self.secrets = secrets
        self.persistence = persistence
        for d in persistence.loadDevices() where secrets.get(account: d.id) != nil {
            devices[d.id] = d
        }
    }

    func setObserver(_ observer: (@Sendable (PairingSnapshot) -> Void)?) {
        self.observer = observer
        notify()
    }

    func setServerName(_ name: String) { serverName = name }

    func snapshot() -> PairingSnapshot {
        let now = clock.now()
        return PairingSnapshot(code: code.flatMap { $0.isExpired(at: now) ? nil : $0 },
                               pending: pending.values.map(\.info).filter { $0.expiresAt > now }.sorted { $0.createdAt < $1.createdAt },
                               devices: devices.values.sorted { $0.pairedAt < $1.pairedAt })
    }

    private func notify() { observer?(snapshot()) }

    // MARK: Codes

    @discardableResult
    func generateCode() -> PairingCode {
        var g = SystemRandomNumberGenerator()
        let value = UInt32.random(in: 0..<1_000_000, using: &g)
        let now = clock.now()
        let c = PairingCode(code: String(format: "%06u", value), createdAt: now, expiresAt: now + Self.codeLifetime, failedAttempts: 0)
        code = c
        notify()
        return c
    }

    func invalidateCode() {
        code = nil
        notify()
    }

    // MARK: Pair request

    func handlePairRequest(_ req: PairRequest) throws -> PairResponse {
        let now = clock.now()
        guard ProtocolVersion.isSupported(req.protocolVersion) else { throw TransportError.protocolMismatch }
        guard !req.deviceID.isEmpty, req.deviceID.count <= 128, req.deviceName.count <= 128 else { throw TransportError.badRequest }
        guard var current = code else { throw TransportError.pairingCodeExpired }
        guard !current.isExpired(at: now) else {
            code = nil
            notify()
            throw TransportError.pairingCodeExpired
        }
        guard PairingCrypto.verifyCodeProof(req.codeProof, code: current.code, deviceID: req.deviceID,
                                            clientPublicKey: req.clientPublicKey, clientNonce: req.clientNonce) else {
            current.failedAttempts += 1
            if current.failedAttempts >= Self.maxFailedAttempts {
                code = nil
                notify()
                throw TransportError.pairingLocked
            }
            code = current
            throw TransportError.pairingCodeInvalid
        }
        // Valid proof: the code is single-use.
        code = nil

        let serverKey = Curve25519.KeyAgreement.PrivateKey()
        let serverNonce = PairingCrypto.randomBytes(16).base64EncodedString()
        let secretsOut = try PairingCrypto.derive(privateKey: serverKey, peerPublicKey: req.clientPublicKey,
                                                  clientNonce: req.clientNonce, serverNonce: serverNonce, code: current.code)
        let info = PendingPairingInfo(id: UUID(), deviceID: req.deviceID, deviceName: req.deviceName.isEmpty ? "Apple Watch" : req.deviceName,
                                      sas: secretsOut.sas, createdAt: now, expiresAt: now + Self.pendingLifetime, state: .pending)
        // Only one pending request per device.
        pending = pending.filter { $0.value.info.deviceID != req.deviceID }
        pending[info.id] = (info, secretsOut.sessionKey)
        notify()
        return PairResponse(pairingID: info.id, serverID: serverID, serverName: serverName,
                            serverPublicKey: serverKey.publicKey.rawRepresentation.base64EncodedString(),
                            serverNonce: serverNonce, expiresAt: info.expiresAt)
    }

    func approve(_ pairingID: UUID) throws {
        guard var entry = pending[pairingID], entry.info.state == .pending else { throw TransportError.pairingNotFound }
        let now = clock.now()
        guard entry.info.expiresAt > now else {
            pending[pairingID] = nil
            notify()
            throw TransportError.pairingCodeExpired
        }
        try secrets.set(entry.key, account: entry.info.deviceID)
        devices[entry.info.deviceID] = PairedDevice(id: entry.info.deviceID, name: entry.info.deviceName, pairedAt: now, lastSeen: now)
        persistence.saveDevices(Array(devices.values))
        entry.info.state = .approved
        pending[pairingID] = entry
        notify()
    }

    func reject(_ pairingID: UUID) {
        guard var entry = pending[pairingID] else { return }
        entry.info.state = .rejected
        pending[pairingID] = entry
        notify()
    }

    /// Answers the Watch's poll. The request must be signed with the candidate session key.
    func handlePairStatus(_ request: HTTPRequest) throws -> (PairStatusResponse, Data) {
        let now = clock.now()
        pending = pending.filter { $0.value.info.expiresAt > now || $0.value.info.state == .approved }
        let status = try WireCoding.decode(PairStatusRequest.self, from: request.body)
        guard let entry = pending[status.pairingID] else { throw TransportError.pairingNotFound }
        guard request.header(WDHeader.device) == entry.info.deviceID else { throw TransportError.unauthenticated }
        try verifySignature(request, key: entry.key, deviceID: entry.info.deviceID, now: now)
        switch entry.info.state {
        case .pending:
            return (PairStatusResponse(state: entry.info.expiresAt > now ? .pending : .expired, serverName: serverName), entry.key)
        case .approved:
            pending[status.pairingID] = nil
            notify()
            return (PairStatusResponse(state: .approved, serverName: serverName), entry.key)
        case .rejected, .expired:
            pending[status.pairingID] = nil
            notify()
            return (PairStatusResponse(state: entry.info.state, serverName: serverName), entry.key)
        }
    }

    // MARK: Authentication

    /// Verifies an authenticated request and returns the device and its key.
    func authenticate(_ request: HTTPRequest) throws -> (PairedDevice, Data) {
        guard let deviceID = request.header(WDHeader.device), let device = devices[deviceID],
              let key = secrets.get(account: deviceID) else {
            throw TransportError.notPaired
        }
        let now = clock.now()
        try verifySignature(request, key: key, deviceID: deviceID, now: now)
        var updated = device
        updated.lastSeen = now
        devices[deviceID] = updated
        return (updated, key)
    }

    private func verifySignature(_ request: HTTPRequest, key: Data, deviceID: String, now: Date) throws {
        guard let versionString = request.header(WDHeader.protocolVersion), let version = Int(versionString) else {
            throw TransportError.badRequest
        }
        guard ProtocolVersion.isSupported(version) else { throw TransportError.protocolMismatch }
        guard let tsString = request.header(WDHeader.timestamp), let ts = Int64(tsString),
              let nonce = request.header(WDHeader.nonce), !nonce.isEmpty, nonce.count <= 64,
              let signature = request.header(WDHeader.signature) else {
            throw TransportError.unauthenticated
        }
        let message = RequestSigner.canonicalRequest(method: request.method, path: request.path, timestampMs: ts, nonce: nonce, body: request.body)
        guard RequestSigner.verify(signature, message: message, key: key) else { throw TransportError.invalidSignature }
        let requestTime = Date(timeIntervalSince1970: Double(ts) / 1000)
        guard abs(requestTime.timeIntervalSince(now)) <= RequestSigner.allowedClockSkew else { throw TransportError.clockSkew }
        // Only record the nonce after the signature is valid, so unauthenticated traffic
        // cannot fill the cache.
        guard nonces.insert("\(deviceID):\(nonce)", now: now) else { throw TransportError.replayDetected }
    }

    // MARK: Device management

    func unpair(deviceID: String) {
        devices[deviceID] = nil
        secrets.remove(account: deviceID)
        persistence.saveDevices(Array(devices.values))
        notify()
    }

    func resetAll() {
        for id in devices.keys { secrets.remove(account: id) }
        devices.removeAll()
        pending.removeAll()
        code = nil
        persistence.saveDevices([])
        notify()
    }

    func persistLastSeen() {
        persistence.saveDevices(Array(devices.values))
    }
}
