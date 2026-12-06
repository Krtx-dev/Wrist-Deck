import Foundation
import CryptoKit

/// HMAC-SHA256 request/response authentication with the per-device session key.
///
/// The canonical request string binds method, path, timestamp, nonce and the SHA-256 of the
/// body. The Mac rejects requests outside the allowed clock window and nonces it has already
/// seen, which prevents replay. Responses are signed over the request nonce so the Watch can
/// verify they came from the paired Mac.
enum RequestSigner {
    static let allowedClockSkew: TimeInterval = 90

    static func bodyHash(_ body: Data) -> String {
        SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
    }

    static func canonicalRequest(method: String, path: String, timestampMs: Int64, nonce: String, body: Data) -> Data {
        Data("\(method.uppercased())\n\(path)\n\(timestampMs)\n\(nonce)\n\(bodyHash(body))".utf8)
    }

    static func canonicalResponse(requestNonce: String, status: Int, body: Data) -> Data {
        Data("response\n\(requestNonce)\n\(status)\n\(bodyHash(body))".utf8)
    }

    static func sign(_ message: Data, key: Data) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key))).base64EncodedString()
    }

    static func verify(_ signature: String, message: Data, key: Data) -> Bool {
        guard let sig = Data(base64Encoded: signature) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(sig, authenticating: message, using: SymmetricKey(data: key))
    }

    static func makeNonce() -> String {
        PairingCrypto.randomBytes(16).base64EncodedString()
    }

    /// Headers for a signed request.
    static func headers(deviceID: String, method: String, path: String, body: Data, key: Data, now: Date) -> [String: String] {
        let ts = Int64((now.timeIntervalSince1970 * 1000).rounded())
        let nonce = makeNonce()
        let sig = sign(canonicalRequest(method: method, path: path, timestampMs: ts, nonce: nonce, body: body), key: key)
        return [
            WDHeader.protocolVersion: String(ProtocolVersion.current),
            WDHeader.device: deviceID,
            WDHeader.timestamp: String(ts),
            WDHeader.nonce: nonce,
            WDHeader.signature: sig,
            "Content-Type": "application/json",
        ]
    }
}
