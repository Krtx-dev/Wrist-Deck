import SwiftUI

/// Pairing: Mac address → pairing code → compare verification code → approved on Mac.
struct PairingView: View {
    @EnvironmentObject private var connection: WatchConnectionClient
    @EnvironmentObject private var settings: WatchSettings

    enum Step { case intro, address, code, verify }
    @State private var step: Step = .intro
    @State private var host = ""
    @State private var port = ""
    @State private var code = ""
    @State private var sas: String?
    @State private var working = false
    @State private var error: String?
    @State private var editingPort = false

    var body: some View {
        Group {
            switch step {
            case .intro: intro
            case .address: addressEntry
            case .code: codeEntry
            case .verify: verify
            }
        }
        .navigationTitle("Pair")
        .onAppear {
            if host.isEmpty { host = settings.lastHost }
            if port.isEmpty { port = String(settings.lastPort) }
        }
        .onChange(of: connection.state) { _, s in
            if case .awaitingApproval(let value) = s { sas = value; step = .verify }
            if s == .unpaired && step == .verify {
                error = connection.lastError?.userMessage ?? "Pairing ended. Try again."
                step = .code
                code = ""
            }
        }
    }

    private var intro: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "applewatch.and.arrow.forward").font(.title2)
                Text("Pair with your Mac").font(.headline)
                Text("Open WristDeck on your Mac and choose Apple Watch › Pair New Watch. Both devices must be on the same network.")
                    .font(.caption2).foregroundStyle(.secondary)
                Button("Start") { step = .address }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var addressEntry: some View {
        ScrollView {
        VStack(spacing: 4) {
            Text("Mac address").font(.caption2).foregroundStyle(.secondary)
            Text(host.isEmpty ? "e.g. 192.168.1.20" : host)
                .font(.system(.body, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(host.isEmpty ? .secondary : .primary)
            DigitPad(text: $host, allowDot: true, maxLength: 15) {
                guard isValidIPv4(host) else { error = "Enter the IPv4 address shown on the Mac."; return }
                error = nil
                settings.lastHost = host
                step = .code
            }
            if let error { Text(error).font(.system(size: 10)).foregroundStyle(.red) }
            Button { editingPort = true } label: {
                HStack {
                    Text("Port").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text(port).font(.caption2.monospaced())
                }
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $editingPort) {
                VStack(spacing: 4) {
                    Text(port.isEmpty ? "Port" : port).font(.system(.body, design: .monospaced))
                    DigitPad(text: $port, allowDot: false, maxLength: 5) {
                        if let p = Int(port), (1...65535).contains(p) { settings.lastPort = p; editingPort = false }
                    }
                }
            }
        }
        }
    }

    private var codeEntry: some View {
        ScrollView {
        VStack(spacing: 4) {
            Text("Pairing code").font(.caption2).foregroundStyle(.secondary)
            Text(code.isEmpty ? "––––––" : spaced(code))
                .font(.system(.title3, design: .monospaced))
            if working {
                ProgressView().frame(height: 80)
            } else {
                DigitPad(text: $code, allowDot: false, maxLength: 6) { submit() }
            }
            if let error { Text(error).font(.system(size: 10)).foregroundStyle(.red).lineLimit(3) }
            Button("Change address") { step = .address }.font(.caption2)
        }
        }
    }

    private var verify: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Confirm on your Mac").font(.headline)
                Text("Approve only if the Mac shows:").font(.caption2).foregroundStyle(.secondary)
                Text(sas ?? "––– –––").font(.system(.title2, design: .monospaced)).bold()
                ProgressView()
                Button("Cancel", role: .cancel) {
                    connection.cancelPairing()
                    step = .code
                    code = ""
                }
            }
        }
    }

    private func submit() {
        guard code.count == 6 else { error = "Enter all 6 digits."; return }
        guard let p = UInt16(port) else { error = "Invalid port."; return }
        working = true
        error = nil
        Task {
            let result = await connection.pair(host: host, port: p, code: code)
            working = false
            switch result {
            case .success(let s): sas = s; step = .verify
            case .failure(let e):
                error = e.userMessage
                code = ""
                if e == .unreachable || e == .timeout { step = .address }
            }
        }
    }

    private func spaced(_ s: String) -> String {
        s.count > 3 ? "\(s.prefix(3)) \(s.dropFirst(3))" : s
    }

    private func isValidIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }
}

/// Compact numeric keypad sized for small Watch displays.
struct DigitPad: View {
    @Binding var text: String
    let allowDot: Bool
    let maxLength: Int
    let onDone: () -> Void

    private var rows: [[String]] {
        let last = allowDot ? [".", "0", "⌫"] : ["⌫", "0", "✓"]
        return [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], last]
    }

    var body: some View {
        VStack(spacing: 3) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(row, id: \.self) { key in
                        Button { tap(key) } label: {
                            Text(key)
                                .font(.system(size: 15, weight: .medium, design: .rounded))
                                .frame(maxWidth: .infinity, minHeight: 26)
                        }
                        .buttonStyle(.bordered)
                        .tint(key == "✓" ? .green : nil)
                        .accessibilityLabel(accessibility(for: key))
                    }
                }
            }
            if allowDot {
                Button("Next", action: onDone)
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
            }
        }
    }

    private func accessibility(for key: String) -> String {
        switch key {
        case "⌫": return "Delete"
        case "✓": return "Done"
        case ".": return "Dot"
        default: return key
        }
    }

    private func tap(_ key: String) {
        switch key {
        case "⌫": if !text.isEmpty { text.removeLast() }
        case "✓": onDone()
        default:
            guard text.count < maxLength else { return }
            if key == "." && (text.isEmpty || text.last == ".") { return }
            text.append(key)
        }
    }
}
