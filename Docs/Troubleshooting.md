# Troubleshooting and known limitations

| Problem | Try |
|---|---|
| iPhone says "Untrusted Developer" | Settings > General > VPN & Device Management > your Apple ID > Trust |
| App stopped opening after a week | Free signing expired. Install it again from Xcode |
| Mac isn't listed on the iPhone | Open WristDeck on the Mac. Check Settings > Privacy & Security > Local Network on both. Turn off any VPN. Some guest and office networks block devices from seeing each other |
| iPhone says "Stopped at the Mac. Resume there" | The stop was made on the Mac. Click Resume in WristDeck on the Mac |
| "The apps are different versions", or no connection after an update | Install the same version on the Mac and the iPhone |
| Remote typing is blocked | A password field or secure app is active on the Mac |
| Mac refuses a new iPhone | Click Add Device on the Mac first. Pairing closes after two minutes |
| Connected, but the pointer doesn't move | Allow WristDeck under Accessibility. If it is already on after a rebuild, switch it off and on |
| Wrist doesn't move the pointer | Open Air Mouse on the Watch, check the mode, tap Resume if paused, then Calibrate |
| Pointer moves the wrong way | Watch Settings > General > Orientation must match your wrist and Crown side |
| Pointer has drifted | Tap Recenter |
| Watch says "Open WristDeck on iPhone" | Open the iPhone app and keep it on screen |
| Developer Mode is missing on the Watch, or Xcode can't see the Watch | Open Device Hub (Xcode > Open Developer Tool), click +, Pair Nearby Device, Apple Watch, and leave it open. Then look in Settings > Privacy & Security on the Watch and start pairing from there. Restart the Watch and iPhone if it is still missing |
| No head motion | Put both AirPods in, choose them as the Mac's sound output, then Start Head Motion |
| Something is stuck | Control-Option-Escape on the Mac |

## Known limitations
- The Watch works only while the iPhone app is connected. Keep the iPhone app on screen.
- WristDeck on the Watch controls the Mac only while it is open. watchOS suspends apps that leave the screen.
- Head gestures and wrist gestures can be missed or triggered by accident. Use buttons for anything important.
- Track names appear only for Music and Spotify. Playback buttons work with other apps.
- macOS doesn't let other apps switch Spaces directly, so WristDeck presses the standard keyboard shortcuts. If you changed them in System Settings, change them in WristDeck too.
- Password fields and the login window block input from other apps.
- The apps are signed for development. They are not notarised and not ready to distribute.
