import AppKit
import CoreGraphics

enum ActionError: Error, Equatable, Sendable {
    case accessibilityRequired
    case appNotFound(String)
    case scriptNotFound
    case scriptNotApproved
    case scriptFailed(Int32)
    case cancelledByUser
    case unsupported(String)
    case paused

    var message: String {
        switch self {
        case .accessibilityRequired:
            return "Accessibility permission is required. Open System Settings › Privacy & Security › Accessibility and enable WristDeck."
        case .appNotFound(let id): return "No application with bundle identifier \(id) is installed."
        case .scriptNotFound: return "The script is no longer in the allowlist."
        case .scriptNotApproved: return "The script has not been approved in WristDeck › Actions › Scripts."
        case .scriptFailed(let code): return "The script exited with status \(code)."
        case .cancelledByUser: return "Cancelled on the Mac."
        case .unsupported(let s): return s
        case .paused: return "WristDeck is paused."
        }
    }
}

final class KeyboardController {
    private let poster: EventPosting
    init(poster: EventPosting) { self.poster = poster }

    func press(_ shortcut: KeyShortcut) { poster.postKey(shortcut) }

    func press(_ shortcut: KeyShortcut, times: Int) {
        for _ in 0..<min(max(times, 1), 20) { poster.postKey(shortcut) }
    }
}

final class MouseController {
    private let poster: EventPosting
    init(poster: EventPosting) { self.poster = poster }

    func move(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        // Bound a single update so a corrupt or coalesced event cannot fling the cursor.
        poster.moveCursor(dx: dx.clamped(-400, 400), dy: dy.clamped(-400, 400))
    }

    func click(_ button: MouseButtonKind) { poster.click(button) }

    /// Moves the pointer to the centre of the main display.
    func recenter() {
        let b = CGDisplayBounds(CGMainDisplayID())
        poster.setCursor(to: CGPoint(x: b.midX, y: b.midY))
    }
}

final class ScrollController {
    private let poster: EventPosting
    private var residualX: Double = 0
    private var residualY: Double = 0
    init(poster: EventPosting) { self.poster = poster }

    /// Pixel scrolling; fractional remainders are carried over so slow Crown motion still scrolls.
    func scroll(dx: Double, dy: Double) {
        residualX += dx.clamped(-4000, 4000)
        residualY += dy.clamped(-4000, 4000)
        let ix = Int32(residualX.rounded(.towardZero))
        let iy = Int32(residualY.rounded(.towardZero))
        residualX -= Double(ix)
        residualY -= Double(iy)
        poster.postScroll(dx: ix, dy: iy, unit: .pixel)
    }

    func scrollLines(dx: Int, dy: Int) {
        poster.postScroll(dx: Int32(dx.clamped(-50, 50)), dy: Int32(dy.clamped(-50, 50)), unit: .line)
    }
}

private extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}

final class MediaController {
    private let poster: EventPosting
    init(poster: EventPosting) { self.poster = poster }
    func press(_ key: MediaKey) { poster.postMediaKey(key) }
}

/// Launches/activates applications and tracks the previously active app.
@MainActor
final class AppLauncher {
    private(set) var previousApp: NSRunningApplication?
    private var currentApp: NSRunningApplication?
    private var observer: NSObjectProtocol?

    init() {
        currentApp = NSWorkspace.shared.frontmostApplication
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                     object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if app.bundleIdentifier == Bundle.main.bundleIdentifier { return }
                if app != self.currentApp {
                    self.previousApp = self.currentApp
                    self.currentApp = app
                }
            }
        }
    }

    func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    func launch(bundleID: String) async -> Result<Void, ActionError> {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return .failure(.appNotFound(bundleID))
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            return .success(())
        } catch {
            return .failure(.unsupported("Could not open \(url.lastPathComponent): \(error.localizedDescription)"))
        }
    }

    func activatePrevious() -> Result<Void, ActionError> {
        guard let app = previousApp, !app.isTerminated else {
            return .failure(.unsupported("No previous application recorded yet."))
        }
        app.activate()
        return .success(())
    }

    /// Opens Mission Control. Passing "1" as the argument shows the desktop instead.
    func openMissionControl(showDesktop: Bool) async -> Result<Void, ActionError> {
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        guard FileManager.default.fileExists(atPath: url.path) else { return .failure(.unsupported("Mission Control is unavailable.")) }
        let config = NSWorkspace.OpenConfiguration()
        if showDesktop { config.arguments = ["1"] }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            return .success(())
        } catch {
            return .failure(.unsupported(error.localizedDescription))
        }
    }
}

/// An explicitly approved local script. Only scripts in this allowlist can run, by ID.
struct ApprovedScript: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var path: String
    var arguments: [String]
    var confirmEachRun: Bool
    var approvedAt: Date
}

/// Runs allowlisted scripts directly via `Process` (no shell, no string interpolation).
final class ScriptRunner {
    func run(_ script: ApprovedScript) async -> Result<Void, ActionError> {
        let url = URL(fileURLWithPath: script.path)
        guard FileManager.default.isExecutableFile(atPath: url.path) else { return .failure(.scriptNotFound) }
        return await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = url
            p.arguments = script.arguments
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { proc in
                cont.resume(returning: proc.terminationStatus == 0 ? .success(()) : .failure(.scriptFailed(proc.terminationStatus)))
            }
            do { try p.run() } catch {
                p.terminationHandler = nil
                cont.resume(returning: .failure(.scriptFailed(-1)))
            }
        }
    }
}
