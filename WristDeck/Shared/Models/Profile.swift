import Foundation

enum CrownMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case verticalScroll
    case horizontalScroll
    case volume
    case zoom
    case browserTabs
    case windows
    case timeline
    case slides
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .verticalScroll: return "Vertical Scroll"
        case .horizontalScroll: return "Horizontal Scroll"
        case .volume: return "System Volume"
        case .zoom: return "Zoom"
        case .browserTabs: return "Browser Tabs"
        case .windows: return "App Windows"
        case .timeline: return "Timeline Scrub"
        case .slides: return "Slides & Pages"
        case .custom: return "Custom Actions"
        }
    }

    var symbol: String {
        switch self {
        case .verticalScroll: return "arrow.up.and.down"
        case .horizontalScroll: return "arrow.left.and.right"
        case .volume: return "speaker.wave.2"
        case .zoom: return "plus.magnifyingglass"
        case .browserTabs: return "square.on.square"
        case .windows: return "macwindow.on.rectangle"
        case .timeline: return "timeline.selection"
        case .slides: return "rectangle.on.rectangle.angled"
        case .custom: return "slider.horizontal.3"
        }
    }

    /// Scroll modes produce continuous pixel scrolling; all others produce discrete steps.
    var isScroll: Bool { self == .verticalScroll || self == .horizontalScroll }

    /// Whether the clockwise/counter-clockwise actions of the binding are used.
    var usesDirectionalActions: Bool { !isScroll }

    /// Default actions for (clockwise, counter-clockwise) rotation in discrete modes.
    var defaultActions: (clockwise: ActionDefinition, counterClockwise: ActionDefinition) {
        switch self {
        case .verticalScroll, .horizontalScroll:
            return (.none, .none)
        case .volume:
            return (ActionLibrary.volumeUp, ActionLibrary.volumeDown)
        case .zoom:
            return (ActionLibrary.zoomIn, ActionLibrary.zoomOut)
        case .browserTabs:
            return (ActionLibrary.nextTab, ActionLibrary.previousTab)
        case .windows:
            return (ActionLibrary.nextWindow, ActionLibrary.previousWindow)
        case .timeline:
            return (ActionLibrary.arrowRight, ActionLibrary.arrowLeft)
        case .slides:
            return (ActionLibrary.arrowRight, ActionLibrary.arrowLeft)
        case .custom:
            return (ActionLibrary.arrowDown, ActionLibrary.arrowUp)
        }
    }
}

struct CrownBinding: Codable, Hashable, Sendable {
    var mode: CrownMode
    var clockwise: ActionDefinition
    var counterClockwise: ActionDefinition

    init(mode: CrownMode, clockwise: ActionDefinition? = nil, counterClockwise: ActionDefinition? = nil) {
        self.mode = mode
        let d = mode.defaultActions
        self.clockwise = clockwise ?? d.clockwise
        self.counterClockwise = counterClockwise ?? d.counterClockwise
    }
}

struct ActionButton: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var action: ActionDefinition

    init(id: UUID = UUID(), action: ActionDefinition) {
        self.id = id
        self.action = action
    }
}

struct ButtonPage: Codable, Hashable, Identifiable, Sendable {
    static let maxButtons = 6
    var id: UUID
    var name: String
    var buttons: [ActionButton]

    init(id: UUID = UUID(), name: String, buttons: [ActionButton]) {
        self.id = id
        self.name = name
        self.buttons = Array(buttons.prefix(Self.maxButtons))
    }
}

struct Profile: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var symbol: String
    var isBuiltIn: Bool
    /// Bundle identifiers of apps that automatically activate this profile.
    var appBundleIDs: [String]
    var crown: CrownBinding
    var buttonPages: [ButtonPage]
    var headGestures: [HeadGestureBinding]
    var wristGestures: [WristGestureBinding]

    init(id: UUID = UUID(), name: String, symbol: String, isBuiltIn: Bool = false, appBundleIDs: [String] = [],
         crown: CrownBinding, buttonPages: [ButtonPage], headGestures: [HeadGestureBinding], wristGestures: [WristGestureBinding] = []) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.isBuiltIn = isBuiltIn
        self.appBundleIDs = appBundleIDs
        self.crown = crown
        self.buttonPages = buttonPages
        self.headGestures = headGestures
        self.wristGestures = wristGestures
    }

    func button(withID id: UUID) -> ActionButton? {
        for page in buttonPages { if let b = page.buttons.first(where: { $0.id == id }) { return b } }
        return nil
    }

    func binding(for gesture: HeadGesture) -> HeadGestureBinding? {
        headGestures.first { $0.gesture == gesture }
    }

    func binding(for gesture: WristGesture) -> WristGestureBinding? {
        wristGestures.first { $0.gesture == gesture }
    }

    /// Returns a copy with fresh identifiers, suitable for duplication or import.
    func duplicated(named newName: String) -> Profile {
        var copy = self
        copy.id = UUID()
        copy.name = newName
        copy.isBuiltIn = false
        copy.appBundleIDs = []
        copy.buttonPages = buttonPages.map { page in
            ButtonPage(name: page.name, buttons: page.buttons.map { ActionButton(action: $0.action) })
        }
        return copy
    }
}

/// Portable JSON document for profile import/export.
struct ProfileExportDocument: Codable, Sendable {
    var format: String = "com.wristdeck.profiles"
    var version: Int = 1
    var exportedAt: Date
    var profiles: [Profile]
}
