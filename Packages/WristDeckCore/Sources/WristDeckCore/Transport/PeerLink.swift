import Foundation
#if canImport(Network) && !os(watchOS)
import Network

public enum LinkEndReason: Equatable, Sendable {
    case requested, remoteClosed, timedOut, handshake(HandshakeError), network(String)
    public var message: String {
        switch self {
        case .requested: "Disconnected"
        case .remoteClosed: "The other device closed the connection."
        case .timedOut: "The other device stopped responding."
        case .handshake(let e): e.errorDescription ?? "Couldn’t connect."
        case .network(let s): s
        }
    }
}
public enum LinkEvent: Sendable {
    /// The person types the iPhone's code into the Mac, then both sides call `confirmPairing`.
    case pairingCode(String, peer: PeerInfo)
    /// The other side accepted the code.
    case peerConfirmed
    case ready(peerID: UUID, peer: PeerInfo?, newSecret: Data?)
    case message(LinkMessage)
    case latency(TimeInterval)
    case ended(LinkEndReason)
}

/// One authenticated, encrypted connection. All state is confined to `queue`; events are delivered on it in order.
public final class PeerLink: @unchecked Sendable {
    public enum Role: Sendable {
        case client(ClientHandshake)
        case server(info: PeerInfo, pairingOpen: @Sendable () -> Bool, paired: @Sendable () -> [PairedKey])
    }
    private enum Frame: Codable { case hello(PeerInfo), confirm, decline, message(LinkMessage) }

    public let id = UUID()
    private let connection: NWConnection, queue: DispatchQueue
    private let onEvent: @Sendable (LinkEvent) -> Void
    private var client: ClientHandshake?, server: ServerHandshake?
    private let role: Role
    private var decoder = FrameDecoder(), channel: SecureChannel?, result: HandshakeResult?
    private var outbox = Outbox(), sending = false, open = false, ended = false
    private var peer: PeerInfo?, confirmedHere = false, confirmedThere = false
    private var heard = ProcessInfo.processInfo.systemUptime, timer: DispatchSourceTimer?, startedAt = ProcessInfo.processInfo.systemUptime

    public init(connection: NWConnection, role: Role, onEvent: @escaping @Sendable (LinkEvent) -> Void) {
        self.connection = connection; self.role = role; self.onEvent = onEvent
        queue = DispatchQueue(label: "wristdeck.link", qos: .userInteractive)
        decoder.limit = LinkConstants.maximumHandshakeFrame
        switch role { case .client(let c): client = c; case .server(let i, _, _): server = ServerHandshake(info: i) }
    }
    public static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true; tcp.connectionTimeout = 6; tcp.enableKeepalive = true; tcp.keepaliveIdle = 5
        let p = NWParameters(tls: nil, tcp: tcp); p.includePeerToPeer = true; p.serviceClass = .interactiveVideo
        return p
    }

    public func start() {
        connection.stateUpdateHandler = { [weak self] s in
            guard let self else { return }
            switch s {
            case .ready: self.heard = self.now; if let c = self.client { self.sendHandshake(c.start()) }; self.receive()
            case .failed(let e): self.finish(.network(plainMessage(e)))
            case .waiting(let e): if self.now - self.startedAt > 5 { self.finish(.network(plainMessage(e))) }
            case .cancelled: self.finish(.requested)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.async { [weak self] in
            guard let self else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + LinkConstants.heartbeat, repeating: LinkConstants.heartbeat, leeway: .milliseconds(20))
            t.setEventHandler { [weak self] in self?.beat() }
            t.resume(); self.timer = t
        }
    }
    public func send(_ m: LinkMessage) { queue.async { [self] in guard self.open else { return }; self.outbox.push(m); self.flush() } }
    public func confirmPairing(_ accepted: Bool) {
        queue.async { [self] in
            guard self.result?.code != nil, self.peer != nil, !self.open else { return }
            if accepted { self.confirmedHere = true; self.write(.confirm); self.openIfConfirmed() }
            else { self.write(.decline) { [weak self] in self?.finish(.handshake(.declined)) } }
        }
    }
    public func close() {
        queue.async { [self] in if self.open { self.write(.message(.goodbye)) { [weak self] in self?.finish(.requested) } } else { self.finish(.requested) } }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private func beat() {
        // People need time to compare codes, so pairing gets a longer limit than an open link.
        // Before that the clock runs from the start, so a stranger can't hold a connection open by trickling bytes.
        let late = open ? now - heard > LinkConstants.timeout : now - startedAt > (peer != nil ? LinkConstants.pairingWindow : LinkConstants.handshakeTimeout)
        if late { finish(.timedOut); return }
        if open { outbox.push(.ping(now)); flush() }
    }
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, !self.ended else { return }
            if let data, !data.isEmpty {
                self.heard = self.now
                do { for f in try self.decoder.append(data) { try self.handle(f); if self.ended { return } } }
                catch let e as HandshakeError { self.reject(e); return }
                catch { self.finish(.handshake(.authenticationFailed)); return }
            }
            if let error { self.finish(.network(plainMessage(error))) } else if done { self.finish(.remoteClosed) } else { self.receive() }
        }
    }
    private func handle(_ data: Data) throws {
        if channel == nil { return try handshake(JSONDecoder().decode(HandshakeMessage.self, from: data)) }
        switch try JSONDecoder().decode(Frame.self, from: channel!.open(data)) {
        case .hello(let p):
            guard let code = result?.code, peer == nil else { throw HandshakeError.unexpectedMessage }
            peer = p.sanitized; result?.peerID = p.id; onEvent(.pairingCode(code, peer: p.sanitized))
        case .confirm:
            guard result?.code != nil, peer != nil else { throw HandshakeError.unexpectedMessage }
            confirmedThere = true; onEvent(.peerConfirmed); openIfConfirmed()
        case .decline: finish(.handshake(.declined))
        case .message(let m):
            guard open else { throw HandshakeError.unexpectedMessage }
            switch m {
            case .ping(let t): outbox.push(.pong(t)); flush()
            case .pong(let t): onEvent(.latency(max(0, now - t)))
            case .goodbye: finish(.remoteClosed)
            default: onEvent(.message(m))
            }
        }
    }
    private func handshake(_ m: HandshakeMessage) throws {
        if let c = client { let r = try c.receive(m); sendHandshake(r.reply); adopt(r.result) }
        else if case .server(_, let pairing, let paired) = role {
            let r = try server!.receive(m, pairingOpen: pairing(), paired: paired)
            if let reply = r.reply { sendHandshake(reply) }
            if let x = r.result { adopt(x) }
        }
    }
    private func adopt(_ r: HandshakeResult) {
        result = r; channel = r.channel
        if r.code != nil { write(.hello((client?.info ?? server!.info))) } else { opened() }
    }
    private func openIfConfirmed() { if confirmedHere, confirmedThere { opened() } }
    private func opened() {
        guard !open, let r = result, let id = r.peerID else { return }
        open = true; heard = now; decoder.limit = LinkConstants.maximumFrame
        onEvent(.ready(peerID: id, peer: peer, newSecret: r.newSecret)); flush()
    }
    private func reject(_ e: HandshakeError) {
        guard client == nil, channel == nil else { finish(.handshake(e)); return }
        let why = switch e { case .pairingClosed: "pairing"; case .versionMismatch: "version"; default: "trust" }
        guard let d = try? JSONEncoder().encode(HandshakeMessage.reject(why)) else { finish(.handshake(e)); return }
        connection.send(content: FrameDecoder.encode(d), completion: .contentProcessed { [weak self] _ in self?.finish(.handshake(e)) })
    }
    private func sendHandshake(_ m: HandshakeMessage) {
        guard let d = try? JSONEncoder().encode(m) else { return }
        connection.send(content: FrameDecoder.encode(d), completion: .contentProcessed { [weak self] e in if let e { self?.finish(.network(plainMessage(e))) } })
    }
    private func write(_ f: Frame, then: (@Sendable () -> Void)? = nil) {
        guard !ended, channel != nil, let d = try? JSONEncoder().encode(f), let s = try? channel!.seal(d) else { then?(); return }
        connection.send(content: FrameDecoder.encode(s), completion: .contentProcessed { [weak self] e in
            guard let self else { return }
            then?()
            if let e { self.finish(.network(plainMessage(e))); return }
            if case .message = f, then == nil { self.sending = false; self.flush() }
        })
    }
    /// One frame in flight at a time; anything newer merges in the outbox meanwhile.
    private func flush() {
        guard open, !sending, !ended, let m = outbox.pop() else { return }
        sending = true; write(.message(m))
    }
    private func finish(_ r: LinkEndReason) {
        guard !ended else { return }
        ended = true; open = false; timer?.cancel(); timer = nil; connection.cancel(); onEvent(.ended(r))
    }
}

/// Advertises the Mac over Bonjour and hands over incoming connections.
public final class LinkListener: @unchecked Sendable {
    public enum State: Equatable, Sendable { case stopped, ready(port: UInt16), failed(String) }
    private let queue = DispatchQueue(label: "wristdeck.listener")
    private var listener: NWListener?
    private let onState: @Sendable (State) -> Void, onConnection: @Sendable (NWConnection) -> Void
    public init(onState: @escaping @Sendable (State) -> Void, onConnection: @escaping @Sendable (NWConnection) -> Void) { self.onState = onState; self.onConnection = onConnection }
    /// `serviceName` carries the Mac's id in a TXT record so companions can find a paired Mac after a rename.
    public func start(serviceName: String?, hostID: UUID) {
        queue.async { [self] in
            self.listener?.cancel()
            do {
                let l = try NWListener(using: PeerLink.parameters())
                if let serviceName { l.service = .init(name: serviceName, type: LinkConstants.serviceType, txtRecord: NWTXTRecord(["id": hostID.uuidString, "v": "\(LinkConstants.protocolVersion)"])) }
                l.newConnectionLimit = 8
                l.stateUpdateHandler = { [weak self, weak l] s in
                    switch s {
                    case .ready: self?.onState(.ready(port: l?.port?.rawValue ?? 0))
                    case .failed(let e): self?.onState(.failed(e.localizedDescription))
                    case .waiting(let e): self?.onState(.failed(e.localizedDescription))
                    default: break
                    }
                }
                l.newConnectionHandler = { [weak self, weak l] c in l?.newConnectionLimit = 8; self?.onConnection(c) }
                l.start(queue: self.queue); self.listener = l
            } catch { self.onState(.failed(error.localizedDescription)) }
        }
    }
    public func stop() { queue.async { [self] in self.listener?.cancel(); self.listener = nil; self.onState(.stopped) } }
}

public struct DiscoveredMac: Identifiable, Hashable, Sendable {
    public var id: UUID, name: String, endpoint: NWEndpoint
}
public final class LinkBrowser: @unchecked Sendable {
    public enum State: Equatable, Sendable { case searching, blocked, failed(String) }
    private let queue = DispatchQueue(label: "wristdeck.browser")
    private var browser: NWBrowser?
    private let onResults: @Sendable ([DiscoveredMac]) -> Void, onState: @Sendable (State) -> Void
    public init(onState: @escaping @Sendable (State) -> Void, onResults: @escaping @Sendable ([DiscoveredMac]) -> Void) { self.onState = onState; self.onResults = onResults }
    public func start() {
        queue.async { [self] in
            self.browser?.cancel()
            let p = NWParameters(); p.includePeerToPeer = true
            let b = NWBrowser(for: .bonjourWithTXTRecord(type: LinkConstants.serviceType, domain: nil), using: p)
            b.stateUpdateHandler = { [weak self] s in
                switch s {
                case .ready: self?.onState(.searching)
                // A denied Local Network permission surfaces as a DNS policy error.
                case .waiting(.dns(let e)) where e == -65570: self?.onState(.blocked)
                case .waiting(let e), .failed(let e): self?.onState(.failed(e.localizedDescription))
                default: break
                }
            }
            b.browseResultsChangedHandler = { [weak self] r, _ in
                self?.onResults(r.compactMap { x in
                    guard case .bonjour(let t) = x.metadata, let s = t["id"], let id = UUID(uuidString: s), case .service(let name, _, _, _) = x.endpoint else { return nil }
                    return DiscoveredMac(id: id, name: name, endpoint: x.endpoint)
                }.sorted { $0.name < $1.name })
            }
            b.start(queue: self.queue); self.browser = b
        }
    }
    public func stop() { queue.async { [self] in self.browser?.cancel(); self.browser = nil } }
}

/// Retry delays after an unexpected disconnect: quick at first, then every five seconds.
public struct ReconnectPolicy: Sendable {
    public private(set) var attempt = 0
    public init() {}
    public mutating func next() -> TimeInterval { defer { attempt += 1 }; return min(5, 0.4 * pow(1.8, Double(attempt))) }
    public mutating func succeeded() { attempt = 0 }
}

/// Turns a system network error into words a person can act on.
func plainMessage(_ e: NWError) -> String {
    switch e {
    case .posix(.ECONNRESET), .posix(.ENOTCONN), .posix(.EPIPE), .posix(.ECONNABORTED), .posix(.ECANCELED): "The other device closed the connection."
    case .posix(.ECONNREFUSED): "WristDeck isn’t accepting connections there."
    case .posix(.ETIMEDOUT), .posix(.EHOSTDOWN): "The other device stopped responding."
    case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH): "There’s no network path to the other device."
    case .dns(let c) where c == -65570: "Local Network access is off."
    default: e.localizedDescription
    }
}
#endif
