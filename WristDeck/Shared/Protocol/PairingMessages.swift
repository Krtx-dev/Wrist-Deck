import Foundation
import CryptoKit

// MARK: - Wire messages

struct HealthResponse: Codable, Equatable, Sendable {
    var protocolVersion: Int
    var minimumProtocolVersion: Int
    var serverTime: Date
    var serverName: String
    var serverID: UUID
}

struct PairRequest: Codable, Equatable, Sendable {
    var protocolVersion: Int
    var deviceID: String
    var deviceName: String
    /// Curve25519 key-agreement public key (raw representation, base64).
    var clientPublicKey: String
    /// 16 random bytes, base64.
    var clientNonce: String
    /// HMAC proving knowledge of the pairing code (see `PairingCrypto.codeProof`).
    var codeProof: String
}

struct PairResponse: Codable, Equatable, Sendable {
    var pairingID: UUID
    var serverID: UUID
    var serverName: String
    var serverPublicKey: String
    var serverNonce: String
    var expiresAt: Date
}

struct PairStatusRequest: Codable, Equatable, Sendable {
    var pairingID: UUID
}

enum PairingState: String, Codable, Sendable {
    case pending, approved, rejected, expired
}

struct PairStatusResponse: Codable, Equatable, Sendable {
    var state: PairingState
    var serverName: String
}

struct HelloRequest: Codable, Equatable, Sendable {
    var sessionID: UUID
    var deviceName: String
    var appVersion: String
}

struct HelloResponse: Codable, Equatable, Sendable {
    var serverTime: Date
    var status: DeviceStatus
    var configuration: WatchConfiguration
}

struct EventBatch: Codable, Equatable, Sendable {
    var events: [InputEvent]
}

struct EventAck: Codable, Equatable, Sendable {
    var sequence: UInt64
    var outcome: EventOutcome
}

struct EventBatchResponse: Codable, Equatable, Sendable {
    var acks: [EventAck]
    var status: DeviceStatus
    var serverTime: Date
}

struct SelectProfileRequest: Codable, Equatable, Sendable {
    /// `nil` returns to automatic, app-based profile selection.
    var profileID: UUID?
}

struct EmptyBody: Codable, Equatable, Sendable {}

// MARK: - Cryptography shared by both sides

/// Pairing uses an ephemeral Curve25519 key agreement, bound to a short-lived pairing code
/// and confirmed by the user comparing a short authentication string (SAS) shown on both
/// devices. See Documentation/Security.md for the threat model and limitations.
enum PairingCrypto {
    static func randomBytes(_ count: Int) -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &g) })
    }

    private static func codeKey(_ code: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data("wristdeck-pair-code-v1:\(code)".utf8)))
    }

    private static func proofMessage(deviceID: String, clientPublicKey: String, clientNonce: String) -> Data {
        Data("\(deviceID)\n\(clientPublicKey)\n\(clientNonce)".utf8)
    }

    static func codeProof(code: String, deviceID: String, clientPublicKey: String, clientNonce: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: proofMessage(deviceID: deviceID, clientPublicKey: clientPublicKey, clientNonce: clientNonce),
                                                  using: codeKey(code))
        return Data(mac).base64EncodedString()
    }

    static func verifyCodeProof(_ proof: String, code: String, deviceID: String, clientPublicKey: String, clientNonce: String) -> Bool {
        guard let proofData = Data(base64Encoded: proof) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(proofData,
                                                      authenticating: proofMessage(deviceID: deviceID, clientPublicKey: clientPublicKey, clientNonce: clientNonce),
                                                      using: codeKey(code))
    }

    struct DerivedSecrets: Equatable {
        var sessionKey: Data
        /// Six digits shown on both devices for the user to compare, e.g. "482 913".
        var sas: String
    }

    static func derive(privateKey: Curve25519.KeyAgreement.PrivateKey, peerPublicKey: String,
                       clientNonce: String, serverNonce: String, code: String) throws -> DerivedSecrets {
        guard let peerData = Data(base64Encoded: peerPublicKey),
              let clientNonceData = Data(base64Encoded: clientNonce),
              let serverNonceData = Data(base64Encoded: serverNonce) else {
            throw TransportError.badRequest
        }
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerData)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        let salt = clientNonceData + serverNonceData
        let sessionKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                                        sharedInfo: Data("wristdeck-session-v1:\(code)".utf8),
                                                        outputByteCount: 32)
        let sasKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                                    sharedInfo: Data("wristdeck-sas-v1".utf8),
                                                    outputByteCount: 4)
        let sasValue = sasKey.withUnsafeBytes { raw -> UInt32 in
            raw.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        } % 1_000_000
        let digits = String(format: "%06u", sasValue)
        let sas = "\(digits.prefix(3)) \(digits.suffix(3))"
        return DerivedSecrets(sessionKey: sessionKey.withUnsafeBytes { Data($0) }, sas: sas)
    }
}
