# WristDeck

**Control beyond touch.** WristDeck controls a Mac with an iPhone, an Apple Watch and AirPods. It works on your own network, without an account, a subscription or the internet.

- **iPhone:** trackpad, keyboard, slide remote, media remote and shortcuts.
- **Apple Watch:** move the pointer with your wrist, scroll with the Digital Crown, and flick or twist to run actions.
- **AirPods with motion sensors:** nod, shake or tilt your head to run actions.
- **Mac:** decides what every input does, and is the only place anything is carried out.

What has and hasn't been tested is recorded in [Docs/FeatureMatrix.md](Docs/FeatureMatrix.md). Read it before promising anything in a demonstration.

| Document | Contents |
|---|---|
| [Docs/Install.md](Docs/Install.md) | Building, installing, pairing, permissions |
| [Docs/DemoGuide.md](Docs/DemoGuide.md) | A five-minute demonstration, with fallbacks |
| [Docs/FeatureMatrix.md](Docs/FeatureMatrix.md) | Every feature and how far it has been verified |
| [Docs/Compatibility.md](Docs/Compatibility.md) | Hardware and system requirements |
| [Docs/Architecture.md](Docs/Architecture.md) | How it fits together, protocol, safety |
| [Docs/Security.md](Docs/Security.md) | Threats, protections, how each was checked, limits |
| [Docs/Troubleshooting.md](Docs/Troubleshooting.md) | Fixes and known limitations |
| [Docs/Progress.md](Docs/Progress.md) | What is done and what is left |

## Layout

```
WristDeck.xcworkspace        Open this
Apps/Mac, iPhone, Watch      The three apps
Apps/Shared                  Code shared by the apps
Packages/WristDeckCore       Motion, gestures, actions, profiles, encrypted link, and all tests
Config                       Info.plist files and entitlements
Tools                        Project generator and icon renderer
```

## First version
In the [GitHub repository](https://github.com/Krtx-dev/Wrist-Deck), the `WristDeck/` folder holds the first version of the app, kept unchanged. It is a separate project: a Mac and Watch app without an iPhone app. Everything else is the current version.
