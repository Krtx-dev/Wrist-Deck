import Foundation
import CryptoKit

extension UUID {
    /// Deterministic UUID derived from a string key, so built-in library actions keep
    /// stable identifiers across launches and exports.
    init(stableKey: String) {
        let digest = SHA256.hash(data: Data("wristdeck.action.\(stableKey)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5-style
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        self = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// Built-in action library. Users can assign any of these without editing code,
/// and create custom actions (shortcuts, app launches, scripts, macros) on the Mac.
enum ActionLibrary {
    private static func make(_ key: String, _ name: String, _ symbol: String, _ kind: ActionKind, confirm: Bool = false) -> ActionDefinition {
        ActionDefinition(id: UUID(stableKey: key), name: name, symbol: symbol, kind: kind, requiresConfirmation: confirm)
    }

    // Keyboard / navigation
    static let nextTab = make("next-tab", "Next Tab", "arrow.right.square", .keyShortcut(KeyShortcut(VK.rightBracket, [.command, .shift])))
    static let previousTab = make("previous-tab", "Previous Tab", "arrow.left.square", .keyShortcut(KeyShortcut(VK.leftBracket, [.command, .shift])))
    static let newTab = make("new-tab", "New Tab", "plus.square.on.square", .keyShortcut(KeyShortcut(VK.t, [.command])))
    static let back = make("back", "Back", "chevron.backward", .keyShortcut(KeyShortcut(VK.leftBracket, [.command])))
    static let forward = make("forward", "Forward", "chevron.forward", .keyShortcut(KeyShortcut(VK.rightBracket, [.command])))
    static let reload = make("reload", "Reload", "arrow.clockwise", .keyShortcut(KeyShortcut(VK.r, [.command])))
    static let zoomIn = make("zoom-in", "Zoom In", "plus.magnifyingglass", .keyShortcut(KeyShortcut(VK.equal, [.command])))
    static let zoomOut = make("zoom-out", "Zoom Out", "minus.magnifyingglass", .keyShortcut(KeyShortcut(VK.minus, [.command])))
    static let nextWindow = make("next-window", "Next Window", "macwindow.on.rectangle", .keyShortcut(KeyShortcut(VK.grave, [.command])))
    static let previousWindow = make("previous-window", "Previous Window", "macwindow", .keyShortcut(KeyShortcut(VK.grave, [.command, .shift])))
    static let arrowLeft = make("arrow-left", "Left Arrow", "arrow.left", .keyShortcut(KeyShortcut(VK.left)))
    static let arrowRight = make("arrow-right", "Right Arrow", "arrow.right", .keyShortcut(KeyShortcut(VK.right)))
    static let arrowUp = make("arrow-up", "Up Arrow", "arrow.up", .keyShortcut(KeyShortcut(VK.up)))
    static let arrowDown = make("arrow-down", "Down Arrow", "arrow.down", .keyShortcut(KeyShortcut(VK.down)))
    static let space = make("space", "Space", "space", .keyShortcut(KeyShortcut(VK.space)))
    static let escape = make("escape", "Escape", "escape", .keyShortcut(KeyShortcut(VK.escape)))
    static let returnKey = make("return", "Return", "return", .keyShortcut(KeyShortcut(VK.returnKey)))
    static let undo = make("undo", "Undo", "arrow.uturn.backward", .keyShortcut(KeyShortcut(0x06, [.command])))
    static let redo = make("redo", "Redo", "arrow.uturn.forward", .keyShortcut(KeyShortcut(0x06, [.command, .shift])))
    static let save = make("save", "Save", "square.and.arrow.down", .keyShortcut(KeyShortcut(0x01, [.command])))
    static let pageDown = make("page-down", "Page Down", "arrow.down.to.line", .keyShortcut(KeyShortcut(VK.pageDown)))
    static let pageUp = make("page-up", "Page Up", "arrow.up.to.line", .keyShortcut(KeyShortcut(VK.pageUp)))

    // Mouse
    static let leftClick = make("left-click", "Left Click", "cursorarrow.click", .mouseClick(.left))
    static let rightClick = make("right-click", "Right Click", "cursorarrow.click.2", .mouseClick(.right))
    static let scrollDown = make("scroll-down", "Scroll Down", "arrow.down.circle", .scroll(dx: 0, dy: -120))
    static let scrollUp = make("scroll-up", "Scroll Up", "arrow.up.circle", .scroll(dx: 0, dy: 120))

    // Media
    static let playPause = make("play-pause", "Play / Pause", "playpause.fill", .media(.playPause))
    static let nextTrack = make("next-track", "Next Track", "forward.fill", .media(.nextTrack))
    static let previousTrack = make("previous-track", "Previous Track", "backward.fill", .media(.previousTrack))
    static let volumeUp = make("volume-up", "Volume Up", "speaker.plus", .media(.volumeUp))
    static let volumeDown = make("volume-down", "Volume Down", "speaker.minus", .media(.volumeDown))
    static let mute = make("mute", "Mute", "speaker.slash", .media(.mute))

    // System
    static let lockScreen = make("lock-screen", "Lock Screen", "lock", .system(.lockScreen))
    static let screenshot = make("screenshot", "Screenshot", "camera.viewfinder", .system(.screenshot))
    static let screenshotSelection = make("screenshot-selection", "Screenshot Selection", "crop", .system(.screenshotSelection))
    static let showDesktop = make("show-desktop", "Show Desktop", "menubar.dock.rectangle", .system(.showDesktop))
    static let missionControl = make("mission-control", "Mission Control", "rectangle.3.group", .system(.missionControl))
    static let previousApp = make("previous-app", "Previous App", "arrow.uturn.left.square", .system(.previousApp))
    static let nextDesktop = make("next-desktop", "Next Desktop", "rectangle.righthalf.inset.filled.arrow.right", .system(.nextDesktop))
    static let previousDesktop = make("previous-desktop", "Previous Desktop", "rectangle.lefthalf.inset.filled.arrow.left", .system(.previousDesktop))
    static let appWindows = make("app-windows", "App Exposé", "uiwindow.split.2x1", .system(.applicationWindows))
    static let pauseAll = make("pause-all", "Pause All Input", "pause.circle", .system(.pauseAllInput))

    // Apps / developer
    static let openTerminal = make("open-terminal", "Terminal", "terminal", .launchApp(bundleID: "com.apple.Terminal"))
    static let openXcode = make("open-xcode", "Xcode", "hammer", .launchApp(bundleID: "com.apple.dt.Xcode"))
    static let openVSCode = make("open-vscode", "VS Code", "chevron.left.forwardslash.chevron.right", .launchApp(bundleID: "com.microsoft.VSCode"))
    static let openSafari = make("open-safari", "Safari", "safari", .launchApp(bundleID: "com.apple.Safari"))
    static let openFinder = make("open-finder", "Finder", "folder", .launchApp(bundleID: "com.apple.finder"))
    static let xcodeBuild = make("xcode-build", "Build (⌘B)", "hammer.fill", .keyShortcut(KeyShortcut(0x0B, [.command])))
    static let xcodeRun = make("xcode-run", "Run (⌘R)", "play.fill", .keyShortcut(KeyShortcut(VK.r, [.command])))
    static let commandPalette = make("command-palette", "Command Palette", "command", .keyShortcut(KeyShortcut(VK.p, [.command, .shift])))
    static let toggleTerminalPanel = make("toggle-terminal", "Toggle Terminal Panel", "rectangle.bottomhalf.inset.filled", .keyShortcut(KeyShortcut(VK.grave, [.control])))

    static let all: [ActionDefinition] = [
        nextTab, previousTab, newTab, back, forward, reload, zoomIn, zoomOut, nextWindow, previousWindow,
        arrowLeft, arrowRight, arrowUp, arrowDown, pageUp, pageDown, space, escape, returnKey, undo, redo, save,
        leftClick, rightClick, scrollUp, scrollDown,
        playPause, nextTrack, previousTrack, volumeUp, volumeDown, mute,
        lockScreen, screenshot, screenshotSelection, showDesktop, missionControl, previousApp, nextDesktop, previousDesktop, appWindows, pauseAll,
        openTerminal, openXcode, openVSCode, openSafari, openFinder, xcodeBuild, xcodeRun, commandPalette, toggleTerminalPanel,
    ]

    static func action(withID id: UUID) -> ActionDefinition? { all.first { $0.id == id } }
}
