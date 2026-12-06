# Architecture

WristDeck keeps four concerns apart: **sensor collection → gesture detection → action mapping → action execution**. Each stage is a separate type with injected dependencies, so it can be tested on its own.

```
 Apple Watch (watchOS app)                         Mac (macOS app)
 ──────────────────────────                        ─────────────────────────────────────────────
 Digital Crown ─▶ CrownInputController ─┐          WatchHTTPServer (NWListener, HTTP/1.1)
 Action Pad buttons ────────────────────┤                    │
 CMMotionManager ─▶ WatchMotionService  │  signed  APIHandler ── PairingManager (auth, replay)
   └▶ WristPointerMapper / flicks ──────┤  HTTP    │
                                        ▼  (URL-   ▼
                         ControllerClient ───────▶ DeviceManager (ControllerBackend)
                         EventOutbox (coalescing)  │
                                                   ▼
 AirPods ─▶ CMHeadphoneMotionManager ─▶ AirPodsMotionService ─▶ HeadGestureRecognizer
                                                   │               (HeadCalibrator)
                                                   ▼
                                         InputEventRouter ◀── ProfileManager (bundle-ID based)
                                           │  pause · source enablement · dedupe · staleness
                                           │  app blocklist · confidence · repeat guard
                                           │  confirmation (sensitive actions)
                                           ▼
                                         ShortcutExecutor ─▶ Keyboard/Mouse/Scroll/Media
                                                             AppLauncher · ScriptRunner
                                                             (CGEvent / NSWorkspace / Process)
```

## Components

### Shared (`Shared/`)
| Type | Role |
|---|---|
| `InputEvent`, `InputPayload` | Typed input: Crown delta, button ID, pointer delta, click, head/wrist gesture, control. Payloads describe *what the user did*, never what to execute. |
| `ActionDefinition`, `ActionKind` | Locally defined actions. The only executable vocabulary. |
| `Profile`, `CrownBinding`, `ButtonPage`, `HeadGestureBinding` | Mapping of inputs to actions, with app bundle-ID assignment. |
| `ProtocolVersion`, `PairingMessages`, `TransportErrors` | Versioned JSON wire protocol. |
| `PairingCrypto`, `RequestSigner` | X25519 key agreement, HKDF, SAS, HMAC request/response signing. |
| `ControllerClient` | Watch-side actor: pairing, hello/clock sync, event batches, acknowledgements, heartbeat, backoff reconnection, auth-failure lockout. Platform-neutral so it is tested on macOS. |
| `EventOutbox` | Bounded queue that coalesces Crown and pointer deltas, drops stale input and retries only discrete events. |
| `CrownInterpreter` | Mac-side mapping of Crown deltas to pixels, lines or discrete steps (sensitivity, reversal, acceleration, step size, cooldown, burst cap). |
| `WristPointerMapper`, `WatchGestureRecognizer` | Joystick-style pointer velocity from wrist tilt (dead zone, curve, smoothing, drift correction), and flick detection. |
| `Quaternion` | Orientation maths using the `CMAttitude` Euler convention, used for calibration and relative pose. |

### macOS
| Type | Role |
|---|---|
| `AppEnvironment` | Composition root. Builds real services once and wires them together. |
| `WatchHTTPServer` | Network-framework TCP listener with a strict, bounded HTTP/1.1 parser (`HTTPParser`). Keep-alive, idle timeout, connection cap, port fallback. |
| `APIHandler` | Socket-independent request routing. Local-address policy, rate limiting, response signing. |
| `PairingManager` (actor) | Pairing codes (single use, 2 min, 5 attempts), pending approvals, device records, signature/timestamp/nonce verification. Keys live in the Keychain. |
| `DeviceManager` | Watch sessions, approval prompts, and the `ControllerBackend` the API calls into. |
| `AirPodsMotionService` | Wraps `CMHeadphoneMotionManager` behind `HeadphoneMotionProviding`: availability, permission, connection, calibration, live orientation, gesture forwarding. |
| `HeadGestureRecognizer` | Zig-zag swing tracking for nod/shake, held-onset detection for tilts and look up/down, hysteresis, cooldown, confidence scoring. |
| `InputEventRouter` | Validates every event and resolves it against the active profile. The single place where input becomes execution. |
| `ShortcutExecutor` | Executes `ActionKind`s via `EventPosting` (`CGEventPoster`), `AppLauncher` and `ScriptRunner`. Checks Accessibility first. |
| `ProfileManager` | Profiles, persistence, automatic switching, manual override, import/export, conflict detection. |
| `SettingsStore` | Persistent `AppSettings` with tolerant decoding. |
| `PermissionsManager`, `DiagnosticsManager`, `EmergencyHotKey`, `LaunchAtLogin`, `ForegroundAppMonitor`, `DevelopmentSimulator` | Supporting services. |

### watchOS
| Type | Role |
|---|---|
| `WatchAppModel` | Lifecycle (foreground-only), local pause, wiring of Crown/motion to the connection. |
| `WatchConnectionClient` | Main-actor façade over `ControllerClient`; haptics on acknowledgements; heartbeat (battery-aware). |
| `CrownInputController` | Converts the `digitalCrownRotation` binding to relative deltas with silent re-centring. |
| `WatchMotionService` | Core Motion attitude relative to calibration → pointer deltas at about 30 Hz while Mouse Control is open. |
| `HapticFeedbackManager`, `WatchSettings` | Haptics vocabulary and on-device preferences. |
| Views | Home, Crown Control, Action Pad, Mouse Control, Calibration, Profiles, Pairing, Settings. |

## Protocol (v1)

All bodies are JSON. Dates are milliseconds since 1970.

| Endpoint | Auth | Purpose |
|---|---|---|
| `GET /v1/health` | none | Protocol versions, server time, server name/ID. No sensitive data. |
| `POST /v1/pair/request` | code proof | Starts pairing; returns server key and nonce. |
| `POST /v1/pair/status` | candidate key | Polls for approval. |
| `POST /v1/session/hello` | session key | Clock sync, status, Watch configuration. |
| `POST /v1/events` | session key | Batch of `InputEvent`s → per-event `EventAck` + status. |
| `POST /v1/profile` | session key | Watch configuration (presentation data only). |
| `POST /v1/profile/select` | session key | Manual profile selection (`null` = automatic). |
| `POST /v1/status` | session key | Heartbeat / status. |
| `POST /v1/session/disconnect` | session key | Graceful disconnect. |
| `POST /v1/unpair` | session key | Removes the device on the Mac. |

Headers: `X-WD-Protocol`, `X-WD-Device`, `X-WD-Time`, `X-WD-Nonce`, `X-WD-Signature`; responses carry `X-WD-Response-Signature`.

### Flow control
- At most one request is in flight per Watch. Input that arrives meanwhile is coalesced (Crown deltas summed, pointer deltas merged) and sent when the current request completes. Request rate adapts to the link instead of using a fixed timer.
- Sequence numbers are per app session (`sessionID`, `sequence`). The router rejects anything at or below the last seen sequence.
- Events carry a timestamp in the Mac's clock domain, using the offset measured at hello. The router rejects continuous input older than 1 s and discrete input older than 3 s.
- On a transport failure the client drops continuous input, re-queues fresh discrete input, and reconnects with jittered exponential backoff (0.5 s → 15 s, 8 attempts). On authentication failure it clears its queue and stops until the user pairs again.

## Watch configuration push
The Mac's `ProfileManager.revision` increments whenever something the Watch displays changes, including the profile changing with the frontmost app. Every event and heartbeat response carries the revision. When it differs, the Watch fetches `/v1/profile`. The configuration contains only labels, symbols and IDs: shortcuts, paths and scripts never leave the Mac.
