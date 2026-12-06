import Foundation
import Network

/// Local HTTP/1.1 listener (Network framework) that serves the Watch API.
///
/// - Accepts plain TCP on the local network only (non-local peers receive 403).
/// - Bounded request sizes, connection count and idle timeouts.
/// - Uses keep-alive so `URLSession` on the Watch can reuse the connection between events.
final class WatchHTTPServer: @unchecked Sendable {
    enum State: Equatable {
        case stopped
        case starting
        case listening(port: UInt16)
        case failed(String)
    }

    private let handler: APIHandler
    private let queue = DispatchQueue(label: "com.wristdeck.http", qos: .userInteractive)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: HTTPConnection] = [:]
    private let lock = NSLock()
    private let preferredPort: UInt16
    private var portAttempt: UInt16 = 0
    static let maxConnections = 16
    var onStateChange: (@Sendable (State) -> Void)?

    private(set) var state: State = .stopped {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    init(handler: APIHandler, preferredPort: UInt16 = ProtocolVersion.defaultPort) {
        self.handler = handler
        self.preferredPort = preferredPort
    }

    func start() {
        queue.async { self.startListener() }
    }

    private func startListener() {
        listener?.cancel()
        let port = preferredPort &+ portAttempt
        state = .starting
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.includePeerToPeer = false
            if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
                tcp.noDelay = true
                tcp.enableKeepalive = true
                tcp.connectionTimeout = 5
            }
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { state = .failed("Invalid port"); return }
            let l = try NWListener(using: params, on: nwPort)
            l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            l.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                switch st {
                case .ready:
                    self.state = .listening(port: l.port?.rawValue ?? port)
                case .failed(let err):
                    l.cancel()
                    if case .posix(let code) = err, code == .EADDRINUSE, self.portAttempt < 10 {
                        self.portAttempt += 1
                        self.queue.async { self.startListener() }
                    } else {
                        self.state = .failed(err.localizedDescription)
                    }
                case .cancelled:
                    if case .listening = self.state { self.state = .stopped }
                default:
                    break
                }
            }
            listener = l
            l.start(queue: queue)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.lock.lock()
            let all = self.connections.values
            self.connections.removeAll()
            self.lock.unlock()
            all.forEach { $0.close() }
            self.state = .stopped
        }
    }

    private func accept(_ nw: NWConnection) {
        lock.lock()
        let count = connections.count
        lock.unlock()
        guard count < Self.maxConnections else { nw.cancel(); return }
        let c = HTTPConnection(connection: nw, queue: queue, handler: handler) { [weak self] conn in
            guard let self else { return }
            self.lock.lock()
            self.connections[ObjectIdentifier(conn)] = nil
            self.lock.unlock()
        }
        lock.lock()
        connections[ObjectIdentifier(c)] = c
        lock.unlock()
        c.start()
    }

    var activeConnectionCount: Int {
        lock.lock(); defer { lock.unlock() }
        return connections.count
    }
}

/// One TCP connection; parses pipelined HTTP requests sequentially.
private final class HTTPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let handler: APIHandler
    private let onClose: (HTTPConnection) -> Void
    private var buffer = Data()
    private var closed = false
    private var idleTimer: DispatchWorkItem?
    private var remoteHost: String?
    static let idleTimeout: TimeInterval = 30

    init(connection: NWConnection, queue: DispatchQueue, handler: APIHandler, onClose: @escaping (HTTPConnection) -> Void) {
        self.connection = connection
        self.queue = queue
        self.handler = handler
        self.onClose = onClose
        if case .hostPort(let host, _) = connection.endpoint {
            switch host {
            case .ipv4(let a): remoteHost = "\(a)"
            case .ipv6(let a): remoteHost = "\(a)"
            case .name(let n, _): remoteHost = n
            @unknown default: remoteHost = nil
            }
        }
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        connection.start(queue: queue)
        resetIdleTimer()
        receive()
    }

    private func resetIdleTimer() {
        idleTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.close() }
        idleTimer = item
        queue.asyncAfter(deadline: .now() + Self.idleTimeout, execute: item)
    }

    private func receive() {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.resetIdleTimer()
                self.processBuffer()
            } else if isComplete || error != nil {
                self.close()
            } else {
                self.receive()
            }
        }
    }

    private func processBuffer() {
        let (result, request) = HTTPParser.parse(buffer, remoteAddress: remoteHost)
        switch result {
        case .incomplete:
            receive()
        case .invalid(let e):
            send(.error(e), keepAlive: false)
        case .complete(let consumed):
            buffer.removeFirst(consumed)
            guard let request else { close(); return }
            let keepAlive = request.keepAlive
            let handler = self.handler
            Task {
                let response = await handler.handle(request)
                self.queue.async {
                    self.send(response, keepAlive: keepAlive)
                }
            }
        }
    }

    private func send(_ response: HTTPResponse, keepAlive: Bool) {
        guard !closed else { return }
        connection.send(content: response.serialized(keepAlive: keepAlive), completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil || !keepAlive {
                self.close()
            } else if !self.buffer.isEmpty {
                self.processBuffer()
            } else {
                self.receive()
            }
        })
    }

    func close() {
        guard !closed else { return }
        closed = true
        idleTimer?.cancel()
        connection.cancel()
        onClose(self)
    }
}
