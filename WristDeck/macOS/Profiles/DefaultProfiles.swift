import Foundation

/// The built-in profiles. They have stable identifiers so app assignments and the default
/// profile setting survive restarts; users may edit them or reset them to these defaults.
enum DefaultProfiles {
    static let generalID = UUID(stableKey: "profile.general")
    static let codingID = UUID(stableKey: "profile.coding")
    static let browserID = UUID(stableKey: "profile.browser")
    static let mediaID = UUID(stableKey: "profile.media")
    static let creativeID = UUID(stableKey: "profile.creative")

    private static func button(_ key: String, _ action: ActionDefinition) -> ActionButton {
        ActionButton(id: UUID(stableKey: "button.\(key)"), action: action)
    }

    private static func gestures(nod: ActionDefinition, shake: ActionDefinition,
                                 tiltLeft: ActionDefinition = ActionLibrary.previousDesktop,
                                 tiltRight: ActionDefinition = ActionLibrary.nextDesktop,
                                 up: ActionDefinition = ActionLibrary.volumeUp,
                                 down: ActionDefinition = ActionLibrary.volumeDown) -> [HeadGestureBinding] {
        [
            HeadGestureBinding(gesture: .nod, isEnabled: true, action: nod),
            HeadGestureBinding(gesture: .shake, isEnabled: true, action: shake),
            HeadGestureBinding(gesture: .tiltLeft, isEnabled: true, action: tiltLeft),
            HeadGestureBinding(gesture: .tiltRight, isEnabled: true, action: tiltRight),
            HeadGestureBinding(gesture: .lookUp, isEnabled: false, action: up),
            HeadGestureBinding(gesture: .lookDown, isEnabled: false, action: down),
        ]
    }

    private static let wrist: [WristGestureBinding] = [
        WristGestureBinding(gesture: .flickUp, isEnabled: false, action: ActionLibrary.nextTab),
        WristGestureBinding(gesture: .flickDown, isEnabled: false, action: ActionLibrary.previousTab),
    ]

    static var general: Profile {
        Profile(id: generalID, name: "General", symbol: "circle.grid.2x2", isBuiltIn: true,
                crown: CrownBinding(mode: .verticalScroll),
                buttonPages: [
                    ButtonPage(id: UUID(stableKey: "page.general.1"), name: "Common", buttons: [
                        button("general.playpause", ActionLibrary.playPause),
                        button("general.prevtab", ActionLibrary.previousTab),
                        button("general.nexttab", ActionLibrary.nextTab),
                        button("general.screenshot", ActionLibrary.screenshot),
                        button("general.terminal", ActionLibrary.openTerminal),
                        button("general.prevapp", ActionLibrary.previousApp),
                    ]),
                    ButtonPage(id: UUID(stableKey: "page.general.2"), name: "System", buttons: [
                        button("general.mission", ActionLibrary.missionControl),
                        button("general.desktop", ActionLibrary.showDesktop),
                        button("general.mute", ActionLibrary.mute),
                        button("general.prevdesk", ActionLibrary.previousDesktop),
                        button("general.nextdesk", ActionLibrary.nextDesktop),
                        button("general.lock", ActionLibrary.lockScreen),
                    ]),
                ],
                headGestures: gestures(nod: ActionLibrary.nextTab, shake: ActionLibrary.previousTab),
                wristGestures: wrist)
    }

    static var coding: Profile {
        Profile(id: codingID, name: "Coding", symbol: "chevron.left.forwardslash.chevron.right", isBuiltIn: true,
                appBundleIDs: ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.apple.Terminal", "com.googlecode.iterm2", "dev.zed.Zed"],
                crown: CrownBinding(mode: .verticalScroll),
                buttonPages: [
                    ButtonPage(id: UUID(stableKey: "page.coding.1"), name: "Tools", buttons: [
                        button("coding.terminal", ActionLibrary.openTerminal),
                        button("coding.xcode", ActionLibrary.openXcode),
                        button("coding.vscode", ActionLibrary.openVSCode),
                        button("coding.screenshot", ActionLibrary.screenshotSelection),
                        button("coding.build", ActionLibrary.xcodeBuild),
                        button("coding.run", ActionLibrary.xcodeRun),
                    ]),
                    ButtonPage(id: UUID(stableKey: "page.coding.2"), name: "Editor", buttons: [
                        button("coding.palette", ActionLibrary.commandPalette),
                        button("coding.toggleterm", ActionLibrary.toggleTerminalPanel),
                        button("coding.save", ActionLibrary.save),
                        button("coding.undo", ActionLibrary.undo),
                        button("coding.redo", ActionLibrary.redo),
                        button("coding.prevapp", ActionLibrary.previousApp),
                    ]),
                ],
                headGestures: gestures(nod: ActionLibrary.nextTab, shake: ActionLibrary.previousTab),
                wristGestures: wrist)
    }

    static var browser: Profile {
        Profile(id: browserID, name: "Browser", symbol: "safari", isBuiltIn: true,
                appBundleIDs: ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser", "com.microsoft.edgemac", "com.brave.Browser"],
                crown: CrownBinding(mode: .verticalScroll),
                buttonPages: [
                    ButtonPage(id: UUID(stableKey: "page.browser.1"), name: "Navigate", buttons: [
                        button("browser.back", ActionLibrary.back),
                        button("browser.forward", ActionLibrary.forward),
                        button("browser.reload", ActionLibrary.reload),
                        button("browser.prevtab", ActionLibrary.previousTab),
                        button("browser.nexttab", ActionLibrary.nextTab),
                        button("browser.newtab", ActionLibrary.newTab),
                    ]),
                ],
                headGestures: gestures(nod: ActionLibrary.nextTab, shake: ActionLibrary.previousTab),
                wristGestures: wrist)
    }

    static var media: Profile {
        Profile(id: mediaID, name: "Media", symbol: "play.rectangle", isBuiltIn: true,
                appBundleIDs: ["com.apple.Music", "com.spotify.client", "com.apple.TV", "com.apple.podcasts", "org.videolan.vlc", "com.apple.QuickTimePlayerX"],
                crown: CrownBinding(mode: .volume),
                buttonPages: [
                    ButtonPage(id: UUID(stableKey: "page.media.1"), name: "Playback", buttons: [
                        button("media.previous", ActionLibrary.previousTrack),
                        button("media.playpause", ActionLibrary.playPause),
                        button("media.next", ActionLibrary.nextTrack),
                        button("media.voldown", ActionLibrary.volumeDown),
                        button("media.mute", ActionLibrary.mute),
                        button("media.volup", ActionLibrary.volumeUp),
                    ]),
                ],
                headGestures: gestures(nod: ActionLibrary.playPause, shake: ActionLibrary.nextTrack,
                                       tiltLeft: ActionLibrary.previousTrack, tiltRight: ActionLibrary.nextTrack),
                wristGestures: wrist)
    }

    static var creative: Profile {
        Profile(id: creativeID, name: "Creative", symbol: "paintbrush.pointed", isBuiltIn: true,
                appBundleIDs: ["com.apple.FinalCut", "com.apple.iMovieApp", "com.adobe.PremierePro", "com.blackmagic-design.DaVinciResolve",
                               "com.figma.Desktop", "com.apple.Keynote", "com.pixelmatorteam.pixelmator.x"],
                crown: CrownBinding(mode: .timeline),
                buttonPages: [
                    ButtonPage(id: UUID(stableKey: "page.creative.1"), name: "Edit", buttons: [
                        button("creative.playpause", ActionLibrary.space),
                        button("creative.undo", ActionLibrary.undo),
                        button("creative.redo", ActionLibrary.redo),
                        button("creative.zoomout", ActionLibrary.zoomOut),
                        button("creative.zoomin", ActionLibrary.zoomIn),
                        button("creative.save", ActionLibrary.save),
                    ]),
                ],
                headGestures: gestures(nod: ActionLibrary.arrowRight, shake: ActionLibrary.arrowLeft),
                wristGestures: wrist)
    }

    static var all: [Profile] { [general, coding, browser, media, creative] }

    static func builtIn(id: UUID) -> Profile? { all.first { $0.id == id } }
}
