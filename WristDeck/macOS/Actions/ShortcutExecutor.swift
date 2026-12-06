import AppKit

/// A single concrete operation for the executor.
enum ExecutorOperation: Equatable, Sendable {
    case action(ActionDefinition)
    case scrollPixels(dx: Double, dy: Double)
    case scrollLines(dx: Int, dy: Int)
    case pointer(dx: Double, dy: Double)
    case click(MouseButtonKind)
    case recenterPointer

    var requiresAccessibility: Bool {
        switch self {
        case .action(let a): return a.kind.requiresAccessibility
        case .recenterPointer: return true
        default: return true
        }
    }
}

@MainActor
protocol ActionExecuting: AnyObject {
    func perform(_ operation: ExecutorOperation) async -> Result<Void, ActionError>
}

/// Executes locally defined actions using Core Graphics events and NSWorkspace.
@MainActor
final class ShortcutExecutor: ActionExecuting {
    private let keyboard: KeyboardController
    private let mouse: MouseController
    private let scroller: ScrollController
    private let media: MediaController
    private let apps: AppLauncher
    private let scripts: ScriptRunner
    private let isAccessibilityTrusted: () -> Bool
    private let scriptLookup: (UUID) -> ApprovedScript?
    var onPauseRequested: (() -> Void)?

    init(poster: EventPosting, apps: AppLauncher, scripts: ScriptRunner = ScriptRunner(),
         isAccessibilityTrusted: @escaping () -> Bool, scriptLookup: @escaping (UUID) -> ApprovedScript?) {
        keyboard = KeyboardController(poster: poster)
        mouse = MouseController(poster: poster)
        scroller = ScrollController(poster: poster)
        media = MediaController(poster: poster)
        self.apps = apps
        self.scripts = scripts
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.scriptLookup = scriptLookup
    }

    func perform(_ operation: ExecutorOperation) async -> Result<Void, ActionError> {
        if operation.requiresAccessibility && !isAccessibilityTrusted() {
            return .failure(.accessibilityRequired)
        }
        switch operation {
        case .action(let a): return await run(a.kind, depth: 0)
        case .scrollPixels(let dx, let dy): scroller.scroll(dx: dx, dy: dy)
        case .scrollLines(let dx, let dy): scroller.scrollLines(dx: dx, dy: dy)
        case .pointer(let dx, let dy): mouse.move(dx: dx, dy: dy)
        case .click(let b): mouse.click(b)
        case .recenterPointer: mouse.recenter()
        }
        return .success(())
    }

    private func run(_ kind: ActionKind, depth: Int) async -> Result<Void, ActionError> {
        if kind.requiresAccessibility && !isAccessibilityTrusted() { return .failure(.accessibilityRequired) }
        switch kind {
        case .none:
            return .success(())
        case .keyShortcut(let s):
            keyboard.press(s)
        case .keyRepeat(let s, let count):
            keyboard.press(s, times: count)
        case .scroll(let dx, let dy):
            scroller.scroll(dx: dx, dy: dy)
        case .mouseClick(let b):
            mouse.click(b)
        case .media(let m):
            media.press(m)
        case .system(let c):
            return await runSystem(c)
        case .launchApp(let id):
            return await apps.launch(bundleID: id)
        case .runScript(let id):
            guard let script = scriptLookup(id) else { return .failure(.scriptNotFound) }
            return await scripts.run(script)
        case .macro(let steps):
            guard depth < 3 else { return .failure(.unsupported("Macros may not nest more than three levels.")) }
            for step in steps.prefix(32) {
                let delay = Double(min(max(step.delayMs, 0), 5000)) / 1000
                if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                if case .failure(let e) = await run(step.action, depth: depth + 1) { return .failure(e) }
            }
        }
        return .success(())
    }

    private func runSystem(_ c: SystemCommand) async -> Result<Void, ActionError> {
        switch c {
        case .lockScreen:
            keyboard.press(KeyShortcut(VK.q, [.control, .command]))
        case .screenshot:
            keyboard.press(KeyShortcut(VK.three, [.command, .shift]))
        case .screenshotSelection:
            keyboard.press(KeyShortcut(VK.four, [.command, .shift]))
        case .showDesktop:
            return await apps.openMissionControl(showDesktop: true)
        case .missionControl:
            return await apps.openMissionControl(showDesktop: false)
        case .previousApp:
            return apps.activatePrevious()
        case .nextDesktop:
            keyboard.press(KeyShortcut(VK.right, [.control]))
        case .previousDesktop:
            keyboard.press(KeyShortcut(VK.left, [.control]))
        case .applicationWindows:
            keyboard.press(KeyShortcut(VK.down, [.control]))
        case .pauseAllInput:
            onPauseRequested?()
        }
        return .success(())
    }
}
