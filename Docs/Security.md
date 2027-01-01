# Security

Last updated 24 December 2026. A paired device can move the pointer and type on this Mac, so WristDeck treats every other device as hostile until it proves otherwise.

This describes the hardened version (link protocol 2). The protocol uses Apple's CryptoKit, but the design is our own and **has not been independently audited**. No software can be promised to be unbreakable.

## What protects the Mac

| Threat | Protection | How it was checked |
|---|---|---|
| Someone nearby tries to pair | Pairing opens only from the Mac, for two minutes and one attempt. The person types the iPhone's code into the Mac. One wrong code ends it | Simulator, automated tests |
| Someone intercepts pairing | Each side commits to its key first, so an interceptor gets a one-in-a-million chance of matching codes | Automated tests |
| A device pretends to be your Mac or iPhone | Both must prove they hold the secret from pairing. It never leaves the Keychain and is never sent | Automated tests |
| Someone records, changes or replays traffic | New keys for every connection, ChaCha20-Poly1305 encryption, and counters that reject altered or repeated messages | Automated tests |
| Someone studies the traffic | Device names and identifiers are encrypted. Messages are padded so their length says little | Automated tests |
| Hostile connections flood the Mac | Strangers get four places, 8 seconds and 4 KB. Paired devices have a rate limit | 200 hostile connections against the running app: all dropped within 10 seconds, no crash |
| A lost or borrowed iPhone | WristDeck asks for Face ID or the passcode when it opens and after two minutes away. Forget the device on the Mac to cut it off at once | Simulator. Real Face ID not yet tested |
| A forgotten device returns | Refused before any command is read. Devices unused for 30 days must pair again | Simulator, automated tests |
| Control continues after a stop | A stop made at the Mac can be resumed only at the Mac | Simulator |
| Control while the Mac is locked | Input is refused while the Mac is locked, its display sleeps, or another user is active | Built, **not yet tested** |
| Typing into password fields | Remote keys and text are blocked while macOS secure input is on | Built, **not yet tested** |
| A shortcut that runs code | No shell action. Scripts, programs and installers can't be opened, even through a link or a renamed file | Automated tests |
| Another app on the Mac attaches to WristDeck | The release version uses the hardened runtime and doesn't allow debuggers | Signature checked |

Pointer control and keyboard with shortcuts can be turned off for each iPhone in Devices. Turning pointer control off was checked with the simulator. Settings are readable only by your user account. Typed text is never logged. Nothing is sent to the internet.

## What it can't protect against
- Harmful software already running under your Mac account. It could act without WristDeck.
- An unlocked iPhone with WristDeck open in someone else's hands. Forget the device, or press Control-Option-Escape.
- A paired iPhone is trusted to confirm its own actions, such as Quit App.
- The Watch is trusted through its iPhone and Apple's connection between them. It has no pairing code of its own.
- Anyone on the same network can see that a Mac running WristDeck is there, including its name, and could slow down new connections by flooding it.
- The Mac app isn't sandboxed, because controlling other apps needs Accessibility.

## If you think a device is compromised
1. Press Control-Option-Escape on the Mac.
2. In Devices, open the iPhone and choose Forget.
3. Pair again on a network you trust.
