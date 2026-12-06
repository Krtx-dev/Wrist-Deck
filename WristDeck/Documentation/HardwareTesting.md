# Hardware testing plan

Automated tests cover the logic with synthetic data and mocks. Everything below needs **real hardware** and had **not been performed** when this document was written. Record results in the tables, including the devices and OS versions used.

## Test devices

| Device | Model | OS | Notes |
|---|---|---|---|
| Mac | | macOS | |
| Apple Watch | | watchOS | |
| iPhone (Watch's pair) | | iOS | |
| Headphones | | firmware | |

## 1. Mac app

| # | Step | Expected | Result |
|---|---|---|---|
| 1.1 | Launch WristDeck | Window + menu bar icon; onboarding on first run | |
| 1.2 | Grant Accessibility | Overview shows Accessibility *Granted* within 2 s | |
| 1.3 | Diagnostics › Simulator: turn off *Dry run*, press Crown +0.2 in Safari | Page scrolls down | |
| 1.4 | Simulator: Next Tab button | Safari switches tab | |
| 1.5 | Simulator: media buttons | Volume HUD / Music play-pause react | |
| 1.6 | Lock Screen from Action Pad | Confirmation dialog first; locks only after *Run* | |
| 1.7 | Press ⌃⌥⌘. | Paused banner; all further input rejected | |
| 1.8 | Toggle Launch at Login (app in /Applications) | Listed in Login Items | |
| 1.9 | Quit and relaunch | Settings, profiles, pairings persist | |
| 1.10 | Frontmost app changes (Xcode → Safari → Music) | Active profile follows: Coding → Browser → Media | |

## 2. Watch app

| # | Step | Expected | Result |
|---|---|---|---|
| 2.1 | Install from Xcode and launch | Pairing intro on first launch | |
| 2.2 | Pair (Mac › Pair New Watch) | Matching verification codes; Mac approval dialog; Watch shows Connected | |
| 2.3 | Wrong code ×5 | Error each time, then *Too many attempts* | |
| 2.4 | Wait > 2 min before entering code | *Code expired* | |
| 2.5 | Crown Control in a long web page | Smooth scrolling; direction matches expectation (record which) | |
| 2.6 | Tune Crown sensitivity on Mac | Change takes effect without reconnecting | |
| 2.7 | Media profile: Crown | Volume steps; no runaway after fast spins | |
| 2.8 | Action Pad buttons | Each executes; success haptic | |
| 2.9 | Select a profile on the Watch | Mac shows manual profile; Watch pages update | |
| 2.10 | Mouse Control: calibrate, tilt | Pointer moves; dead zone holds it still; record direction / inversion needed | |
| 2.11 | Click / Right buttons | Click at pointer | |
| 2.12 | Lower wrist (app inactive) | Streaming stops; Mac logs disconnect | |
| 2.13 | Raise wrist / reopen app | Reconnects within a few seconds | |
| 2.14 | Mac Wi-Fi off for 10 s, then on | Watch shows Reconnecting, sends nothing meanwhile, recovers | |
| 2.15 | Unpair on Mac, then press a button | Watch shows *Pair Again*; no command executes | |
| 2.16 | *Stop All Mac Input* | Mac pauses; Watch cannot resume | |

### Network routes
Record the outcome of each route. watchOS chooses the route, so you change conditions to influence it.

| Route | How to force | Pairs? | Events flow? | Median latency (Diagnostics) |
|---|---|---|---|---|
| Watch on Wi-Fi, iPhone off / Bluetooth off | | | | |
| Watch via iPhone (Watch Wi-Fi off, iPhone on same LAN) | | | | |
| Watch cellular only | Not expected to reach a LAN address | | | |

## 3. AirPods

| # | Step | Expected | Result |
|---|---|---|---|
| 3.1 | Connect AirPods to the Mac, open AirPods page | Motion permission prompt (first time); *Connected*; live gauges move | |
| 3.2 | Nod down: does pitch go negative? | Record sign; toggle *Invert up/down* if needed | |
| 3.3 | Tilt head to the right: does roll go positive? | Record sign; toggle *Swap left/right tilt* if needed | |
| 3.4 | Calibrate neutral pose | Calibrated; gauges near 0 when looking at screen | |
| 3.5 | Training mode on; perform each gesture 10× | Recognition rate per gesture (target ≥ 8/10) | |
| 3.6 | Training mode on; 5 min of normal work | Count of false positives (target 0) | |
| 3.7 | Training off; nod in Safari | Next tab, once per nod | |
| 3.8 | Remove one AirPod / disconnect | *Disconnected*; no gestures fire | |
| 3.9 | Reconnect | Resumes without restarting the app | |
| 3.10 | Mac without supported headphones | *No compatible headphones*; nothing crashes | |

## 4. Recording results
- Copy the Diagnostics log (Diagnostics › Copy) after each section.
- Note any thresholds you had to change in Gesture Studio, and the default values that worked well.
- Report latency from Diagnostics (median / p95). Do not quote targets.
