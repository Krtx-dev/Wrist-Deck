import Testing
import Foundation

private func tempStore() -> JSONFileStore {
    JSONFileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("wristdeck-tests-\(UUID().uuidString)"))
}

@MainActor
@Suite("Profiles")
struct ProfileTests {
    @Test("All five built-in profiles exist with the specified defaults")
    func defaults() {
        let m = ProfileManager(store: nil)
        #expect(m.profiles.map(\.name) == ["General", "Coding", "Browser", "Media", "Creative"])
        let general = m.profile(withID: DefaultProfiles.generalID)!
        #expect(general.crown.mode == .verticalScroll)
        #expect(general.binding(for: .nod)?.action == ActionLibrary.nextTab)
        #expect(general.binding(for: .shake)?.action == ActionLibrary.previousTab)
        #expect(general.binding(for: .tiltLeft)?.action == ActionLibrary.previousDesktop)
        #expect(general.binding(for: .tiltRight)?.action == ActionLibrary.nextDesktop)
        #expect(general.binding(for: .lookUp)?.action == ActionLibrary.volumeUp)
        #expect(general.binding(for: .lookUp)?.isEnabled == false)
        #expect(general.buttonPages[0].buttons.map(\.action.name) == ["Play / Pause", "Previous Tab", "Next Tab", "Screenshot", "Terminal", "Previous App"])
        #expect(m.profile(withID: DefaultProfiles.mediaID)?.crown.mode == .volume)
        #expect(m.profile(withID: DefaultProfiles.creativeID)?.crown.mode == .timeline)
        for p in m.profiles { #expect(p.buttonPages.allSatisfy { $0.buttons.count <= ButtonPage.maxButtons }) }
    }

    @Test("Profiles switch automatically by foreground app bundle identifier")
    func autoSwitch() {
        let m = ProfileManager(store: nil)
        m.setFrontmostApp(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        #expect(m.activeProfile.id == DefaultProfiles.codingID)
        m.setFrontmostApp(bundleID: "com.apple.Safari", name: "Safari")
        #expect(m.activeProfile.id == DefaultProfiles.browserID)
        m.setFrontmostApp(bundleID: "com.example.unknown", name: "Unknown")
        #expect(m.activeProfile.id == DefaultProfiles.generalID)
    }

    @Test("Global fallback uses the configured default profile")
    func fallback() {
        let m = ProfileManager(store: nil)
        m.defaultProfileID = DefaultProfiles.mediaID
        m.setFrontmostApp(bundleID: "com.example.unknown", name: nil)
        #expect(m.activeProfile.id == DefaultProfiles.mediaID)
    }

    @Test("Automatic switching can be turned off")
    func autoSwitchOff() {
        let m = ProfileManager(store: nil)
        m.autoSwitching = false
        m.setFrontmostApp(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        #expect(m.activeProfile.id == DefaultProfiles.generalID)
    }

    @Test("Manual selection (e.g. from the Watch) overrides app-based switching")
    func manual() {
        let m = ProfileManager(store: nil)
        m.setFrontmostApp(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        let rev = m.revision
        m.selectManual(DefaultProfiles.creativeID)
        #expect(m.activeProfile.id == DefaultProfiles.creativeID)
        #expect(m.isManual)
        #expect(m.revision > rev)
        m.selectManual(nil)
        #expect(m.activeProfile.id == DefaultProfiles.codingID)
        m.selectManual(UUID()) // unknown IDs are ignored
        #expect(!m.isManual)
    }

    @Test("Create, edit, duplicate and delete user profiles; built-ins cannot be deleted")
    func editing() {
        let m = ProfileManager(store: nil)
        let p = m.createProfile(named: "Writing")
        #expect(!p.isBuiltIn)
        var edited = p
        edited.crown = CrownBinding(mode: .slides)
        m.update(edited)
        #expect(m.profile(withID: p.id)?.crown.mode == .slides)
        let copy = m.duplicate(p.id)!
        #expect(copy.id != p.id && copy.name == "Writing Copy")
        #expect(Set(copy.buttonPages.flatMap { $0.buttons.map(\.id) }).isDisjoint(with: Set(p.buttonPages.flatMap { $0.buttons.map(\.id) })))
        #expect(m.delete(copy.id))
        #expect(!m.delete(DefaultProfiles.generalID))
        #expect(m.profile(withID: DefaultProfiles.generalID) != nil)
    }

    @Test("Assigning an app moves it out of other profiles")
    func assignment() {
        let m = ProfileManager(store: nil)
        m.assign(bundleID: "com.apple.Safari", to: DefaultProfiles.mediaID)
        #expect(m.profile(withID: DefaultProfiles.browserID)?.appBundleIDs.contains("com.apple.Safari") == false)
        m.setFrontmostApp(bundleID: "com.apple.Safari", name: "Safari")
        #expect(m.activeProfile.id == DefaultProfiles.mediaID)
    }

    @Test("Profiles persist across launches")
    func persistence() {
        let store = tempStore()
        let a = ProfileManager(store: store)
        let p = a.createProfile(named: "Persisted")
        var edited = p
        edited.crown = CrownBinding(mode: .zoom)
        a.update(edited)
        let b = ProfileManager(store: store)
        #expect(b.profile(withID: p.id)?.crown.mode == .zoom)
        #expect(b.profiles.count == 6)
    }

    @Test("Export and import round-trip with fresh identifiers")
    func exportImport() throws {
        let a = ProfileManager(store: nil)
        let data = try a.exportData(ids: [DefaultProfiles.codingID])
        let b = ProfileManager(store: nil)
        let imported = try b.importData(data)
        #expect(imported.count == 1)
        #expect(imported[0].id != DefaultProfiles.codingID)
        #expect(imported[0].name == "Coding 2")
        #expect(!imported[0].isBuiltIn)
        // App assignments already used by another profile are not duplicated.
        #expect(imported[0].appBundleIDs.isEmpty)
        #expect(imported[0].buttonPages[0].buttons.map(\.action) == a.profile(withID: DefaultProfiles.codingID)!.buttonPages[0].buttons.map(\.action))
    }

    @Test("Import rejects unrelated JSON")
    func badImport() {
        let m = ProfileManager(store: nil)
        #expect(throws: ProfileImportError.unreadable) { try m.importData(Data("{\"hello\":1}".utf8)) }
        let wrong = try! WireCoding.encode(ProfileExportDocument(format: "other", exportedAt: Date(), profiles: [DefaultProfiles.general]))
        #expect(throws: ProfileImportError.wrongFormat) { try m.importData(wrong) }
    }

    @Test("Conflict detection flags incompatible mappings")
    func conflicts() {
        let m = ProfileManager(store: nil)
        var p = m.createProfile(named: "Conflicted")
        p.crown = CrownBinding(mode: .custom, clockwise: ActionLibrary.nextTab, counterClockwise: ActionLibrary.nextTab)
        p.headGestures = p.headGestures.map { b in var c = b; if b.gesture == .shake { c.action = ActionLibrary.nextTab }; return c }
        p.appBundleIDs = ["com.apple.Safari"]
        let found = m.conflicts(in: p).map(\.message)
        #expect(found.contains { $0.contains("Crown clockwise and counter-clockwise") })
        #expect(found.contains { $0.contains("Nod and Head Shake both trigger") })
        #expect(found.contains { $0.contains("com.apple.Safari is also assigned to Browser") })
        #expect(m.conflicts(in: m.profile(withID: DefaultProfiles.generalID)!, isAppInstalled: { _ in true }).allSatisfy { $0.severity < .error })
    }

    @Test("Built-in profiles can be reset after editing")
    func resetBuiltIn() {
        let m = ProfileManager(store: nil)
        var g = m.profile(withID: DefaultProfiles.generalID)!
        g.crown = CrownBinding(mode: .volume)
        m.update(g)
        m.resetBuiltIn(DefaultProfiles.generalID)
        #expect(m.profile(withID: DefaultProfiles.generalID)?.crown.mode == .verticalScroll)
    }
}

@MainActor
@Suite("Settings persistence")
struct SettingsTests {
    @Test("Settings persist between launches")
    func persist() {
        let store = tempStore()
        let a = SettingsStore(store: store)
        a.settings.crown.sensitivity = 2.5
        a.settings.airPodsGesturesEnabled = true
        a.settings.emergencyHotKey = .controlShiftCommandP
        a.saveNow()
        let b = SettingsStore(store: store)
        #expect(b.settings.crown.sensitivity == 2.5)
        #expect(b.settings.airPodsGesturesEnabled)
        #expect(b.settings.emergencyHotKey == .controlShiftCommandP)
    }

    @Test("Missing keys in older settings files fall back to defaults")
    func tolerantDecoding() throws {
        let s = try WireCoding.decode(AppSettings.self, from: Data("{\"pointerSpeed\": 3}".utf8))
        #expect(s.pointerSpeed == 3)
        #expect(s.crown == CrownSettings())
        #expect(s.emergencyHotKeyEnabled)
        #expect(s.airPodsGesturesEnabled == false)
    }

    @Test("Reset restores defaults")
    func reset() {
        let a = SettingsStore(store: tempStore())
        a.settings.pointerSpeed = 4
        a.resetToDefaults()
        #expect(a.settings.pointerSpeed == 1)
    }

    @Test("Paired device keys are stored separately from device records")
    func pairedDevicePersistence() async throws {
        let secrets = InMemorySecretStore()
        let records = InMemoryDeviceRecords()
        let clock = ManualClock()
        let a = PairingManager(serverID: UUID(), serverName: "M", clock: clock, secrets: secrets, persistence: records)
        let s = TestStack.make()
        _ = s // unrelated stack; build a pairing directly on `a`
        let handler = APIHandler(pairing: a, backend: RecordingBackend(), clock: clock, serverName: { "M" })
        let transport = InProcessTransport(handler: handler)
        let client = ControllerClient(transport: transport, store: InMemoryCredentialStore(), clock: clock, deviceID: "w", deviceName: "W")
        let code = await a.generateCode().code
        _ = try await client.startPairing(host: "10.0.0.1", port: 1, code: code)
        try await a.approve(await a.snapshot().pending[0].id)
        #expect(secrets.get(account: "w")?.count == 32)
        // A new manager (next launch) restores the device.
        let b = PairingManager(serverID: UUID(), serverName: "M", clock: clock, secrets: secrets, persistence: records)
        #expect(await b.snapshot().devices.map(\.id) == ["w"])
        // Without its key, a device record is not trusted.
        secrets.remove(account: "w")
        let c = PairingManager(serverID: UUID(), serverName: "M", clock: clock, secrets: secrets, persistence: records)
        #expect(await c.snapshot().devices.isEmpty)
    }
}

@Suite("Shared model coding")
struct ModelCodingTests {
    @Test("Input events round-trip through the wire format")
    func eventRoundTrip() throws {
        let payloads: [InputPayload] = [.crown(delta: 0.25, velocity: -3), .button(id: UUID()), .pointerMove(dx: 1.5, dy: -2),
                                        .click(.right), .headGesture(.tiltLeft, confidence: 0.8), .wristGesture(.flickUp), .control(.pauseAll)]
        for p in payloads {
            let e = InputEvent(source: .watch, sessionID: UUID(), sequence: 42, timestamp: Date(timeIntervalSince1970: 1_800_000_000.123), payload: p)
            let back = try WireCoding.decode(InputEvent.self, from: WireCoding.encode(e))
            #expect(back == e)
        }
    }

    @Test("Profiles with macros and every action kind round-trip")
    func actionRoundTrip() throws {
        let kinds: [ActionKind] = [.none, .keyShortcut(KeyShortcut(VK.a, [.command, .option])), .keyRepeat(KeyShortcut(VK.down), count: 4),
                                   .scroll(dx: 1, dy: -2), .mouseClick(.left), .media(.mute), .system(.missionControl),
                                   .launchApp(bundleID: "com.apple.Terminal"), .runScript(scriptID: UUID()),
                                   .macro([MacroStep(action: .media(.playPause), delayMs: 100)])]
        for k in kinds {
            let a = ActionDefinition(name: "x", symbol: "star", kind: k)
            #expect(try WireCoding.decode(ActionDefinition.self, from: WireCoding.encode(a)) == a)
        }
        let doc = ProfileExportDocument(exportedAt: Date(timeIntervalSince1970: 1_800_000_000), profiles: DefaultProfiles.all)
        let back = try WireCoding.decode(ProfileExportDocument.self, from: WireCoding.encode(doc))
        #expect(back.profiles == doc.profiles)
    }

    @Test("Library actions have stable identifiers")
    func stableIDs() {
        #expect(ActionLibrary.nextTab.id == UUID(stableKey: "next-tab"))
        #expect(Set(ActionLibrary.all.map(\.id)).count == ActionLibrary.all.count)
        #expect(ActionKind.runScript(scriptID: UUID()).isInherentlySensitive)
        #expect(!ActionLibrary.nextTab.needsConfirmation)
        #expect(ActionLibrary.lockScreen.needsConfirmation)
    }
}
