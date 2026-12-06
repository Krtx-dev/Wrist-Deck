import Foundation

/// The Mac-side operations the API exposes to authenticated Watches.
protocol ControllerBackend: AnyObject, Sendable {
    func currentStatus() async -> DeviceStatus
    func watchConfiguration() async -> WatchConfiguration
    func selectProfile(_ id: UUID?) async -> WatchConfiguration
    func handleEvents(_ events: [InputEvent], from device: PairedDevice) async -> [EventAck]
    func sessionStarted(device: PairedDevice, sessionID: UUID) async
    func sessionEnded(device: PairedDevice) async
    func deviceUnpaired(device: PairedDevice) async
    func transportEvent(_ message: String, isError: Bool) async
    func noteActivity(deviceID: String) async
}

enum LocalAddressPolicy {
    /// Accepts loopback, RFC 1918 private, link-local, CGNAT-free shared ranges and IPv6 ULA/link-local.
    static func isLocal(_ host: String) -> Bool {
        var h = host.lowercased()
        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) } // strip IPv6 zone
        if h.hasPrefix("::ffff:") { h = String(h.dropFirst(7)) }
        if h == "::1" || h == "localhost" { return true }
        let octets = h.split(separator: ".").compactMap { UInt8($0) }
        if octets.count == 4 {
            switch (octets[0], octets[1]) {
            case (127, _), (10, _), (192, 168), (169, 254): return true
            case (172, let b) where (16...31).contains(b): return true
            default: return false
            }
        }
        if h.contains(":") {
            return h.hasPrefix("fe8") || h.hasPrefix("fe9") || h.hasPrefix("fea") || h.hasPrefix("feb")
                || h.hasPrefix("fc") || h.hasPrefix("fd")
        }
        return false
    }
}

/// Routes HTTP requests to pairing and controller operations. Pure request → response,
/// independent of sockets, so it is fully unit-testable.
actor APIHandler {
    let pairing: PairingManager
    private weak var backend: ControllerBackend?
    private let clock: WDClock
    private let serverName: @Sendable () -> String
    var enforceLocalAddresses = true
    private var rateWindow: [String: (start: Date, count: Int)] = [:]
    static let maxRequestsPerSecond = 80

    init(pairing: PairingManager, backend: ControllerBackend?, clock: WDClock = SystemClock(), serverName: @escaping @Sendable () -> String) {
        self.pairing = pairing
        self.backend = backend
        self.clock = clock
        self.serverName = serverName
    }

    func setBackend(_ backend: ControllerBackend?) { self.backend = backend }
    func setEnforceLocalAddresses(_ value: Bool) { enforceLocalAddresses = value }

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        if enforceLocalAddresses, let addr = request.remoteAddress, !LocalAddressPolicy.isLocal(addr) {
            await backend?.transportEvent("Rejected connection from non-local address \(addr)", isError: true)
            return .error(.forbiddenAddress)
        }
        switch (request.method, request.path) {
        case ("GET", WDEndpoint.health):
            return .json(HealthResponse(protocolVersion: ProtocolVersion.current, minimumProtocolVersion: ProtocolVersion.minimumSupported,
                                        serverTime: clock.now(), serverName: serverName(), serverID: pairing.serverID))
        case ("POST", WDEndpoint.pairRequest):
            return await handlePairRequest(request)
        case ("POST", WDEndpoint.pairStatus):
            do {
                let (resp, key) = try await pairing.handlePairStatus(request)
                return signed(.json(resp), request: request, key: key)
            } catch {
                return .error(error as? TransportError ?? .badRequest)
            }
        case ("POST", WDEndpoint.hello), ("POST", WDEndpoint.events), ("POST", WDEndpoint.profile),
             ("POST", WDEndpoint.selectProfile), ("POST", WDEndpoint.status), ("POST", WDEndpoint.disconnect),
             ("POST", WDEndpoint.unpair):
            return await handleAuthenticated(request)
        default:
            return .error(.notFound)
        }
    }

    private func handlePairRequest(_ request: HTTPRequest) async -> HTTPResponse {
        do {
            let req = try WireCoding.decode(PairRequest.self, from: request.body)
            let resp = try await pairing.handlePairRequest(req)
            await backend?.transportEvent("Pairing request from “\(req.deviceName)” — awaiting approval", isError: false)
            return .json(resp)
        } catch let e as TransportError {
            await backend?.transportEvent("Pairing request rejected: \(e.userMessage)", isError: true)
            return .error(e)
        } catch {
            return .error(.badRequest)
        }
    }

    private func checkRate(_ deviceID: String) -> Bool {
        let now = clock.now()
        var entry = rateWindow[deviceID] ?? (now, 0)
        if now.timeIntervalSince(entry.start) >= 1 { entry = (now, 0) }
        entry.count += 1
        rateWindow[deviceID] = entry
        return entry.count <= Self.maxRequestsPerSecond
    }

    private func handleAuthenticated(_ request: HTTPRequest) async -> HTTPResponse {
        let device: PairedDevice
        let key: Data
        do {
            (device, key) = try await pairing.authenticate(request)
        } catch {
            let e = error as? TransportError ?? .unauthenticated
            await backend?.transportEvent("Authentication failed: \(e.userMessage)", isError: true)
            return .error(e)
        }
        guard checkRate(device.id) else { return signed(.error(.rateLimited), request: request, key: key) }
        guard let backend else { return signed(.error(.internalError), request: request, key: key) }
        await backend.noteActivity(deviceID: device.id)

        do {
            switch request.path {
            case WDEndpoint.hello:
                let hello = try WireCoding.decode(HelloRequest.self, from: request.body)
                await backend.sessionStarted(device: device, sessionID: hello.sessionID)
                let resp = HelloResponse(serverTime: clock.now(), status: await backend.currentStatus(),
                                         configuration: await backend.watchConfiguration())
                return signed(.json(resp), request: request, key: key)
            case WDEndpoint.events:
                let batch = try WireCoding.decode(EventBatch.self, from: request.body)
                guard batch.events.count <= 64 else { return signed(.error(.payloadTooLarge), request: request, key: key) }
                let acks = await backend.handleEvents(batch.events, from: device)
                let resp = EventBatchResponse(acks: acks, status: await backend.currentStatus(), serverTime: clock.now())
                return signed(.json(resp), request: request, key: key)
            case WDEndpoint.profile:
                return signed(.json(await backend.watchConfiguration()), request: request, key: key)
            case WDEndpoint.selectProfile:
                let sel = try WireCoding.decode(SelectProfileRequest.self, from: request.body)
                return signed(.json(await backend.selectProfile(sel.profileID)), request: request, key: key)
            case WDEndpoint.status:
                return signed(.json(await backend.currentStatus()), request: request, key: key)
            case WDEndpoint.disconnect:
                await backend.sessionEnded(device: device)
                return signed(.json(EmptyBody()), request: request, key: key)
            case WDEndpoint.unpair:
                await pairing.unpair(deviceID: device.id)
                await backend.deviceUnpaired(device: device)
                return signed(.json(EmptyBody()), request: request, key: key)
            default:
                return signed(.error(.notFound), request: request, key: key)
            }
        } catch {
            return signed(.error(.badRequest), request: request, key: key)
        }
    }

    private func signed(_ response: HTTPResponse, request: HTTPRequest, key: Data) -> HTTPResponse {
        guard let nonce = request.header(WDHeader.nonce) else { return response }
        var r = response
        r.headers[WDHeader.responseSignature] = RequestSigner.sign(
            RequestSigner.canonicalResponse(requestNonce: nonce, status: response.status, body: response.body), key: key)
        return r
    }
}
