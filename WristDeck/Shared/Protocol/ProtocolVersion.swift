import Foundation

/// Versioning for the Watch ⇄ Mac JSON protocol.
///
/// Every request carries `X-WD-Protocol`. The Mac rejects requests whose version
/// falls outside `minimumSupported...current` with `TransportError.protocolMismatch`.
enum ProtocolVersion {
    static let current = 1
    static let minimumSupported = 1
    static let apiPrefix = "/v1"
    static let defaultPort: UInt16 = 47_621

    static func isSupported(_ version: Int) -> Bool {
        (minimumSupported...current).contains(version)
    }
}

/// HTTP header names used by the protocol.
enum WDHeader {
    static let protocolVersion = "X-WD-Protocol"
    static let device = "X-WD-Device"
    static let timestamp = "X-WD-Time"
    static let nonce = "X-WD-Nonce"
    static let signature = "X-WD-Signature"
    static let responseSignature = "X-WD-Response-Signature"
}

/// Endpoint paths. All are POST except `health`.
enum WDEndpoint {
    static let health = "/v1/health"            // GET, unauthenticated, no sensitive data
    static let pairRequest = "/v1/pair/request" // POST, proves knowledge of pairing code
    static let pairStatus = "/v1/pair/status"   // POST, signed with the candidate session key
    static let hello = "/v1/session/hello"      // POST, authenticated
    static let events = "/v1/events"            // POST, authenticated
    static let profile = "/v1/profile"          // POST, authenticated (returns Watch configuration)
    static let selectProfile = "/v1/profile/select" // POST, authenticated
    static let status = "/v1/status"            // POST, authenticated
    static let disconnect = "/v1/session/disconnect" // POST, authenticated
    static let unpair = "/v1/unpair"            // POST, authenticated
}
