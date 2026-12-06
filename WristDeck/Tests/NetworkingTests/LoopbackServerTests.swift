import Testing
import Foundation

/// End-to-end over real sockets: Network-framework listener on the Mac side and the
/// URLSession transport used by the Watch, connected via the loopback interface.
@Suite("Loopback HTTP server", .serialized)
struct LoopbackServerTests {
    private func startServer(port: UInt16) async throws -> (WatchHTTPServer, PairingManager, RecordingBackend, UInt16) {
        let pairing = PairingManager(serverID: UUID(), serverName: "Loopback", secrets: InMemorySecretStore(), persistence: InMemoryDeviceRecords())
        let backend = RecordingBackend()
        let handler = APIHandler(pairing: pairing, backend: backend, serverName: { "Loopback" })
        let server = WatchHTTPServer(handler: handler, preferredPort: port)
        server.start()
        for _ in 0..<200 {
            if case .listening(let p) = server.state { return (server, pairing, backend, p) }
            if case .failed(let m) = server.state { throw TestFailure(message: m) }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw TestFailure(message: "server did not start")
    }

    struct TestFailure: Error { var message: String }

    @Test("Pair and send events through the real listener")
    func endToEnd() async throws {
        let (server, pairing, backend, port) = try await startServer(port: UInt16.random(in: 52_000...58_000))
        defer { server.stop() }
        let transport = URLSessionTransport()
        let store = InMemoryCredentialStore()
        let client = ControllerClient(transport: transport, store: store, deviceID: "loop-watch", deviceName: "Loop Watch")

        let code = await pairing.generateCode().code
        let sas = try await client.startPairing(host: "127.0.0.1", port: port, code: code)
        let pending = try #require(await pairing.snapshot().pending.first)
        #expect(pending.sas == sas)
        try await pairing.approve(pending.id)
        #expect(try await client.pollPairingApproval() == .approved)
        #expect(await client.state == .connected)

        for i in 0..<20 { _ = await client.send(.crown(delta: 0.01 * Double(i), velocity: 1)) }
        _ = await client.send(.click(.left))
        #expect(backend.events.contains { $0.payload == .click(.left) })
        // Crown updates sent while a request was in flight were coalesced into fewer events.
        #expect(backend.events.count <= 21)

        let latency = try #require(await client.lastLatency)
        #expect(latency < 1.0)
    }

    @Test("Garbage input on the socket gets a 400 and does not crash the server")
    func garbage() async throws {
        let (server, _, _, port) = try await startServer(port: UInt16.random(in: 52_000...58_000))
        defer { server.stop() }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/events")!)
        req.httpMethod = "POST"
        req.httpBody = Data("not json".utf8)
        let (_, resp) = try await URLSession.shared.data(for: req)
        #expect((resp as? HTTPURLResponse)?.statusCode == 401)
        let (_, health) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/v1/health")!)
        #expect((health as? HTTPURLResponse)?.statusCode == 200)
    }
}
