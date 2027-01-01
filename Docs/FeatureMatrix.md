# Feature verification matrix

Last updated 24 December 2026.

**Status:** *Verified on hardware* · *Simulator-tested* · *Awaiting hardware* (implemented, not yet proven on the real device) · *Experimental* · *Unsupported*

"Test" means automated tests in WristDeckCore, which use synthetic motion and a real local network connection. They don't replace the hardware check.

| Feature | Device | Apple API | Permission | Built | Test | Simulator | Hardware | Status and limits |
|---|---|---|---|---|---|---|---|---|
| Mac app, settings, profiles | Mac | SwiftUI, AppKit | None | Yes | Yes | n/a | Opened, all screens viewed | Verified on hardware |
| Demo presentation, in-app buttons | Mac | SwiftUI | None | Yes | No | n/a | Yes | Verified on hardware |
| Simulated motion in Motion Lab | Mac | SceneKit | None | Yes | Yes | n/a | Yes | Verified on hardware. Never controls the Mac |
| iPhone app installs and opens | iPhone | n/a | Developer trust | Yes | No | No | Yes | Verified on hardware |
| Secure pairing, first version | iPhone, Mac | Network, CryptoKit, Keychain | Local Network | Yes | Yes | No | Yes | Verified on hardware. Replaced by the row below |
| Hardened pairing and link (typed code) | iPhone, Mac | Network, CryptoKit, Keychain | Local Network | Yes | Yes | Yes | No | Simulator-tested |
| Face ID lock | iPhone | LocalAuthentication | Face ID | Yes | No | Yes | No | Simulator-tested |
| Block input while the Mac is locked, or into password fields | Mac | NSWorkspace, Carbon | None | Yes | No | n/a | No | Awaiting hardware |
| Resume only at the Mac after a stop there | Mac, iPhone, Watch | n/a | None | Yes | No | Yes | No | Simulator-tested |
| Watch app screens and link through iPhone | Watch | WatchConnectivity | None | Yes | No | Yes | No | Simulator-tested |
| Automatic reconnect | iPhone, Mac | Network, Keychain | Local Network | Yes | Yes | No | Yes, once | Verified on hardware |
| Live iPhone motion on the Mac | iPhone | Core Motion | Motion | Yes | Yes | No | Yes, 50 samples a second | Verified on hardware |
| Trackpad pointer movement | iPhone, Mac | CGEvent | Accessibility | Yes | Partly | No | Yes | Verified on hardware |
| Click, scroll and drag | iPhone, Mac | CGEvent | Accessibility | Yes | Partly | No | No | Awaiting hardware |
| Keyboard and shortcuts | iPhone, Mac | CGEvent | Accessibility | Yes | Partly | No | No | Awaiting hardware |
| Slide remote and timer | iPhone, Watch | CGEvent | Accessibility | Yes | Partly | No | No | Awaiting hardware. Keynote and PowerPoint are not installed on the test Mac |
| Media keys and volume | Mac | NSEvent, Core Audio | Accessibility for keys | Yes | No | n/a | No | Awaiting hardware |
| Track name | Mac | Apple events | Automation | Yes | No | n/a | No | Awaiting hardware. Music and Spotify only |
| Window arrangement | Mac | Accessibility | Accessibility | Yes | No | n/a | No | Awaiting hardware |
| Wrist pointer | Watch | Core Motion | Motion | Yes | Yes | No | No | Awaiting hardware |
| Wrist gestures | Watch | Core Motion | Motion | Yes | Yes | No | No | Awaiting hardware. Thresholds not tuned on a real wrist |
| Digital Crown | Watch | SwiftUI | None | Yes | No | No | No | Awaiting hardware |
| Double Tap | Watch | handGestureShortcut | None | Yes | No | No | No | Awaiting hardware. Supported models only |
| Keep Motion Running | Watch | HKWorkoutSession | Health | Yes | No | No | No | Awaiting hardware. Off by default |
| Haptics | Watch, iPhone | WatchKit, UIKit | None | Yes | No | No | No | Awaiting hardware |
| Head gestures | AirPods | CMHeadphoneMotionManager | Motion | Yes | Yes | No | No | Awaiting hardware |
| Pointer steered by head | AirPods | CMHeadphoneMotionManager | Motion | Yes | Yes | No | No | Experimental |
| Learn from Examples | All | n/a | None | Yes | Yes | No | No | Experimental. Statistics, not machine learning |
| Action sequences | Mac | n/a | Depends on step | Yes | Yes | n/a | No | Awaiting hardware |
| Emergency stop | Mac | RegisterEventHotKey | None | Yes | Yes | n/a | No | Awaiting hardware |
| Watch directly to Mac, without iPhone | Watch | n/a | n/a | No | No | No | No | Unsupported by watchOS |
| Shell commands, money or trades | n/a | n/a | n/a | No | No | No | No | Left out on purpose |

Latency is measured live and shown on the iPhone and in Activity > Developer details. Two readings on the iPhone 17 over the test network showed round trips of 27 ms and 128 ms. That is too few to quote as typical.
