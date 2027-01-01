import CryptoKit
import Foundation
import Network
import Testing
@testable import WristDeckCore

let mac = PeerInfo(id: UUID(), name: "Test Mac", kind: .mac, model: "Mac", system: "test", capabilities: [])
let phone = PeerInfo(id: UUID(), name: "Test Phone", kind: .iPhone, model: "iPhone", system: "test", capabilities: [.touchPointer])

@Suite struct HandshakeTests {
    static let key = Data((0..<32).map { UInt8($0) })
    let trusted = [PairedKey(id: phone.id, secret: key)]
    func pair() throws -> (HandshakeResult, HandshakeResult) {
        let c = ClientHandshake(info: phone, hostID: nil, secret: nil); var s = ServerHandshake(info: mac)
        let offer = try s.receive(c.start(), pairingOpen: true, paired: { [] }).reply!
        let r = try c.receive(offer); return (r.result, try s.receive(r.reply, pairingOpen: true, paired: { [] }).result!)
    }
    @Test func pairingAgreesOnCodeSecretAndKeys() throws {
        var (c, s) = try pair(); check(c.code == s.code && c.code!.count == 6 && c.newSecret == s.newSecret && c.newSecret!.count == 32)
        check(try s.channel.open(c.channel.seal(Data("hi".utf8))) == Data("hi".utf8)); check(try c.channel.open(s.channel.seal(Data("yo".utf8))) == Data("yo".utf8))
    }
    @Test func everySessionUsesNewKeys() throws {
        let (a, _) = try pair(), (b, _) = try pair(); check(a.newSecret != b.newSecret)
        func session() throws -> Data { let c = ClientHandshake(info: phone, hostID: mac.id, secret: Self.key); var s = ServerHandshake(info: mac); var r = try c.receive(s.receive(c.start(), pairingOpen: false, paired: { trusted }).reply!).result; return try r.channel.seal(Data("same".utf8)) }
        check(try session() != session())
    }
    @Test func resumeFindsTheRightDevice() throws {
        let many = [PairedKey(id: UUID(), secret: Data(repeating: 1, count: 32)), PairedKey(id: phone.id, secret: Self.key)]
        let c = ClientHandshake(info: phone, hostID: mac.id, secret: Self.key); var s = ServerHandshake(info: mac)
        let r = try c.receive(s.receive(c.start(), pairingOpen: false, paired: { many }).reply!)
        check(try s.receive(r.reply, pairingOpen: false, paired: { many }).result!.peerID == phone.id)
    }
    @Test func strangersAreRefusedAtTheFirstMessage() {
        var a = ServerHandshake(info: mac); #expect(throws: HandshakeError.pairingClosed) { try a.receive(ClientHandshake(info: phone, hostID: nil, secret: nil).start(), pairingOpen: false, paired: { [] }) }
        var b = ServerHandshake(info: mac); #expect(throws: HandshakeError.notTrusted) { try b.receive(ClientHandshake(info: phone, hostID: mac.id, secret: Data(count: 32)).start(), pairingOpen: true, paired: { trusted }) }
    }
    /// Attack: a fake Mac that copied the real one's advertised name and id.
    @Test func impostorMacCannotProveItself() throws {
        let c = ClientHandshake(info: phone, hostID: mac.id, secret: Self.key), k = Curve25519.KeyAgreement.PrivateKey()
        #expect(throws: HandshakeError.authenticationFailed) { try c.receive(.resumeOffer(key: k.publicKey.rawRepresentation, nonce: Data(count: 32), proof: Data(count: 32))) }
        // Nor can it push a paired phone back into pairing.
        #expect(throws: HandshakeError.unexpectedMessage) { try c.receive(.pairOffer(key: k.publicKey.rawRepresentation, nonce: Data(count: 32))) }
    }
    /// Attack: replaying a recorded first message gets an offer, but never a session.
    @Test func recordedHandshakeIsUseless() throws {
        let c = ClientHandshake(info: phone, hostID: mac.id, secret: Self.key), recorded = c.start()
        var first = ServerHandshake(info: mac); let proof = try c.receive(first.receive(recorded, pairingOpen: false, paired: { trusted }).reply!).reply
        var second = ServerHandshake(info: mac); _ = try second.receive(recorded, pairingOpen: false, paired: { trusted })
        #expect(throws: HandshakeError.authenticationFailed) { try second.receive(proof, pairingOpen: false, paired: { trusted }) }
        #expect(throws: HandshakeError.unexpectedMessage) { try second.receive(proof, pairingOpen: false, paired: { trusted }) } // No second guess.
    }
    @Test func swappedKeyBreaksCommitment() throws {
        let honest = ClientHandshake(info: phone, hostID: nil, secret: nil), attacker = ClientHandshake(info: phone, hostID: nil, secret: nil); var s = ServerHandshake(info: mac)
        let o = try s.receive(honest.start(), pairingOpen: true, paired: { [] }).reply!; let forged = try attacker.receive(o).reply
        #expect(throws: HandshakeError.badCommitment) { try s.receive(forged, pairingOpen: true, paired: { [] }) }
    }
    /// Attack: someone sits between the phone and the Mac, pairing with each. The codes must differ.
    @Test func interceptorChangesTheCode() throws {
        var same = 0
        for _ in 0..<50 {
            let phoneSide = ClientHandshake(info: phone, hostID: nil, secret: nil), evilClient = ClientHandshake(info: phone, hostID: nil, secret: nil); var evilServer = ServerHandshake(info: mac), macSide = ServerHandshake(info: mac)
            let a = try phoneSide.receive(evilServer.receive(phoneSide.start(), pairingOpen: true, paired: { [] }).reply!)
            let b = try evilClient.receive(macSide.receive(evilClient.start(), pairingOpen: true, paired: { [] }).reply!)
            let m = try macSide.receive(b.reply, pairingOpen: true, paired: { [] }).result!
            if a.result.code == m.code { same += 1 }; check(a.result.newSecret != m.newSecret)
        }
        check(same <= 1)
    }
    @Test func weakKeysAreRefused() throws {
        let c = ClientHandshake(info: phone, hostID: nil, secret: nil)
        for k in [Data(count: 32), Data([1]) + Data(count: 31), Data(), Data(count: 31)] { #expect(throws: HandshakeError.badKey) { try c.receive(.pairOffer(key: k, nonce: Data(count: 32))) } }
    }
    @Test func nothingPersonalIsSentInTheClear() throws {
        for m in [ClientHandshake(info: phone, hostID: mac.id, secret: Self.key).start(), ClientHandshake(info: phone, hostID: nil, secret: nil).start()] {
            let t = String(decoding: try JSONEncoder().encode(m), as: UTF8.self); check(!t.contains(phone.name) && !t.contains(phone.id.uuidString) && !t.contains(mac.id.uuidString) && !t.contains(Self.key.base64EncodedString()))
        }
    }
    @Test func olderProtocolIsRefused() {
        var s = ServerHandshake(info: mac); #expect(throws: HandshakeError.versionMismatch) { try s.receive(.pairRequest(version: 1, commitment: Data(count: 32)), pairingOpen: true, paired: { [] }) }
    }
    @Test func replayAndTamperingFail() throws {
        var (c, s) = try pair(); let f = try c.channel.seal(Data("a".utf8)); _ = try s.channel.open(f)
        #expect(throws: SecureChannel.ChannelError.invalid) { try s.channel.open(f) }
        #expect(throws: SecureChannel.ChannelError.invalid) { try c.channel.open(f) } // Reflected back at its sender.
        let g = try c.channel.seal(Data("b".utf8))
        for i in [0, g.count / 2, g.count - 1] { var x = g; x[i] ^= 1; #expect(throws: SecureChannel.ChannelError.invalid) { try s.channel.open(x) } }
        check(try s.channel.open(g) == Data("b".utf8))
    }
    @Test func frameSizeHidesContent() throws {
        var (c, _) = try pair(); check(Set(try [0, 1, 40, 200].map { try c.channel.seal(Data(count: $0)).count }).count == 1)
    }
}
@Suite struct HardeningTests {
    @Test func namesFromOtherDevicesAreCleaned() {
        check(PeerInfo.clean("Sam’s iPhone") == "Sam’s iPhone" && PeerInfo.clean("a\nb\u{202E}c\u{0}") == "abc" && PeerInfo.clean("\n") == "Unnamed device" && PeerInfo.clean(String(repeating: "x", count: 999)).count == 48)
    }
    @Test func floodIsLimited() {
        var r = RateLimiter(rate: 10, burst: 20); check((0..<1000).filter { _ in r.allow(now: 5) }.count == 20); check((0..<1000).filter { _ in r.allow(now: 6) }.count == 10)
    }
    @Test func unusedDevicesExpire() {
        var d = TrustedDevice(id: UUID(), name: "x", kind: .iPhone, pairedAt: Date(timeIntervalSince1970: 0)); let day = 86_400.0
        check(!d.isExpired(at: Date(timeIntervalSince1970: 29 * day)) && d.isExpired(at: Date(timeIntervalSince1970: 31 * day))); d.lastSeen = Date(timeIntervalSince1970: 20 * day); check(!d.isExpired(at: Date(timeIntervalSince1970: 31 * day)))
    }
    @Test func openingCodeIsRefused() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        func file(_ n: String, _ mode: Int) throws -> String { let u = dir.appending(path: n); try Data("x".utf8).write(to: u); try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: u.path); return u.path }
        let v = ActionValidator(), doc = try file("notes.txt", 0o644), script = try file("run.command", 0o644), hidden = try file("tool", 0o755)
        let link = dir.appending(path: "innocent.txt").path; try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: script)
        try v.validate(.openPath(doc)); try v.validate(.openPath(dir.path))
        for p in [script, hidden, link, "/System/Applications/Calculator.app"] { #expect(throws: ActionValidationError.runsCode) { try v.validate(.openPath(p)) } }
        for u in ["file:///etc/passwd", "javascript:alert(1)", "ssh://x", "x-apple.systempreferences:"] { #expect(throws: ActionValidationError.invalidURL) { try v.validate(.openURL(u)) } }
    }
    @Test func settingsAreReadableOnlyByTheirOwner() throws {
        let u = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "c.json"); defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        try ConfigurationStore(url: u).save(.makeDefault()); check(try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int == 0o600)
    }
    /// Attack: random bytes at every parser a stranger can reach.
    @Test func randomBytesNeverCrash() throws {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<3000 {
            let d = Data((0..<Int.random(in: 0...300, using: &g)).map { _ in UInt8.random(in: 0...255, using: &g) })
            var f = FrameDecoder(); f.limit = LinkConstants.maximumHandshakeFrame; _ = try? f.append(d); check((try? JSONDecoder().decode(HandshakeMessage.self, from: d)) == nil)
            var s = ServerHandshake(info: mac); _ = try? s.receive(.resumeRequest(version: 2, hint: d, key: d, nonce: d), pairingOpen: true, paired: { [PairedKey(id: phone.id, secret: HandshakeTests.key)] })
            _ = try? s.receive(.pairReveal(key: d, nonce: d), pairingOpen: true, paired: { [] })
        }
    }
    @Test func hugeFrameFromAStrangerIsRefused() { var f = FrameDecoder(); f.limit = LinkConstants.maximumHandshakeFrame; #expect(throws: FrameDecoder.FrameError.tooLarge) { try f.append(Data([0, 0, 0x10, 1])) } }
}

@Suite struct CodecTests {
    @Test func framesSurviveSplitting() throws {
        let all = FrameDecoder.encode(Data("one".utf8)) + FrameDecoder.encode(Data()) + FrameDecoder.encode(Data("three".utf8)); var d = FrameDecoder(), out: [Data] = []
        for b in all { out += try d.append(Data([b])) }; check(out == [Data("one".utf8), Data(), Data("three".utf8)])
    }
    @Test func oversizedFrameIsRefused() { var d = FrameDecoder(); #expect(throws: FrameDecoder.FrameError.tooLarge) { try d.append(Data([255, 255, 255, 255])) } }
    @Test func messagesRoundTrip() throws {
        var m = SyntheticMotion(mount: .plusX); m.hold(0.06); let b = MotionBatch(source: .watch, mount: .plusX, sequence: 9, sentAt: 1, samples: m.samples)
        for x in [LinkMessage.motion(b), .relayed(.motion(b)), .key(.init(.a, [.command, .shift])), .host(HostState()), .text("héllo 👋"), .button(.left, down: true, clicks: 2), .emergencyStop] {
            check(try JSONDecoder().decode(LinkMessage.self, from: JSONEncoder().encode(x)) == x)
        }
    }
    @Test func outboxMergesMovementAndBoundsMotion() {
        var o = Outbox(); for _ in 0..<50 { o.push(.pointer(dx: 1, dy: 2)) }; check(o.count == 1 && o.pop() == .pointer(dx: 50, dy: 100))
        var m = SyntheticMotion(mount: .plusX); m.hold(1)
        for (i, s) in m.samples.enumerated() { o.push(.motion(.init(source: .watch, mount: .plusX, sequence: UInt64(i), sentAt: s.timestamp, samples: [s]))) }
        check(o.count == 1); guard case .motion(let b)? = o.pop() else { Issue.record("no motion"); return }
        check(b.samples.count == MotionBatch.maximumSamples && b.samples.last == m.samples.last && b.sequence == 38)
        o.push(.button(.left, down: true, clicks: 1)); o.push(.pointer(dx: 1, dy: 0)); o.push(.button(.left, down: false, clicks: 1)); check(o.count == 3)
    }
    @Test func reconnectBacksOff() { var p = ReconnectPolicy(); let d = (0..<8).map { _ in p.next() }; check(d == d.sorted() && d.last == 5 && d[0] < 0.5); p.succeeded(); check(p.next() < 0.5) }
}

/// Real sockets on this Mac's loopback interface.
@Suite(.serialized) struct LoopbackTests {
    final class Host: @unchecked Sendable {
        let secrets = MemorySecretStore(), events: AsyncStream<LinkEvent>, port: AsyncStream<UInt16>; var link: PeerLink?; private var listener: LinkListener!
        init(pairing: Bool) {
            let (e, ec) = AsyncStream<LinkEvent>.makeStream(), (p, pc) = AsyncStream<UInt16>.makeStream(); events = e; port = p
            listener = LinkListener(onState: { if case .ready(let n) = $0 { pc.yield(n) } }, onConnection: { [weak self] c in
                guard let self else { return }
                let l = PeerLink(connection: c, role: .server(info: mac, pairingOpen: { pairing }, paired: { self.secrets.secret(for: phone.id).map { [PairedKey(id: phone.id, secret: $0)] } ?? [] }), onEvent: { ec.yield($0) }); self.link = l; l.start() })
            listener.start(serviceName: nil, hostID: mac.id)
        }
        func stop() { listener.stop() }
    }
    func connect(_ port: UInt16, secret: Data?) -> (PeerLink, AsyncStream<LinkEvent>) {
        let (e, c) = AsyncStream<LinkEvent>.makeStream()
        let l = PeerLink(connection: NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: PeerLink.parameters()), role: .client(ClientHandshake(info: phone, hostID: mac.id, secret: secret)), onEvent: { c.yield($0) }); l.start(); return (l, e)
    }
    func first<T: Sendable>(_ s: AsyncStream<LinkEvent>, _ f: @escaping @Sendable (LinkEvent) -> T?) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { for await e in s { if let v = f(e) { return v } }; throw CancellationError() }
            g.addTask { try await Task.sleep(for: .seconds(6)); throw CancellationError() }
            defer { g.cancelAll() }; return try await g.next()!
        }
    }
    @Test func pairSendMeasureThenReconnect() async throws {
        let h = Host(pairing: true); var ports = h.port.makeAsyncIterator(); let port = await ports.next()!
        let (c, ce) = connect(port, secret: nil)
        let code: String = try await first(ce) { if case .pairingCode(let x, _) = $0 { x } else { nil } }, hostCode: String = try await first(h.events) { if case .pairingCode(let x, _) = $0 { x } else { nil } }
        check(code == hostCode); h.link!.confirmPairing(true); check(try await first(ce) { if case .peerConfirmed = $0 { true } else { nil } })
        c.send(.key(.init(.q, .command))) // Before the person confirms, nothing gets through.
        c.confirmPairing(true)
        let secret: Data = try await first(ce) { if case .ready(_, _, let s) = $0 { s } else { nil } }, hs: Data = try await first(h.events) { if case .ready(_, _, let s) = $0 { s } else { nil } }
        check(secret == hs); h.secrets.save(hs, for: phone.id)
        c.send(.key(.init(.right))); check(try await first(h.events) { if case .message(let m) = $0 { m } else { nil } } == .key(.init(.right)))
        let ms: Double = try await first(ce) { if case .latency(let t) = $0 { t * 1000 } else { nil } }; check(ms < 200)
        c.close(); check(try await first(h.events) { if case .ended(let r) = $0 { r } else { nil } } == .remoteClosed)
        let (d, de) = connect(port, secret: secret); _ = try await first(de) { if case .ready = $0 { true } else { nil } } as Bool
        d.close(); h.stop()
    }
    @Test func pairingIsRefusedWhenClosed() async throws {
        let h = Host(pairing: false); var p = h.port.makeAsyncIterator(); let (c, e) = connect(await p.next()!, secret: nil); defer { c.close() }
        check(try await first(e) { if case .ended(let r) = $0 { r } else { nil } } == .handshake(.pairingClosed)); h.stop()
    }
    @Test func declinedCodeEndsBothSides() async throws {
        let h = Host(pairing: true); var p = h.port.makeAsyncIterator(); let (c, e) = connect(await p.next()!, secret: nil)
        _ = try await first(e) { if case .pairingCode = $0 { true } else { nil } } as Bool; c.confirmPairing(false)
        check(try await first(h.events) { if case .ended(let r) = $0 { r } else { nil } } == .handshake(.declined)); h.stop()
    }
    /// Attack: a stranger connects and sends a byte at a time to keep the connection open.
    @Test func trickledBytesCannotHoldAConnection() async throws {
        let h = Host(pairing: false); var p = h.port.makeAsyncIterator(); let c = NWConnection(host: "127.0.0.1", port: .init(rawValue: await p.next()!)!, using: PeerLink.parameters()); c.start(queue: .global())
        let start = ContinuousClock.now
        let drip = Task { c.send(content: Data([0, 0, 0x0F, 0xFF]), completion: .idempotent); while !Task.isCancelled { c.send(content: Data([32]), completion: .idempotent); try? await Task.sleep(for: .milliseconds(200)) } }
        defer { drip.cancel(); c.cancel(); h.stop() }
        var why: LinkEndReason?; for await e in h.events { if case .ended(let r) = e { why = r; break } }
        check(why == .timedOut && ContinuousClock.now - start < .seconds(10))
    }
    /// Attack: a stranger skips the handshake and sends a command.
    @Test func commandWithoutHandshakeIsRefused() async throws {
        let h = Host(pairing: true); var p = h.port.makeAsyncIterator(); let c = NWConnection(host: "127.0.0.1", port: .init(rawValue: await p.next()!)!, using: PeerLink.parameters()); c.start(queue: .global())
        defer { c.cancel(); h.stop() }
        c.send(content: FrameDecoder.encode(try JSONEncoder().encode(LinkMessage.key(.init(.return)))), completion: .idempotent)
        var sawMessage = false; for await e in h.events { if case .message = e { sawMessage = true }; if case .ended = e { break } }
        check(!sawMessage)
    }
}
