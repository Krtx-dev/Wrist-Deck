import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Observes the frontmost application (bundle identifier based) for profile switching.
@MainActor
final class ForegroundAppMonitor {
    private var observer: NSObjectProtocol?
    var onChange: ((String?, String?) -> Void)?

    func start() {
        report(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                     object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.report(app) }
        }
    }

    private func report(_ app: NSRunningApplication?) {
        // Ignore WristDeck itself so opening the dashboard does not change the active profile.
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        onChange?(app.bundleIdentifier, app.localizedName)
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}

/// System-wide emergency pause hotkey using the public Carbon `RegisterEventHotKey` API.
/// It does not require Accessibility permission and does not monitor other keystrokes.
@MainActor
final class EmergencyHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    var onTrigger: (() -> Void)?
    private(set) var registeredShortcut: KeyShortcut?
    private(set) var lastError: String?

    private static var current: EmergencyHotKey?

    func register(_ shortcut: KeyShortcut) {
        unregister()
        EmergencyHotKey.current = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { MainActor.assumeIsolated { EmergencyHotKey.current?.onTrigger?() } }
            return noErr
        }, 1, &spec, nil, &handlerRef)
        guard status == noErr else { lastError = "Could not install hotkey handler (\(status))."; return }

        var mods: UInt32 = 0
        if shortcut.modifiers.contains(.command) { mods |= UInt32(cmdKey) }
        if shortcut.modifiers.contains(.option) { mods |= UInt32(optionKey) }
        if shortcut.modifiers.contains(.control) { mods |= UInt32(controlKey) }
        if shortcut.modifiers.contains(.shift) { mods |= UInt32(shiftKey) }
        let id = EventHotKeyID(signature: OSType(0x5744_4B59), id: 1) // 'WDKY'
        let reg = RegisterEventHotKey(UInt32(shortcut.keyCode), mods, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if reg == noErr {
            registeredShortcut = shortcut
            lastError = nil
        } else {
            lastError = "The shortcut \(shortcut.displayString) is already in use (\(reg))."
        }
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
        hotKeyRef = nil
        handlerRef = nil
        registeredShortcut = nil
    }
}

/// Launch at login via `SMAppService` (macOS 13+).
@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "Enabled"
        case .notRegistered: return "Off"
        case .requiresApproval: return "Requires approval in System Settings › General › Login Items"
        case .notFound: return "Unavailable for this build location"
        @unknown default: return "Unknown"
        }
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
        } else {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
        }
    }
}

/// Confirmation and approval dialogs using `NSAlert`.
@MainActor
final class AlertConfirmationPresenter: ConfirmationPresenting {
    func confirm(title: String, message: String, confirmTitle: String) async -> Bool {
        await withCheckedContinuation { cont in
            // Defer so the alert's modal loop never runs inside the caller's stack frame.
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = title
                alert.informativeText = message
                alert.alertStyle = .warning
                alert.addButton(withTitle: confirmTitle)
                alert.addButton(withTitle: "Cancel")
                let response = alert.runModal()
                cont.resume(returning: response == .alertFirstButtonReturn)
            }
        }
    }
}
