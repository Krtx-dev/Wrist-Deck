import Foundation
import Combine

struct DiagnosticEntry: Identifiable, Equatable, Sendable {
    enum Category: String, CaseIterable, Sendable {
        case input = "Input"
        case connection = "Connection"
        case pairing = "Pairing"
        case permission = "Permissions"
        case airpods = "AirPods"
        case system = "System"
    }

    var id = UUID()
    var timestamp: Date
    var category: Category
    var source: InputSource?
    var title: String
    var detail: String
    var isError: Bool
    var isSimulated: Bool
    /// Time from the input occurring to routing completion, where measurable.
    var latencyMs: Double?
}

/// In-memory diagnostic log. Nothing is written to disk or sent anywhere; quitting the
/// app or pressing Clear erases it. Real and simulated events are always labelled.
@MainActor
final class DiagnosticsManager: ObservableObject {
    @Published private(set) var entries: [DiagnosticEntry] = []
    @Published private(set) var watchLatency = LatencyStats()
    var limit = 500

    struct LatencyStats: Equatable {
        private(set) var samples: [Double] = []
        mutating func add(_ ms: Double) {
            guard ms.isFinite, ms >= 0, ms < 10_000 else { return }
            samples.append(ms)
            if samples.count > 200 { samples.removeFirst(samples.count - 200) }
        }
        var count: Int { samples.count }
        var median: Double? { percentile(0.5) }
        var p95: Double? { percentile(0.95) }
        func percentile(_ p: Double) -> Double? {
            guard !samples.isEmpty else { return nil }
            let s = samples.sorted()
            return s[min(Int(Double(s.count - 1) * p), s.count - 1)]
        }
    }

    func log(_ category: DiagnosticEntry.Category, _ title: String, detail: String = "", source: InputSource? = nil,
             isError: Bool = false, latencyMs: Double? = nil, at date: Date = Date()) {
        let entry = DiagnosticEntry(timestamp: date, category: category, source: source, title: title, detail: detail,
                                    isError: isError, isSimulated: source == .simulator, latencyMs: latencyMs)
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }

    func recordWatchLatency(_ ms: Double) { watchLatency.add(ms) }

    func clear() {
        entries.removeAll()
        watchLatency = LatencyStats()
    }

    func exportText() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return entries.reversed().map { e in
            var line = "\(f.string(from: e.timestamp)) [\(e.category.rawValue)]"
            if let s = e.source { line += " [\(s.title)]" }
            if e.isError { line += " ERROR" }
            line += " \(e.title)"
            if !e.detail.isEmpty { line += " — \(e.detail)" }
            if let l = e.latencyMs { line += String(format: " (%.0f ms)", l) }
            return line
        }.joined(separator: "\n")
    }
}
