import Foundation
import Observation
import WristDeckCore

struct ActivityEntry: Identifiable, Codable {
    enum Kind: String, Codable, CaseIterable { case connection, gesture, action, failure, profile, calibration, safety
        var title: String { switch self { case .connection: "Connections"; case .gesture: "Gestures"; case .action: "Actions"; case .failure: "Problems"; case .profile: "Profiles"; case .calibration: "Calibration"; case .safety: "Safety" } }
        var symbol: String { switch self { case .connection: "link"; case .gesture: "hand.wave"; case .action: "bolt"; case .failure: "exclamationmark.triangle"; case .profile: "square.stack"; case .calibration: "scope"; case .safety: "hand.raised" } }
    }
    var id = UUID()
    var date = Date()
    var kind: Kind
    var title: String
    var detail: String
    var device: String?
    var isSimulated = false
}

@MainActor @Observable final class ActivityLog {
    private(set) var entries: [ActivityEntry] = []
    @ObservationIgnored var writesFile = false
    @ObservationIgnored let fileURL: URL
    init(folder: URL) { fileURL = folder.appending(path: "diagnostics.log") }

    func add(_ k: ActivityEntry.Kind, _ title: String, _ detail: String = "", device: String? = nil, simulated: Bool = false) {
        let e = ActivityEntry(kind: k, title: title, detail: detail, device: device, isSimulated: simulated)
        entries.insert(e, at: 0); if entries.count > 1000 { entries.removeLast(entries.count - 1000) }
        guard writesFile, let d = "\(e.date.ISO8601Format())\t\(k.rawValue)\t\(title)\t\(detail)\n".data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: fileURL) { defer { try? h.close() }; if (try? h.seekToEnd()) ?? 0 < 5_000_000 { try? h.write(contentsOf: d) } } else { try? d.write(to: fileURL) }
    }
    func clear() { entries = []; try? FileManager.default.removeItem(at: fileURL) }

    /// Leaves out device names, typed text, web addresses, file paths and pairing data.
    func export(permissions: [String: Bool], statuses: [InputSource: SourceStatus], latency: [String: Double]) throws -> Data {
        struct Item: Codable { var date: Date, kind: String, title: String, simulated: Bool }
        struct Motion: Codable { var source: String, samplesPerSecond: Double, lossFraction: Double, received: Int, stale: Int, simulated: Bool }
        struct Report: Codable { var created = Date(), app: String, system: String, permissions: [String: Bool], motion: [Motion], latencyMilliseconds: [String: Double], activity: [Item] }
        let r = Report(app: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", system: ProcessInfo.processInfo.operatingSystemVersionString, permissions: permissions,
                       motion: statuses.map { Motion(source: $0.key.rawValue, samplesPerSecond: $0.value.sampleRate, lossFraction: $0.value.lossFraction, received: $0.value.received, stale: $0.value.stale, simulated: $0.value.isSimulated) }, latencyMilliseconds: latency,
                       activity: entries.map { Item(date: $0.date, kind: $0.kind.rawValue, title: $0.kind == .action || $0.kind == .failure ? $0.kind.title : $0.title, simulated: $0.isSimulated) })
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return try e.encode(r)
    }
}
