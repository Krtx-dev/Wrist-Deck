import SwiftUI

enum StatusTone {
    case good, warning, bad, neutral, simulated

    var color: Color {
        switch self {
        case .good: return .green
        case .warning: return .orange
        case .bad: return .red
        case .neutral: return .secondary
        case .simulated: return .purple
        }
    }
}

struct StatusDot: View {
    let tone: StatusTone
    var body: some View {
        Circle().fill(tone.color).frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}

struct StatusPill: View {
    let text: String
    let tone: StatusTone

    var body: some View {
        HStack(spacing: 5) {
            StatusDot(tone: tone)
            Text(text).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tone.color.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Clearly marks anything produced by the development simulator.
struct SimulatedBadge: View {
    var body: some View {
        Text("SIMULATED")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .foregroundStyle(.purple)
            .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
            .accessibilityLabel("Simulated")
    }
}

struct ExperimentalBadge: View {
    var body: some View {
        Text("EXPERIMENTAL")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .foregroundStyle(.orange)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
    }
}

/// A restrained card container.
struct Card<Content: View>: View {
    var title: String?
    var systemImage: String?
    var trailing: AnyView?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, systemImage: String? = nil, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || trailing != nil {
                HStack {
                    if let title {
                        if let systemImage {
                            Label(title, systemImage: systemImage).font(.headline)
                        } else {
                            Text(title).font(.headline)
                        }
                    }
                    Spacer()
                    trailing
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    var tone: StatusTone? = nil

    var body: some View {
        HStack {
            Text(key).foregroundStyle(.secondary)
            Spacer()
            if let tone { StatusDot(tone: tone) }
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.callout)
    }
}

struct PageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.largeTitle.weight(.semibold))
            Text(subtitle).foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage).font(.system(size: 28)).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

/// Labelled slider with a formatted value.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var format: (Double) -> String = { String(format: "%.2f", $0) }
    var help: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            if let step {
                Slider(value: $value, in: range, step: step).labelsHidden()
            } else {
                Slider(value: $value, in: range).labelsHidden()
            }
            if let help { Text(help).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let state: PermissionState
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var tone: StatusTone {
        switch state {
        case .granted: return .good
        case .notDetermined: return .warning
        case .unavailable: return .neutral
        default: return .bad
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusDot(tone: tone).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.body.weight(.medium))
                    Text(state.title).font(.caption).foregroundStyle(tone.color)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let actionTitle, let action, !state.isGranted {
                Button(actionTitle, action: action)
            }
        }
    }
}

extension EventOutcome {
    var tone: StatusTone {
        switch self {
        case .executed: return .good
        case .dryRun, .awaitingConfirmation: return .warning
        case .ignored: return .neutral
        case .rejected, .failed: return .bad
        }
    }
}

extension Date {
    var shortTime: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f.string(from: self)
    }
}

extension ActionKind {
    /// One-line description for lists.
    var detail: String {
        switch self {
        case .none: return "Does nothing"
        case .keyShortcut(let s): return s.displayString
        case .keyRepeat(let s, let n): return "\(s.displayString) × \(n)"
        case .scroll(let dx, let dy): return "Scroll \(Int(dx)), \(Int(dy)) px"
        case .mouseClick(let b): return b == .left ? "Left click" : "Right click"
        case .media(let m): return "Media key: \(m.rawValue)"
        case .system(let c): return "System: \(c.rawValue)"
        case .launchApp(let id): return "Open \(id)"
        case .runScript: return "Run approved script"
        case .macro(let steps): return "Macro · \(steps.count) steps"
        }
    }
}
