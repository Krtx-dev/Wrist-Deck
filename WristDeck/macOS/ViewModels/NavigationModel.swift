import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case overview, watch, airpods, actions, profiles, gestureStudio, diagnostics, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .watch: return "Apple Watch"
        case .airpods: return "AirPods"
        case .actions: return "Actions"
        case .profiles: return "Profiles"
        case .gestureStudio: return "Gesture Studio"
        case .diagnostics: return "Diagnostics"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .watch: return "applewatch"
        case .airpods: return "airpodspro"
        case .actions: return "bolt"
        case .profiles: return "person.2.crop.square.stack"
        case .gestureStudio: return "waveform.path.ecg"
        case .diagnostics: return "stethoscope"
        case .settings: return "gearshape"
        }
    }
}

/// Combines built-in library actions with the user's custom actions for pickers and the
/// Actions page.
struct ActionCatalog {
    let custom: [ActionDefinition]

    var all: [ActionDefinition] { ActionLibrary.all + custom }

    func filtered(_ query: String, category: ActionCategory?) -> [ActionDefinition] {
        all.filter { a in
            (category == nil || a.kind.category == category || (category == .developer && Self.isDeveloper(a)))
                && (query.isEmpty || a.name.localizedCaseInsensitiveContains(query) || a.kind.detail.localizedCaseInsensitiveContains(query))
        }
    }

    func grouped(_ query: String) -> [(ActionCategory, [ActionDefinition])] {
        ActionCategory.allCases.filter { $0 != .none }.compactMap { c in
            let items = filtered(query, category: c)
            return items.isEmpty ? nil : (c, items)
        }
    }

    static func isDeveloper(_ a: ActionDefinition) -> Bool {
        if case .launchApp(let id) = a.kind {
            return ["com.apple.Terminal", "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.googlecode.iterm2"].contains(id)
        }
        return [ActionLibrary.xcodeBuild.id, ActionLibrary.xcodeRun.id, ActionLibrary.commandPalette.id, ActionLibrary.toggleTerminalPanel.id].contains(a.id)
    }
}
