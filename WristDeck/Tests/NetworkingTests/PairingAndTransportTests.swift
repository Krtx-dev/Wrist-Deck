import Testing
import Foundation
import CryptoKit

@Suite("Pairing and authentication")
struct PairingTests {
    @Test("Full pairing flow establishes an authenticated session")
    func fullPairing() async throws {
        let s = TestStack.make()
        try await s.pair()
        #expect(await s.client.state == .connected)
        #expect(s.store.load() != nil)
        #expect(await s.pairing.snapshot().devices.map(\.id) == ["watch-1"])
        #expect(await s.pairing.code == nil) // single use
    }

    @Test("Both sides derive the same short authentication string")
    func sasMatches() async throws {
        let s = TestStack.make()
        let code = await s.pairing.generateCode().code
        let watchSAS = try await s.client.startPairing(host: "10.0.0.2", port: 1, code: code)
        let macSAS = await s.pairing.snapshot().pending.first?.sas
        #expect(watchSAS == macSAS)
        #expect(watchSAS.count == 7)
    }

    @Test("A wrong pairing code is rejected and attempts are limited")
    func wrongCode() async throws {
        let s = TestStack.make()
        let code = await s.pairing.generateCode().code
        let wrong = code == "000000" ? "111111" : "000000"
        for attempt in 1...PairingManager.maxFailedAttempts {
            do {
                _ = try await s.client.startPairing(host: "10.0.0.2", port: 1, code: wrong)
                Issue.record("wrong code accepted")
            } catch let e as TransportError {
                #expect(e == (attempt < PairingManager.maxFailedAttempts ? .pairingCodeInvalid : .pairingLocked))
            }
        }
        // The code is now invalidated, even the correct one fails.
        await #expect(throws: TransportError.pairingCodeExpired) {
            _ = try await s.client.startPairing(host: "10.0.0.2", port: 1, code: code)
        }
        #expect(await s.client.state == .unpaired)
    }

    @Test("Expired pairing codes are rejected")
    func expiredCode() async throws {
        let s = TestStack.make()
        let code = await s.pairing.generateCode().code
        s.clock.advance(PairingManager.codeLifetime + 1)
        await #expect(throws: TransportError.pairingCodeExpired) {
            _ = try await s.client.startPairing(host: "10.0.0.2", port: 1, code: code)
        }
    }

    @Test("Pairing declined on the Mac leaves the Watch unpaired")
    func rejected() async throws {
        let s = TestStack.make()
        let code = await s.pairing.generateCode().code
        _ = try await s.client.startPairing(host: "10.0.0.2", port: 1, code: code)
        let id = try #require(await s.pairing.snapshot().pending.first?.id)
        await s.pairing.reject(id)
        #expect(try await s.client.pollPairingApproval() == .rejected)
        #expect(await s.client.state == .unpaired)
        #expect(s.store.load() == nil)
        #expect(await s.pairing.snapshot().devices.isEmpty)
    }

    @Test("Polling before approval reports pending")
    func pending() async throws {
        let s = TestStack.make()
        let code = await s.pairing.generateCode().code
        _ = try await s.client.startPairing(host: "10.0.0.2", port: 1, code: code)
        #expect(try await s.client.pollPairingApproval() == .pending)
    }

    @Test("Unpaired devices cannot send authenticated requests")
    func notPaired() async throws {
        let s = TestStack.make()
        let creds = ServerCredentials(host: "10.0.0.2", port: 1, serverID: UUID(), serverName: "x", deviceID: "watch-1",
                                      sessionKey: PairingCrypto.randomBytes(32), pairedAt: Date())
        try s.store.save(creds)
        let client = ControllerClient(transport: s.transport, store: s.store, clock: s.clock, deviceID: "watch-1", deviceName: "W")
        await client.connect()
        #expect(await client.state == .authFailed(.notPaired))
        #expect(await client.send(.button(id: UUID())) == false)
        #expect(s.backend.events.isEmpty)
    }

    @Test("Requests signed with the wrong key are rejected and the client stops")
    func wrongKey() async throws {
        let s = TestStack.make()
        try await s.pair()
        var creds = try #require(s.store.load())
        creds.sessionKey = PairingCrypto.randomBytes(32)
        try s.store.save(creds)
        let client = ControllerClient(transport: s.transport, store: s.store, clock: s.clock, deviceID: "watch-1", deviceName: "W")
        await client.connect()
        #expect(await client.state == .authFailed(.invalidSignature))
        #expect(await client.send(.click(.left)) == false)
    }

    @Test("Replayed requests are rejected")
    func replay() async throws {
        let s = TestStack.make()
        try await s.pair()
        #expect(await s.client.send(.button(id: UUID())))
        let eventsRequest = try #require(s.transport.captured.last { $0.url.path == WDEndpoint.events })
        let replayed = await s.transport.replay(eventsRequest)
        #expect(replayed.status == 401)
        let err = try WireCoding.decode(ErrorResponse.self, from: replayed.body)
        #expect(err.error == .replayDetected)
        #expect(s.backend.events.count == 1)
    }

    @Test("Tampered bodies fail signature verification")
    func tampered() async throws {
        let s = TestStack.make()
        try await s.pair()
        s.transport.tamper = { req in
            if req.path == WDEndpoint.events { req.body = Data(String(decoding: req.body, as: UTF8.self).replacingOccurrences(of: "click", with: "clack").utf8) + Data(" ".utf8) }
        }
        #expect(await s.client.send(.click(.left)))
        #expect(await s.client.state == .authFailed(.invalidSignature))
        #expect(s.backend.events.isEmpty)
    }

    @Test("Requests outside the clock window are rejected")
    func clockSkew() async throws {
        let s = TestStack.make()
        try await s.pair()
        let creds = try #require(s.store.load())
        let body = try WireCoding.encode(EmptyBody())
        let headers = RequestSigner.headers(deviceID: creds.deviceID, method: "POST", path: WDEndpoint.status, body: body,
                                            key: creds.sessionKey, now: s.clock.now().addingTimeInterval(-600))
        let resp = await s.handler.handle(HTTPRequest(method: "POST", path: WDEndpoint.status, headers: headers, body: body))
        #expect(resp.status == 401)
        #expect(try WireCoding.decode(ErrorResponse.self, from: resp.body).error == .clockSkew)
    }

    @Test("Non-local network peers are refused")
    func nonLocal() async {
        let s = TestStack.make()
        let resp = await s.handler.handle(HTTPRequest(method: "GET", path: WDEndpoint.health, remoteAddress: "8.8.8.8"))
        #expect(resp.status == 403)
        #expect(LocalAddressPolicy.isLocal("192.168.0.4"))
        #expect(LocalAddressPolicy.isLocal("10.1.2.3"))
        #expect(LocalAddressPolicy.isLocal("172.20.0.1"))
        #expect(LocalAddressPolicy.isLocal("fe80::1%en0"))
        #expect(LocalAddressPolicy.isLocal("::ffff:192.168.1.1"))
        #expect(!LocalAddressPolicy.isLocal("172.32.0.1"))
        #expect(!LocalAddressPolicy.isLocal("2001:4860::8888"))
    }

    @Test("Unpairing from the Watch removes the device on the Mac")
    func unpair() async throws {
        let s = TestStack.make()
        try await s.pair()
        await s.client.unpair()
        #expect(await s.client.state == .unpaired)
        #expect(s.store.load() == nil)
        #expect(await s.pairing.snapshot().devices.isEmpty)
    }

    @Test("Responses are verified with the session key")
    func responseSignature() async throws {
        let s = TestStack.make()
        try await s.pair()
        s.transport.tamper = nil
        // Strip signatures from responses by wrapping the handler: simulate a spoofing server.
        let spoof = SpoofTransport(inner: s.transport)
        let client = ControllerClient(transport: spoof, store: s.store, clock: s.clock, deviceID: "watch-1", deviceName: "W")
        await client.connect()
        if case .reconnecting = await client.state {} else { Issue.record("expected reconnecting, got \(await client.state)") }
    }

    @Test("Pairing code proof and key derivation are bound to the code")
    func cryptoBinding() throws {
        let k = Curve25519.KeyAgreement.PrivateKey()
        let pub = k.publicKey.rawRepresentation.base64EncodedString()
        let proof = PairingCrypto.codeProof(code: "123456", deviceID: "d", clientPublicKey: pub, clientNonce: "bm9uY2U=")
        #expect(PairingCrypto.verifyCodeProof(proof, code: "123456", deviceID: "d", clientPublicKey: pub, clientNonce: "bm9uY2U="))
        #expect(!PairingCrypto.verifyCodeProof(proof, code: "123457", deviceID: "d", clientPublicKey: pub, clientNonce: "bm9uY2U="))
        #expect(!PairingCrypto.verifyCodeProof(proof, code: "123456", deviceID: "e", clientPublicKey: pub, clientNonce: "bm9uY2U="))
    }
}

/// Removes response signatures, as a spoofing intermediary would.
final class SpoofTransport: HTTPTransport, @unchecked Sendable {
    let inner: HTTPTransport
    init(inner: HTTPTransport) { self.inner = inner }
    func send(_ request: TransportRequest) async throws -> TransportResponse {
        var r = try await inner.send(request)
        r.headers = r.headers.filter { $0.key != WDHeader.responseSignature }
        return r
    }
}

@Suite("Event transport and reliability")
struct TransportTests {
    @Test("Events are delivered with increasing sequence numbers and acknowledged")
    func delivery() async throws {
        let s = TestStack.make()
        try await s.pair()
        let id = UUID()
        #expect(await s.client.send(.button(id: id)))
        #expect(await s.client.send(.click(.right)))
        let seqs = s.backend.events.map(\.sequence)
        #expect(seqs == seqs.sorted() && Set(seqs).count == seqs.count)
        #expect(s.backend.events.first?.payload == .button(id: id))
        #expect(s.updates.acks.count == 2)
    }

    @Test("Input is dropped, not queued, while disconnected")
    func dropsWhenDisconnected() async {
        let s = TestStack.make()
        #expect(await s.client.send(.crown(delta: 1, velocity: 0)) == false)
        #expect(s.backend.events.isEmpty)
    }

    @Test("A transport failure moves to reconnecting, drops continuous input, then recovers with backoff")
    func reconnection() async throws {
        let s = TestStack.make()
        try await s.pair()
        s.transport.failNext(1)
        _ = await s.client.send(.crown(delta: 0.3, velocity: 1))
        if case .reconnecting(let n) = await s.client.state { #expect(n == 1) } else { Issue.record("expected reconnecting") }
        // Input sent while reconnecting is rejected locally.
        #expect(await s.client.send(.crown(delta: 0.3, velocity: 1)) == false)
        // Wait for the scheduled reconnect.
        for _ in 0..<100 where await s.client.state != .connected { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(await s.client.state == .connected)
        #expect(s.backend.events.isEmpty) // the failed Crown delta was not replayed late
        #expect(await s.client.send(.click(.left)))
        #expect(s.backend.events.count == 1)
    }

    @Test("Discrete input from a failed request is retried after reconnecting")
    func retryDiscrete() async throws {
        let s = TestStack.make()
        try await s.pair()
        s.transport.failNext(1)
        _ = await s.client.send(.button(id: UUID()))
        for _ in 0..<100 where s.backend.events.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(s.backend.events.count == 1)
    }

    @Test("Reconnection gives up after the maximum number of attempts")
    func givesUp() async throws {
        var tuning = ControllerClient.Tuning(backoffBase: 0.001, backoffMax: 0.002)
        tuning.maxReconnectAttempts = 2
        let s = TestStack.make(tuning: tuning)
        try await s.pair()
        s.transport.failNext(100)
        _ = await s.client.send(.click(.left))
        for _ in 0..<200 where await s.client.state != .disconnected { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(await s.client.state == .disconnected)
        #expect(await s.client.send(.click(.left)) == false)
    }

    @Test("Profile selection is forwarded to the Mac")
    func profileSelection() async throws {
        let s = TestStack.make()
        try await s.pair()
        let id = UUID()
        await s.client.selectProfile(id)
        await s.client.selectProfile(nil)
        #expect(s.backend.selected == [id, nil])
    }

    @Test("Graceful disconnect keeps credentials but stops sending")
    func disconnect() async throws {
        let s = TestStack.make()
        try await s.pair()
        await s.client.disconnect()
        #expect(await s.client.state == .disconnected)
        #expect(s.store.load() != nil)
        #expect(await s.client.send(.click(.left)) == false)
        await s.client.reconnectNow()
        #expect(await s.client.state == .connected)
    }

    @Test("Clock offset from the Mac is applied to event timestamps")
    func clockOffset() async throws {
        let s = TestStack.make()
        try await s.pair()
        #expect(await s.client.send(.click(.left)))
        let ts = try #require(s.backend.events.first?.timestamp)
        #expect(abs(ts.timeIntervalSince(s.clock.now())) < 0.5)
    }
}

@Suite("HTTP parsing")
struct HTTPParserTests {
    @Test("Parses a complete request with body")
    func complete() throws {
        let raw = "POST /v1/events HTTP/1.1\r\nHost: x\r\nContent-Length: 4\r\nX-WD-Device: abc\r\n\r\nbodyEXTRA"
        let (result, req) = HTTPParser.parse(Data(raw.utf8))
        guard case .complete(let consumed) = result else { Issue.record("expected complete"); return }
        let r = try #require(req)
        #expect(r.method == "POST")
        #expect(r.path == "/v1/events")
        #expect(r.header("x-wd-device") == "abc")
        #expect(String(decoding: r.body, as: UTF8.self) == "body")
        #expect(consumed == raw.utf8.count - 5)
    }

    @Test("Incomplete requests wait for more data")
    func incomplete() {
        #expect(HTTPParser.parse(Data("GET /v1/health HTTP/1.1\r\nHost".utf8)).0 == .incomplete)
        #expect(HTTPParser.parse(Data("POST /v1/x HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc".utf8)).0 == .incomplete)
    }

    @Test("Malformed and oversized requests are rejected")
    func invalid() {
        #expect(HTTPParser.parse(Data("NONSENSE\r\n\r\n".utf8)).0 == .invalid(.badRequest))
        #expect(HTTPParser.parse(Data("DELETE /x HTTP/1.1\r\n\r\n".utf8)).0 == .invalid(.badRequest))
        #expect(HTTPParser.parse(Data("POST /x HTTP/1.1\r\nContent-Length: 999999999\r\n\r\n".utf8)).0 == .invalid(.payloadTooLarge))
        #expect(HTTPParser.parse(Data("POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)).0 == .invalid(.badRequest))
        #expect(HTTPParser.parse(Data(String(repeating: "A", count: 9000).utf8)).0 == .invalid(.payloadTooLarge))
    }

    @Test("Responses serialise with length and connection headers")
    func response() {
        let r = HTTPResponse(status: 200, headers: ["Content-Type": "application/json"], body: Data("{}".utf8))
        let s = String(decoding: r.serialized(keepAlive: true), as: UTF8.self)
        #expect(s.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(s.contains("Content-Length: 2\r\n"))
        #expect(s.contains("Connection: keep-alive\r\n"))
        #expect(s.hasSuffix("\r\n\r\n{}"))
    }

    @Test("Unknown endpoints return 404")
    func notFound() async {
        let s = TestStack.make()
        #expect(await s.handler.handle(HTTPRequest(method: "GET", path: "/v1/nope")).status == 404)
    }
}
