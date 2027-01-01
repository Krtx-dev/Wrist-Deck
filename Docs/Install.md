# Install and set up

## Requirements
Xcode 27, and an Apple ID signed in under Xcode > Settings > Accounts. Minimum systems: macOS 15, iOS 18, watchOS 11. Developer Mode must be on for the iPhone and the Watch (Settings > Privacy & Security > Developer Mode).

Free Apple signing works, but apps installed that way **stop opening after seven days**. Install again to renew them. A paid Apple Developer Program membership removes that limit.

## Build
Keep build products outside iCloud Drive, because iCloud adds file attributes that code signing refuses.

```bash
cd "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Wrist Deck"
```
```bash
xcodebuild -workspace WristDeck.xcworkspace -scheme WristDeckMac -configuration Release -derivedDataPath ~/Library/Developer/WristDeckBuild build
```
```bash
xcodebuild -workspace WristDeck.xcworkspace -scheme WristDeckiPhone -destination 'generic/platform=iOS' -derivedDataPath ~/Library/Developer/WristDeckBuild-ios -allowProvisioningUpdates build
```
```bash
swift test --package-path Packages/WristDeckCore --scratch-path ~/Library/Developer/WristDeckBuild/spm
```

The iPhone app contains the Watch app. To use another Apple developer team, set `TEAM` in `Tools/generate_project.py` and run it, or change the team in Xcode.

## Install on iPhone and Apple Watch
1. Connect the iPhone by cable and unlock it.
2. In Xcode, choose the **WristDeckiPhone** scheme and your iPhone, then Run.
3. The first time, on the iPhone, open Settings > General > VPN & Device Management, tap your Apple ID and tap Trust.
4. For the Watch, choose the **WristDeckWatch** scheme and your Watch, then Run. Keep the Watch unlocked and near the iPhone.

## Pair the iPhone
1. On the Mac, open WristDeck > Devices > Add Device. Pairing is open for two minutes.
2. On the iPhone, allow Local Network, then choose the Mac in Devices.
3. Type the iPhone's six-digit code into the Mac. When the Mac says "Code accepted", tap Confirm on the iPhone.

The Mac and iPhone apps must be the same version. Update both together.

The Watch needs no pairing of its own. Open WristDeck on the Watch while the iPhone app is connected.

## Permissions

| Permission | Where | Needed for | If refused |
|---|---|---|---|
| Accessibility | Mac | Moving the pointer, pressing keys, arranging windows | WristDeck connects but can't control anything |
| Local Network | iPhone and Mac | Finding and reaching each other | iPhone can't connect |
| Motion | Mac or iPhone | AirPods head motion | Head gestures are unavailable |
| Motion | Watch | Wrist control | Buttons and Crown still work |
| Health | Watch | Keep Motion Running only, which is off by default. Nothing is read or saved | Motion may stop when the screen dims |
| Automation (Music, Spotify) | Mac | Showing the track name | Playback control still works |

Each can be turned off again in System Settings or Settings.

## Uninstall
Delete the apps. Settings are in `~/Library/Application Support/dev.krtx.wristdeck.mac`. Forget each iPhone in WristDeck > Devices first, which removes its key from the Keychain.
