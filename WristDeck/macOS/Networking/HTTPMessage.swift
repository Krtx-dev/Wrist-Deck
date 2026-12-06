import Foundation

struct HTTPRequest: Sendable {
    var method: String
    var path: String
    var headers: [String: String] // lower-cased names
    var body: Data
    var remoteAddress: String?

    func header(_ name: String) -> String? { headers[name.lowercased()] }

    var keepAlive: Bool {
        (header("connection")?.lowercased() ?? "keep-alive") != "close"
    }

    init(method: String, path: String, headers: [String: String] = [:], body: Data = Data(), remoteAddress: String? = nil) {
        self.method = method
        self.path = path
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        self.body = body
        self.remoteAddress = remoteAddress
    }
}

struct HTTPResponse: Sendable {
    var status: Int
    var headers: [String: String]
    var body: Data

    init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    static func json<T: Encodable>(_ value: T, status: Int = 200) -> HTTPResponse {
        let body = (try? WireCoding.encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: body)
    }

    static func error(_ e: TransportError) -> HTTPResponse {
        let status = e.httpStatus == 0 ? 500 : e.httpStatus
        return json(ErrorResponse(error: e, message: e.userMessage), status: status)
    }

    static func reasonPhrase(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 202: return "Accepted"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 410: return "Gone"
        case 413: return "Payload Too Large"
        case 423: return "Locked"
        case 429: return "Too Many Requests"
        default: return status >= 500 ? "Internal Server Error" : "Status"
        }
    }

    func serialized(keepAlive: Bool) -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reasonPhrase(status))\r\n"
        var h = headers
        h["Content-Length"] = String(body.count)
        h["Connection"] = keepAlive ? "keep-alive" : "close"
        h["Cache-Control"] = "no-store"
        for (k, v) in h.sorted(by: { $0.key < $1.key }) { head += "\(k): \(v)\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }
}

/// Minimal, strict HTTP/1.1 request parser for the local controller server.
/// Supports Content-Length bodies only (no chunked encoding), bounded sizes.
enum HTTPParser {
    static let maxHeaderBytes = 8 * 1024
    static let maxBodyBytes = 128 * 1024

    enum Result: Equatable {
        case incomplete
        case complete(consumed: Int)
        case invalid(TransportError)
    }

    static func parse(_ buffer: Data, remoteAddress: String? = nil) -> (Result, HTTPRequest?) {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = buffer.range(of: separator) else {
            return (buffer.count > maxHeaderBytes ? .invalid(.payloadTooLarge) : .incomplete, nil)
        }
        let headerData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
        guard headerData.count <= maxHeaderBytes, let headerText = String(data: headerData, encoding: .utf8) else {
            return (.invalid(.badRequest), nil)
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return (.invalid(.badRequest), nil) }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return (.invalid(.badRequest), nil) }
        let method = String(parts[0]).uppercased()
        var path = String(parts[1])
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        guard path.hasPrefix("/"), ["GET", "POST"].contains(method) else { return (.invalid(.badRequest), nil) }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return (.invalid(.badRequest), nil) }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        if let te = headers["transfer-encoding"], te.lowercased() != "identity" { return (.invalid(.badRequest), nil) }
        let length: Int
        if let cl = headers["content-length"] {
            guard let n = Int(cl), n >= 0 else { return (.invalid(.badRequest), nil) }
            length = n
        } else {
            length = 0
        }
        guard length <= maxBodyBytes else { return (.invalid(.payloadTooLarge), nil) }
        let bodyStart = range.upperBound
        let available = buffer.endIndex - bodyStart
        guard available >= length else { return (.incomplete, nil) }
        let body = buffer.subdata(in: bodyStart..<(bodyStart + length))
        var req = HTTPRequest(method: method, path: path, body: body, remoteAddress: remoteAddress)
        req.headers = headers
        return (.complete(consumed: (bodyStart - buffer.startIndex) + length), req)
    }
}
