import CryptoKit
import Foundation

/// Session security built only from CryptoKit primitives (X25519, HKDF-SHA256, HMAC, ChaCha20-Poly1305).
///
/// Pairing: the client commits to its key before seeing the Mac's, so an interceptor has a single one-in-a-million
/// chance of matching the six-digit code. The person types the iPhone's code into the Mac, so it can't be waved through.
/// Later connections: fresh ephemeral keys are mixed with the stored pairing secret and both ends prove they hold it,
/// which gives mutual authentication and forward secrecy. The first message already proves knowledge of the secret, so
/// strangers learn nothing from the Mac, and no device name or identifier is ever sent unencrypted.
public enum HandshakeError: Error, Equatable, Sendable, LocalizedError {
    case unexpectedMessage, versionMismatch, badCommitment, notTrusted, pairingClosed, authenticationFailed, badKey, declined
    public var errorDescription: String? {
        switch self {
        case .unexpectedMessage, .badKey: "The other device sent something unexpected. Try connecting again."
        case .versionMismatch: "The apps are different versions. Update WristDeck on both devices."
        case .badCommitment, .authenticationFailed: "The connection couldn’t be verified. Forget the device on both sides, then pair again."
        case .notTrusted: "This Mac doesn’t recognise the device. Pair again."
        case .pairingClosed: "On the Mac, choose Devices, then Add Device, and try again."
        case .declined: "Pairing was cancelled."
        }
    }
}

public enum HandshakeMessage: Codable, Sendable {
    case pairRequest(version: Int, commitment: Data)
    case pairOffer(key: Data, nonce: Data)
    case pairReveal(key: Data, nonce: Data)
    /// `hint` lets the Mac find the right pairing without the iPhone naming itself to the network.
    case resumeRequest(version: Int, hint: Data, key: Data, nonce: Data)
    case resumeOffer(key: Data, nonce: Data, proof: Data)
    case resumeProof(Data)
    /// Unauthenticated, so it may only ever be used to word a message. Never act on it.
    case reject(String)
}
/// A device the Mac trusts, with the secret from pairing.
public struct PairedKey: Sendable { public var id: UUID, secret: Data; public init(id: UUID, secret: Data) { self.id = id; self.secret = secret } }

/// Encrypts one direction and decrypts the other. Counters make replayed, reordered or altered frames fail.
/// Frames are padded to fixed steps so their size doesn't give away what was typed or pressed.
public struct SecureChannel: Sendable {
    public enum ChannelError: Error, Equatable, Sendable { case invalid }
    private let sendKey: SymmetricKey, receiveKey: SymmetricKey
    private var sent: UInt64 = 0, received: UInt64 = 0
    static let padding = 256
    init(sendKey: SymmetricKey, receiveKey: SymmetricKey) { self.sendKey = sendKey; self.receiveKey = receiveKey }
    private static func nonce(_ n: UInt64) throws -> ChaChaPoly.Nonce { var b = n.bigEndian; return try ChaChaPoly.Nonce(data: Data(count: 4) + Data(bytes: &b, count: 8)) }
    public mutating func seal(_ p: Data) throws -> Data {
        var padded = FrameDecoder.encode(p); padded.append(Data(count: (Self.padding - padded.count % Self.padding) % Self.padding))
        let box = try ChaChaPoly.seal(padded, using: sendKey, nonce: Self.nonce(sent)); sent += 1
        return Data(box.ciphertext + box.tag)
    }
    public mutating func open(_ d: Data) throws -> Data {
        guard d.count >= 16 else { throw ChannelError.invalid }
        do {
            let p = try ChaChaPoly.open(.init(nonce: Self.nonce(received), ciphertext: d.dropLast(16), tag: d.suffix(16)), using: receiveKey)
            let n = p.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard p.count >= 4, n <= p.count - 4 else { throw ChannelError.invalid }
            received += 1; return Data(p.dropFirst(4).prefix(n))
        } catch { throw ChannelError.invalid }
    }
}

private typealias PrivateKey = Curve25519.KeyAgreement.PrivateKey
private func randomNonce() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
private func digest(_ parts: [Data]) -> Data {
    var h = SHA256(); for p in parts { h.update(data: FrameDecoder.encode(p)) }; return Data(h.finalize())
}
private func agree(_ k: PrivateKey, _ peer: Data) throws(HandshakeError) -> Data {
    do { return try k.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: peer)).withUnsafeBytes { Data($0) } } catch { throw .badKey }
}
private struct Schedule {
    let root: SymmetricKey, salt: Data
    init(shared: Data, psk: Data, transcript: Data) { root = SymmetricKey(data: shared + psk); salt = transcript }
    func key(_ label: String) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: root, salt: salt, info: Data(("wristdeck." + label).utf8), outputByteCount: 32) }
    func bytes(_ label: String) -> Data { key(label).withUnsafeBytes { Data($0) } }
    func channel(isClient: Bool) -> SecureChannel {
        let c = key("client"), s = key("server"); return SecureChannel(sendKey: isClient ? c : s, receiveKey: isClient ? s : c)
    }
    var code: String {
        let n = bytes("code").prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 1_000_000
        return String(format: "%06d", Int(n))
    }
    func proof(_ who: String) -> Data { Data(HMAC<SHA256>.authenticationCode(for: Data(who.utf8), using: key("proof." + who))) }
    func verify(_ p: Data, _ who: String) -> Bool { HMAC<SHA256>.isValidAuthenticationCode(p, authenticating: Data(who.utf8), using: key("proof." + who)) }
}

private func hint(_ secret: Data, _ key: Data, _ nonce: Data) -> (Data, (Data) -> Bool) {
    let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data("wristdeck.hint".utf8), outputByteCount: 32), m = digest([key, nonce])
    return (Data(HMAC<SHA256>.authenticationCode(for: m, using: k)), { HMAC<SHA256>.isValidAuthenticationCode($0, authenticating: m, using: k) })
}

public struct HandshakeResult: Sendable {
    public var channel: SecureChannel
    /// Present when pairing: compare the code, and store the secret only after both people confirm.
    public var code: String?, newSecret: Data?
    /// Known at once when resuming. When pairing, the peer introduces itself inside the encrypted channel.
    public var peerID: UUID?
}

public struct ClientHandshake: Sendable {
    let info: PeerInfo
    private let secret: Data?, hostID: UUID?
    private let privateKey = PrivateKey(), nonce = randomNonce()
    /// `secret` nil starts a new pairing.
    public init(info: PeerInfo, hostID: UUID?, secret: Data?) { self.info = info; self.hostID = hostID; self.secret = secret }
    private var pub: Data { privateKey.publicKey.rawRepresentation }
    public func start() -> HandshakeMessage {
        guard let secret else { return .pairRequest(version: LinkConstants.protocolVersion, commitment: digest([pub, nonce])) }
        return .resumeRequest(version: LinkConstants.protocolVersion, hint: hint(secret, pub, nonce).0, key: pub, nonce: nonce)
    }
    public func receive(_ m: HandshakeMessage) throws(HandshakeError) -> (reply: HandshakeMessage, result: HandshakeResult) {
        switch m {
        case .reject(let r): throw r == "pairing" ? .pairingClosed : r == "version" ? .versionMismatch : .notTrusted
        case .pairOffer(let key, let n) where secret == nil:
            let s = Schedule(shared: try agree(privateKey, key), psk: Data(), transcript: digest([Data("pair2".utf8), digest([pub, nonce]), pub, nonce, key, n]))
            return (.pairReveal(key: pub, nonce: nonce), HandshakeResult(channel: s.channel(isClient: true), code: s.code, newSecret: s.bytes("pairing"), peerID: nil))
        case .resumeOffer(let key, let n, let proof):
            guard let secret, let hostID else { throw .unexpectedMessage }
            let s = Schedule(shared: try agree(privateKey, key), psk: secret, transcript: digest([Data("resume2".utf8), pub, nonce, key, n, Data(info.id.uuidString.utf8), Data(hostID.uuidString.utf8)]))
            guard s.verify(proof, "server") else { throw .authenticationFailed }
            return (.resumeProof(s.proof("client")), HandshakeResult(channel: s.channel(isClient: true), code: nil, newSecret: nil, peerID: hostID))
        default: throw .unexpectedMessage
        }
    }
}

public struct ServerHandshake: Sendable {
    private enum State: Sendable { case waiting, pairing(commitment: Data), resuming(PairedKey, client: Data, clientNonce: Data), done }
    let info: PeerInfo
    private let privateKey = PrivateKey(), nonce = randomNonce()
    private var state = State.waiting
    public init(info: PeerInfo) { self.info = info }
    private var pub: Data { privateKey.publicKey.rawRepresentation }
    private func resumeSchedule(_ d: PairedKey, _ c: Data, _ cn: Data) throws(HandshakeError) -> Schedule {
        Schedule(shared: try agree(privateKey, c), psk: d.secret, transcript: digest([Data("resume2".utf8), c, cn, pub, nonce, Data(d.id.uuidString.utf8), Data(info.id.uuidString.utf8)]))
    }
    public mutating func receive(_ m: HandshakeMessage, pairingOpen: Bool, paired: () -> [PairedKey]) throws(HandshakeError) -> (reply: HandshakeMessage?, result: HandshakeResult?) {
        let was = state; state = .done // Any error leaves the handshake finished, so it can't be retried on this connection.
        switch (was, m) {
        case (.waiting, .pairRequest(let v, let commitment)):
            guard v == LinkConstants.protocolVersion else { throw .versionMismatch }
            guard pairingOpen else { throw .pairingClosed }
            state = .pairing(commitment: commitment)
            return (.pairOffer(key: pub, nonce: nonce), nil)
        case (.pairing(let commitment), .pairReveal(let key, let n)):
            guard digest([key, n]) == commitment else { throw .badCommitment }
            let s = Schedule(shared: try agree(privateKey, key), psk: Data(), transcript: digest([Data("pair2".utf8), commitment, key, n, pub, nonce]))
            return (nil, HandshakeResult(channel: s.channel(isClient: false), code: s.code, newSecret: s.bytes("pairing"), peerID: nil))
        case (.waiting, .resumeRequest(let v, let h, let key, let n)):
            guard v == LinkConstants.protocolVersion else { throw .versionMismatch }
            guard let d = paired().first(where: { hint($0.secret, key, n).1(h) }) else { throw .notTrusted }
            state = .resuming(d, client: key, clientNonce: n)
            return (.resumeOffer(key: pub, nonce: nonce, proof: try resumeSchedule(d, key, n).proof("server")), nil)
        case (.resuming(let d, let c, let cn), .resumeProof(let p)):
            let s = try resumeSchedule(d, c, cn)
            guard s.verify(p, "client") else { throw .authenticationFailed }
            return (nil, HandshakeResult(channel: s.channel(isClient: false), code: nil, newSecret: nil, peerID: d.id))
        default: throw .unexpectedMessage
        }
    }
}
