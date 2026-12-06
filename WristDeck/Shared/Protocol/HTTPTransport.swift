import Foundation

struct TransportRequest: Sendable {
    var method: String
    var url: URL
    var headers: [String: String]
    var body: Data
    var timeout: TimeInterval
}

struct TransportResponse: Sendable {
    var status: Int
    var headers: [String: String]
    var body: Data

    func header(_ name: String) -> String? {
        let lower = name.lowercased()
        return headers.first { $0.key.lowercased() == lower }?.value
    }
}

/// Abstraction over the HTTP stack so the client can be tested without a network.
protocol HTTPTransport: Sendable {
    /// Throws `TransportError.timeout` or `.unreachable` on network failure.
    func send(_ request: TransportRequest) async throws -> TransportResponse
}

/// High-level `URLSession` transport — the networking API supported for ordinary watchOS apps.
/// The system decides whether traffic goes over Wi-Fi directly or via the paired iPhone.
final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 10
        config.httpMaximumConnectionsPerHost = 2
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config)
    }

    func send(_ request: TransportRequest) async throws -> TransportResponse {
        var r = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: request.timeout)
        r.httpMethod = request.method
        for (k, v) in request.headers { r.setValue(v, forHTTPHeaderField: k) }
        if request.method != "GET" { r.httpBody = request.body }
        do {
            let (data, response) = try await session.data(for: r)
            guard let http = response as? HTTPURLResponse else { throw TransportError.invalidResponse }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let k = k as? String, let v = v as? String { headers[k] = v }
            }
            return TransportResponse(status: http.statusCode, headers: headers, body: data)
        } catch let e as URLError {
            switch e.code {
            case .timedOut: throw TransportError.timeout
            case .cancelled: throw CancellationError()
            default: throw TransportError.unreachable
            }
        }
    }

    func invalidate() { session.invalidateAndCancel() }
}
