# Progress

24 December 2026

**Done:** Mac, iPhone and Watch apps. Trackpad control confirmed on the iPhone 17 and the Mac. Security review and hardening, 83 passing tests, pairing and control checked with iPhone and Watch simulators.

**Two builds exist.** The Mac and iPhone have an earlier build installed, which works together. The hardened version uses a new link protocol, so it must go onto both devices in one step. Copies of both are in `~/Library/Developer` (`WristDeckKnownGood`, `WristDeckBuild-rel`, `WristDeckBuild-ios2`).

**Next:** install the hardened version on both devices and pair again if asked. Confirm click, scroll, right-click and stop one at a time. Test locking the Mac and password fields. Pair the Watch and tune wrist control. Test AirPods. Measure latency.
