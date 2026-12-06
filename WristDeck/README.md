# WristDeck

WristDeck turns an Apple Watch and motion-capable AirPods into input devices for a Mac.

- **WristDeck for macOS** — controller server, AirPods head-gesture recognition, action engine, profiles, dashboard and menu bar.
- **WristDeck for watchOS** — Digital Crown control, an Action Pad of programmable buttons, an experimental wrist-motion pointer, profile selection and pairing.

Everything runs locally. There is no iPhone app, cloud service, account, analytics or telemetry.

> **Verification status.** The code builds for macOS and watchOS (simulator and device architectures), and 114 automated tests pass. **Nothing in this repository has been tested on a real Apple Watch or real AirPods yet.** See [Documentation/HardwareTesting.md](Documentation/HardwareTesting.md) for the checklist.

---

## Requirements

| | |
|---|---|
| Mac | macOS 14 Sonoma or later |
| Watch | watchOS 10 or later (Apple Watch Series 4 or later) |
| Headphones (optional) | AirPods (3rd gen), AirPods Pro, AirPods Max or Beats with head tracking, connected **to the Mac** |
| Build tools | Xcode 16 or later (developed with Xcode 27.0, macOS/watchOS 27 SDKs) |
| Network | Watch and Mac on the same local network |

No third-party dependencies. XcodeGen is not required: the project uses Xcode's synchronised folders, so new files in `macOS/`, `watchOS/`, `Shared/` and `Tests/` are picked up automatically.

## Repository layout

```
WristDeck.xcodeproj      Targets: WristDeck (macOS), WristDeckWatch (watchOS), WristDeckTests
macOS/
  App/                   Entry point, composition root (AppEnvironment)
  Views/                 Dashboard pages, menu bar, onboarding
  ViewModels/            Sidebar navigation, action catalogue
  Services/              Device, AirPods motion, permissions, diagnostics, hotkey, simulator
  Input/                 Head gesture recognizer, synthetic motion, InputEventRouter
  Actions/               CGEvent posting, keyboard/mouse/scroll/media, app launcher, scripts
  Networking/            HTTP parser, NWListener server, API handler, pairing manager
  Profiles/              ProfileManager, built-in profiles, conflict detection
  Storage/               Settings and JSON file store
watchOS/
  App/  Views/  Input/  Motion/  Networking/
Shared/                  Compiled into both apps and the tests
  Models/                InputEvent, ActionDefinition, Profile, GestureDefinition, DeviceStatus
  Protocol/              Wire messages, pairing crypto, request signing, transport, errors
  Engine/                ControllerClient, EventOutbox, CrownInterpreter, WristPointerMapper
  Utilities/             Quaternion maths, coding, clocks, Keychain store
Tests/                   GestureTests, NetworkingTests, ActionTests, ProfileTests
Resources/               Info.plists and entitlements
Documentation/           Architecture, security model, hardware test plan
```

## Build and test

```bash
xcodebuild test -project WristDeck.xcodeproj -scheme WristDeck -destination 'platform=macOS'
```

```bash
xcodebuild build -project WristDeck.xcodeproj -scheme WristDeckWatch -destination 'generic/platform=watchOS Simulator' CODE_SIGNING_ALLOWED=NO
```

The test target compiles `Shared/` and `macOS/` directly (no host app), so tests never post real keyboard or mouse events. They use mock executors, synthetic motion and an in-process transport, plus one loopback test that runs the real Network-framework server against the real `URLSession` client on `127.0.0.1`.

## Install and run

### Mac app

1. Open `WristDeck.xcodeproj` in Xcode, select the **WristDeck** scheme and **My Mac**, and press Run.
   The Mac target is signed *to run locally* (ad hoc) so it builds without a developer account.
2. The setup guide opens on first launch. Grant **Accessibility** when asked (System Settings › Privacy & Security › Accessibility › WristDeck). Without it, keyboard, mouse, scroll and media actions fail with an explanatory error.
3. If macOS asks whether WristDeck may accept incoming network connections, choose **Allow**.
4. The menu bar icon shows whether controls are **armed**, **idle** or **paused**.

Ad-hoc builds change signature on every rebuild, so macOS may forget the Accessibility grant. Remove WristDeck from the Accessibility list and add it again. Signing the Mac target with your own team (Signing & Capabilities) avoids this.

### Watch app (real device)

The Watch app is a standalone, watch-only app. Your Watch must already be paired with your iPhone as usual, but no WristDeck iPhone app is needed.

1. In Xcode select the **WristDeckWatch** target › Signing & Capabilities, choose your **Team**, and change the bundle identifier if Xcode reports a conflict (for example `com.<you>.wristdeck.watch`).
2. On the Watch, enable Developer Mode (Settings › Privacy & Security › Developer Mode). The iPhone must be connected to the Mac, or the Watch reachable over the network, for Xcode to see it.
3. Select the **WristDeckWatch** scheme and your Watch as the destination, then Run. The first install can take several minutes.

### Pairing

1. Mac: **Apple Watch › Pair New Watch…** shows the Mac's IP address, port and a 6-digit code that is valid for 2 minutes and can be used once.
2. Watch: open WristDeck › Start, then enter the address, then the code.
3. Both devices show a 6-digit **verification code**. The Mac asks you to approve. Approve only if the codes match.
4. The Watch stores its credentials in the Keychain and reconnects automatically when the app opens.

Unpair on either side: Watch › Settings › Unpair, or Mac › Apple Watch › Unpair. **Reset All Pairings** removes every Watch.

## Using WristDeck

| Input | What it does |
|---|---|
| **Crown Control** (Watch) | Turn the Crown to scroll, change volume, zoom, switch tabs or windows, scrub timelines, move through slides, or trigger custom clockwise/counter-clockwise actions. The mode comes from the active profile. |
| **Action Pad** (Watch) | Pages of up to 6 buttons. Defaults: Play/Pause, Previous Tab, Next Tab, Screenshot, Terminal, Previous App. Buttons marked with a lock ask for confirmation on the Mac. |
| **Mouse Control** (Watch, experimental) | Calibrate a neutral wrist pose, then tilt to move the pointer (joystick-style velocity with dead zone, smoothing and drift correction). On-screen Click and Right-Click buttons, pause and recentre. |
| **Head gestures** (AirPods) | Nod → next tab, shake → previous tab, tilt left/right → previous/next desktop. Look up/down → volume is **experimental and off by default**. Gestures are off until you enable them. |

Profiles (General, Coding, Browser, Media, Creative, plus your own) switch automatically with the frontmost app's bundle identifier. Select a profile manually on the Mac or the Watch. Everything can be customised in **Profiles** and **Actions** without editing code, including recorded keyboard shortcuts, app launches, macros and allowlisted scripts.

### Safety

- **Pause All** button in the toolbar and menu bar, and a global hotkey (default **⌃⌥⌘.**), stop all execution immediately. The Watch can request a pause, but only the Mac can resume.
- Watch commands are authenticated (HMAC-SHA256), timestamped and replay-protected. Connections from non-local addresses are refused.
- The Watch only sends *what was pressed*. The Mac resolves that against its own configuration, and nothing received over the network is executed as code.
- Lock Screen and scripts always require confirmation on the Mac. Scripts must be added to a local allowlist first.
- Input is ignored while blocked apps (password managers by default) are frontmost.
- Cooldowns, a repeat guard, confidence thresholds and stale-event rejection prevent repeated or late commands.

## Permissions

| Permission | Why | Where |
|---|---|---|
| Accessibility (Mac) | Posting keyboard, mouse, scroll and media events | Privacy & Security › Accessibility |
| Motion & Fitness (Mac) | Headphone motion (`NSMotionUsageDescription`) | Asked on first tracking. Privacy & Security › Motion & Fitness |
| Incoming connections (Mac) | Watch → Mac HTTP | Firewall prompt / Network › Firewall |
| Local Network (Watch) | Reaching the Mac | Asked by watchOS when needed |

WristDeck never tries to bypass permission prompts. The Mac app is not sandboxed because the App Sandbox does not allow posting input events to other apps.

## Known limitations

- **Crown capture only works inside the WristDeck Watch app** while its Crown view is focused. watchOS does not allow apps to capture the Crown, side button or Double Tap system-wide.
- **Foreground only.** Streaming stops when the Watch app goes inactive. No workout sessions or other background tricks are used.
- **AirPods stem presses are not programmable** through public APIs. Head motion is used instead. AirPods battery level is not shown because it is not available through the APIs used here.
- **Transport is HTTP with authentication, not TLS.** Requests and responses are signed and replay-protected, but not encrypted: someone on your LAN can see which buttons you press (never secrets). See [Documentation/Security.md](Documentation/Security.md).
- **Watch networking routes are not guaranteed.** watchOS decides whether requests go over Wi-Fi or through the paired iPhone. Whether a Mac on the local network can be reached through the iPhone route must be verified on hardware.
- **Crown units are device-defined.** Sensitivity may need tuning per Watch model. Crown haptics come from the system detents.
- **Head-gesture axis conventions** (sign of pitch/roll for headphones) are assumed from `CMAttitude` and must be verified. *Swap left/right tilt* and *Invert up/down* settings exist for this.
- **Media keys and virtual-desktop switching** rely on standard macOS shortcuts (⌃← / ⌃→ for Spaces must be enabled in Keyboard Shortcuts › Mission Control).
- The pairing code is only 6 digits. The short-authentication-string comparison is what defeats an active attacker, so always compare the codes.
- Launch at login uses `SMAppService` and works best when the app is in `/Applications`.

## Documentation

- [Architecture](Documentation/Architecture.md)
- [Security model](Documentation/Security.md)
- [Hardware testing plan](Documentation/HardwareTesting.md)
