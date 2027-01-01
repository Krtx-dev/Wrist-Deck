# Architecture

```
Apple Watch --WatchConnectivity--> iPhone --encrypted TCP--> Mac
AirPods ----Core Motion----------> Mac (or iPhone, then Mac)
```

watchOS doesn't let ordinary apps open network connections to a Mac, so Watch input always passes through the iPhone.

## Core package
`WristDeckCore` holds everything that can be tested without hardware. It has no user interface.

| Area | Role |
|---|---|
| Motion | Orientation, filters, calibration, air-mouse movement, labelled synthetic motion |
| Gestures | Threshold and state-machine recognisers for 18 gestures, conflict checks, learning from examples |
| Actions | The complete list of things WristDeck can do, with validation |
| Config | Profiles, preferences, saving, migration, import and export |
| Control | `ControlEngine`, which turns input into effects and enforces the safety rules |
| Transport | Framing, handshake, encryption, discovery, reconnection |

Gesture recognition is **not machine learning**. "Learn from Examples" measures your own movements and adjusts the thresholds.

## Mac app
`InputHub` runs the engine on its own serial queue, so pointer movement never waits for the interface. `InputInjector` is the only code that posts events to macOS. `AppModel` holds the interface state.

## Pointer movement
The change in pointing direction between samples moves the pointer, so a lost sample delays movement instead of losing it. Pitch and roll come from gravity. Yaw comes from the gyroscope and drifts slowly, which matters little for relative movement. Recenter resets it. A One Euro filter, a soft dead zone and an acceleration curve shape the feel.

## Connection and pairing
- Discovery uses Bonjour (`_wristdeck._tcp`), including peer-to-peer Wi-Fi.
- Each session makes fresh X25519 keys. HKDF derives a key for each direction, and ChaCha20-Poly1305 encrypts every message with a counter that rejects replays.
- Pairing commits to a key before revealing it. The person types the iPhone's six-digit code into the Mac. A mismatch means someone may be in the middle.
- The pairing secret is kept in the Keychain on both devices and never sent. Reconnecting proves both sides hold it.
- Names and identifiers travel only inside the encrypted channel.

See [Security.md](Security.md) for threats, checks and limits.

The design uses Apple CryptoKit primitives but the protocol is custom and **has not been independently audited**.

## Safety rules
- Control-Option-Escape stops everything from any app, even without Accessibility access.
- Motion does nothing while the mode is Off or WristDeck is paused.
- Motion older than 0.25 seconds is ignored. A held button is released after 1.5 seconds of silence or when its device disconnects.
- Simulated motion is labelled and can never move the pointer or run an action.
- There is no shell-command action. Actions that could lose work ask for confirmation.
- No analytics, no cloud service. Text sent from the iPhone keyboard is not logged.
