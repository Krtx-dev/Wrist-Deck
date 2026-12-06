import Foundation

/// Errors that cross the Watch ⇄ Mac boundary. Encoded in error responses as `ErrorResponse`.
enum TransportError: String, Error, Codable, Equatable, Sendable {
    case badRequest
    case protocolMismatch
    case unauthenticated
    case invalidSignature
    case clockSkew
    case replayDetected
    case pairingCodeInvalid
    case pairingCodeExpired
    case pairingLocked
    case pairingRejected
    case pairingNotFound
    case pairingPending
    case notPaired
    case payloadTooLarge
    case rateLimited
    case serverPaused
    case notFound
    case forbiddenAddress
    case internalError
    // Client-only conditions
    case timeout
    case unreachable
    case invalidResponse
    case responseSignatureInvalid

    var httpStatus: Int {
        switch self {
        case .badRequest, .protocolMismatch: return 400
        case .unauthenticated, .invalidSignature, .clockSkew, .replayDetected, .notPaired: return 401
        case .pairingCodeInvalid, .pairingRejected, .forbiddenAddress: return 403
        case .pairingNotFound, .notFound: return 404
        case .pairingCodeExpired: return 410
        case .pairingPending: return 202
        case .payloadTooLarge: return 413
        case .pairingLocked, .rateLimited: return 429
        case .serverPaused: return 423
        case .internalError: return 500
        case .timeout, .unreachable, .invalidResponse, .responseSignatureInvalid: return 0
        }
    }

    /// Errors after which the client must stop sending commands and re-pair.
    var requiresRepair: Bool {
        switch self {
        case .unauthenticated, .invalidSignature, .notPaired, .pairingRejected: return true
        default: return false
        }
    }

    /// Errors that are transient and may be retried with backoff.
    var isTransient: Bool {
        switch self {
        case .timeout, .unreachable, .internalError, .rateLimited, .invalidResponse: return true
        default: return false
        }
    }

    var userMessage: String {
        switch self {
        case .badRequest: return "The Mac could not understand the request."
        case .protocolMismatch: return "WristDeck versions on the Watch and Mac are incompatible. Update both apps."
        case .unauthenticated, .notPaired: return "This Watch is not paired with the Mac. Pair again."
        case .invalidSignature: return "Authentication failed. Pair again."
        case .clockSkew: return "The Watch and Mac clocks differ too much."
        case .replayDetected: return "A duplicate request was rejected."
        case .pairingCodeInvalid: return "The pairing code is incorrect."
        case .pairingCodeExpired: return "The pairing code expired. Generate a new one on the Mac."
        case .pairingLocked: return "Too many attempts. Generate a new pairing code on the Mac."
        case .pairingRejected: return "Pairing was declined on the Mac."
        case .pairingNotFound: return "The pairing request is no longer valid."
        case .pairingPending: return "Waiting for approval on the Mac."
        case .payloadTooLarge: return "The request was too large."
        case .rateLimited: return "Too many requests. Slowing down."
        case .serverPaused: return "WristDeck is paused on the Mac."
        case .notFound: return "Unknown endpoint."
        case .forbiddenAddress: return "The Mac only accepts connections from the local network."
        case .internalError: return "The Mac encountered an error."
        case .timeout: return "The Mac did not respond in time."
        case .unreachable: return "Cannot reach the Mac. Check that both are on the same network."
        case .invalidResponse: return "The Mac sent an unexpected response."
        case .responseSignatureInvalid: return "The Mac's response could not be verified."
        }
    }
}

struct ErrorResponse: Codable, Equatable, Sendable {
    var error: TransportError
    var message: String
}
