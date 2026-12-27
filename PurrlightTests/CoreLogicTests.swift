import XCTest
@testable import Purrlight

// MARK: - Fakes

final class FakeRegistrar: HotKeyRegistering {
    var onPress: ((UInt32) -> Void)?
    var registered: [UInt32: (UInt32, UInt32)] = [:]
    var failingKeyCodes: Set<UInt32> = []

    func register(keyCode: UInt32, carbonModifiers: UInt32, id: UInt32) -> Bool {
        registered[id] = nil
        guard !failingKeyCodes.contains(keyCode) else { return false }
        registered[id] = (keyCode, carbonModifiers)
        return true
    }
    func unregister(id: UInt32) { registered[id] = nil }
}

final class FakeAssertion: SleepAssertion {
    var shouldFail = false
    private(set) var heldDisplayType: Bool?
    private(set) var acquireCount = 0
    var isHeld: Bool { heldDisplayType != nil }
    func acquire(keepDisplayAwake: Bool) -> Bool {
        guard !shouldFail else { return false }
        if heldDisplayType != keepDisplayAwake { acquireCount += 1 }
        heldDisplayType = keepDisplayAwake
        return true
    }
    func release() { heldDisplayType = nil }
}

// MARK: - Preferences

@MainActor
final class PreferencesTests: XCTestCase {
    func testPreferencesPersistAndLaunchStartsInactive() {
        let defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        func makeModel() -> AppModel {
            AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                     shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults),
                     defaults: defaults)
        }
        let model = makeModel()
        model.keepDisplayAwake = true
        model.defaultDuration = .minutes(120)

        let reloaded = makeModel()
        XCTAssertTrue(reloaded.keepDisplayAwake)
        XCTAssertEqual(reloaded.defaultDuration, .minutes(120))
        XCTAssertEqual(reloaded.selectedDuration, .minutes(120))
        XCTAssertFalse(reloaded.keepAwake.isActive)
    }

    func testUnlimitedRemembersDefaultIndependentlyOfPopover() {
        let defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        func makeModel() -> AppModel {
            AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                     shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults),
                     defaults: defaults)
        }
        let model = makeModel()
        model.defaultDuration = .minutes(45)
        model.selectedDuration = .minutes(120)
        model.defaultDuration = .untilStopped
        XCTAssertEqual(model.lastDefaultMinutes, 45)
        XCTAssertEqual(makeModel().lastDefaultMinutes, 45)
    }

    func testKeepAwakeShortcutUsesSavedDefaultInsteadOfDraftSelection() {
        let defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        let model = AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                             shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults),
                             defaults: defaults)
        model.defaultDuration = .minutes(30)
        model.selectedDuration = .minutes(120)
        model.perform(.toggleKeepAwake)
        XCTAssertEqual(model.keepAwake.duration, .minutes(30))
        model.perform(.toggleKeepAwake)
        XCTAssertFalse(model.keepAwake.isActive)
    }

    func testOldStoredShortcutsGainDefaultsForNewActions() throws {
        let defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        // Format written by earlier versions: only old actions, non-optional values.
        let old = ["toggleDimming": Shortcut(keyCode: 2, modifiers: [.command, .option])]
        defaults.set(try JSONEncoder().encode(old), forKey: "shortcuts")
        let manager = ShortcutManager(registrar: FakeRegistrar(), defaults: defaults)
        XCTAssertEqual(manager.shortcut(for: .brightnessLow), ShortcutAction.brightnessLow.defaultShortcut)
        XCTAssertEqual(manager.shortcut(for: .brightnessHigh), ShortcutAction.brightnessHigh.defaultShortcut)
        XCTAssertEqual(manager.shortcut(for: .toggleKeepAwake), ShortcutAction.toggleKeepAwake.defaultShortcut)
    }

    func testClearedShortcutStaysClearedAndDefaultNeverDuplicates() throws {
        let defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        let manager = ShortcutManager(registrar: FakeRegistrar(), defaults: defaults)
        manager.assign(nil, to: .toggleKeepAwake)
        XCTAssertNil(ShortcutManager(registrar: FakeRegistrar(), defaults: defaults).shortcut(for: .toggleKeepAwake))

        // A user shortcut equal to the new default blocks that default.
        let other = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        let custom: [String: Shortcut?] = ["brightnessLow": ShortcutAction.toggleKeepAwake.defaultShortcut]
        other.set(try JSONEncoder().encode(custom), forKey: "shortcuts")
        let migrated = ShortcutManager(registrar: FakeRegistrar(), defaults: other)
        XCTAssertEqual(migrated.shortcut(for: .brightnessLow), ShortcutAction.toggleKeepAwake.defaultShortcut)
        XCTAssertNil(migrated.shortcut(for: .toggleKeepAwake))
    }
}

// MARK: - Shortcuts

@MainActor
final class ShortcutManagerTests: XCTestCase {
    private var defaults: UserDefaults!
    private var registrar: FakeRegistrar!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")
        registrar = FakeRegistrar()
    }

    private let shortcutA = Shortcut(keyCode: 0, modifiers: [.command, .option])
    private let shortcutB = Shortcut(keyCode: 11, modifiers: [.control, .command])

    func testDefaultsRegisteredOnStart() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        manager.registerAll()
        XCTAssertEqual(registrar.registered.count, ShortcutAction.allCases.filter { $0.defaultShortcut != nil }.count)
    }

    func testFailedReplacementKeepsPreviousShortcut() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        manager.registerAll()
        let previous = manager.shortcut(for: .brightnessLow)
        registrar.failingKeyCodes = [shortcutA.keyCode]
        XCTAssertEqual(manager.assign(shortcutA, to: .brightnessLow), .registrationFailed)
        XCTAssertEqual(manager.shortcut(for: .brightnessLow), previous)
        XCTAssertEqual(registrar.registered[ShortcutAction.brightnessLow.hotKeyID]?.0, previous?.keyCode)
    }

    func testResumeReportsConflictAndRetriesWhenReleased() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        manager.registerAll()
        let key = manager.shortcut(for: .brightnessLow)!.keyCode
        manager.setSuspended(true)
        XCTAssertFalse(manager.isWorking(.brightnessLow))
        registrar.failingKeyCodes = [key]
        manager.setSuspended(false)
        XCTAssertFalse(manager.isWorking(.brightnessLow))
        XCTAssertTrue(manager.unavailableActions.contains(.brightnessLow))
        manager.setSuspended(true)
        registrar.failingKeyCodes = []
        manager.setSuspended(false)
        XCTAssertTrue(manager.isWorking(.brightnessLow))
    }

    func testFailedRollbackReportsPreviousShortcutUnavailable() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        manager.registerAll()
        let previous = manager.shortcut(for: .brightnessLow)!
        registrar.failingKeyCodes = [shortcutA.keyCode, previous.keyCode]
        XCTAssertEqual(manager.assign(shortcutA, to: .brightnessLow), .registrationFailed)
        XCTAssertEqual(manager.shortcut(for: .brightnessLow), previous)
        XCTAssertFalse(manager.isWorking(.brightnessLow))
    }

    func testDuplicateIsRejected() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        manager.registerAll()
        XCTAssertEqual(manager.assign(shortcutB, to: .brightnessLow), .success)
        XCTAssertEqual(manager.assign(shortcutB, to: .brightnessHigh), .duplicate(.brightnessLow))
    }

    func testInvalidShortcutWithoutModifierIsRejected() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        XCTAssertEqual(manager.assign(Shortcut(keyCode: 0, modifiers: [.shift]), to: .brightnessLow), .invalid)
    }

    func testClearAndPersistence() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        manager.registerAll()
        manager.assign(nil, to: .brightnessHigh)
        manager.assign(shortcutB, to: .brightnessLow)
        XCTAssertNil(registrar.registered[ShortcutAction.brightnessHigh.hotKeyID])

        let reloaded = ShortcutManager(registrar: FakeRegistrar(), defaults: defaults)
        XCTAssertNil(reloaded.shortcut(for: .brightnessHigh))
        XCTAssertEqual(reloaded.shortcut(for: .brightnessLow), shortcutB)
    }

    func testHotKeyPressTriggersActionUnlessSuspended() {
        let manager = ShortcutManager(registrar: registrar, defaults: defaults)
        var received: [ShortcutAction] = []
        manager.onAction = { received.append($0) }
        registrar.onPress?(ShortcutAction.brightnessHigh.hotKeyID)
        manager.setSuspended(true)
        registrar.onPress?(ShortcutAction.brightnessHigh.hotKeyID)
        XCTAssertEqual(received, [.brightnessHigh])
    }
}

// MARK: - Keep Awake

@MainActor
final class KeepAwakeTests: XCTestCase {
    func testTimedSessionExpiresAndReleases() {
        let assertion = FakeAssertion()
        var clock: TimeInterval = 1_000
        let controller = KeepAwakeController(assertion: assertion, now: { clock })
        XCTAssertTrue(controller.start(.minutes(15), keepDisplayAwake: false))
        XCTAssertEqual(assertion.heldDisplayType, false)
        XCTAssertEqual(controller.remaining, 900)

        clock += 899
        controller.checkExpiration()
        XCTAssertTrue(controller.isActive)

        clock += 2   // e.g. time that passed while the Mac was asleep
        controller.checkExpiration()
        XCTAssertFalse(controller.isActive)
        XCTAssertFalse(assertion.isHeld)
    }

    func testUntilStoppedNeverExpires() {
        let assertion = FakeAssertion()
        var clock: TimeInterval = 0
        let controller = KeepAwakeController(assertion: assertion, now: { clock })
        controller.start(.untilStopped, keepDisplayAwake: false)
        clock += 100_000
        controller.checkExpiration()
        XCTAssertTrue(controller.isActive)
        XCTAssertNil(controller.remaining)
        controller.stop()
        XCTAssertFalse(assertion.isHeld)
    }

    func testChangingDurationRestartsFromNowWithoutDoubleAcquire() {
        let assertion = FakeAssertion()
        var clock: TimeInterval = 0
        let controller = KeepAwakeController(assertion: assertion, now: { clock })
        controller.start(.minutes(60), keepDisplayAwake: false)
        clock += 600
        controller.start(.minutes(30), keepDisplayAwake: false)
        XCTAssertEqual(controller.remaining, 1_800)
        XCTAssertEqual(controller.duration, .minutes(30))
        XCTAssertEqual(assertion.acquireCount, 1)
    }

    func testDisplayPreferenceSwitchesAssertionKeepingDeadline() {
        let assertion = FakeAssertion()
        let controller = KeepAwakeController(assertion: assertion, now: { 0 })
        controller.start(.minutes(120), keepDisplayAwake: false)
        XCTAssertTrue(controller.updateDisplayPreference(keepDisplayAwake: true))
        XCTAssertEqual(assertion.heldDisplayType, true)
        XCTAssertEqual(controller.remaining, 7_200)
    }

    func testAssertionFailureLeavesInactive() {
        let assertion = FakeAssertion()
        assertion.shouldFail = true
        let controller = KeepAwakeController(assertion: assertion, now: { 0 })
        XCTAssertFalse(controller.start(.minutes(30), keepDisplayAwake: false))
        XCTAssertFalse(controller.isActive)
    }
}

// MARK: - Duration mapping

final class DurationMappingTests: XCTestCase {
    func testTrackRoundTripsEveryMinuteInRange() {
        for minutes in KeepAwakeDuration.trackRange {
            let position = KeepAwakeDuration.trackPosition(forMinutes: minutes)
            XCTAssertEqual(KeepAwakeDuration.minutes(atTrackPosition: position), minutes)
        }
    }

    func testShortDurationsOccupyMostOfTheTrack() {
        XCTAssertLessThan(KeepAwakeDuration.trackPosition(forMinutes: 60), 0.65)
        XCTAssertEqual(KeepAwakeDuration.minutes(atTrackPosition: 0), 1)
        XCTAssertEqual(KeepAwakeDuration.minutes(atTrackPosition: 1), 720)
        XCTAssertEqual(KeepAwakeDuration.minutes(atTrackPosition: 5), 720)
    }

    func testStorageCompatibilityAndLimits() {
        XCTAssertEqual(KeepAwakeDuration(rawValue: 0), .untilStopped)
        XCTAssertEqual(KeepAwakeDuration(rawValue: 125), .minutes(125))
        XCTAssertNil(KeepAwakeDuration(rawValue: KeepAwakeDuration.entryMaximum + 1))
        XCTAssertEqual(KeepAwakeDuration.minutes(125).rawValue, 125)
    }

    @MainActor
    func testPendingChangeOnlyAfterSelectionDiffers() {
        let defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        let model = AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                             shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults),
                             defaults: defaults)
        model.startKeepAwake(.minutes(45))
        XCTAssertFalse(model.hasPendingDurationChange)
        model.selectedDuration = .minutes(46)
        XCTAssertTrue(model.hasPendingDurationChange)
        XCTAssertEqual(model.keepAwake.duration, .minutes(45))   // timer untouched until Apply
        model.startKeepAwake()
        XCTAssertFalse(model.hasPendingDurationChange)
        XCTAssertEqual(model.keepAwake.remaining, 46 * 60)
    }
}

@MainActor
final class SessionConvenienceTests: XCTestCase {
    func testExtensionAddsToDeadlineWithoutReacquiringAssertion() {
        var clock: TimeInterval = 0
        let assertion = FakeAssertion()
        let controller = KeepAwakeController(assertion: assertion, now: { clock })
        controller.start(.minutes(30), keepDisplayAwake: false)
        clock = 127
        XCTAssertTrue(controller.extend(by: 900))
        XCTAssertEqual(controller.deadline, 2700)
        XCTAssertEqual(assertion.acquireCount, 1)
        clock = 2701
        controller.checkExpiration()
        XCTAssertFalse(assertion.isHeld)
    }

    func testExtensionDoesNotRestartExpiredOrUnlimitedSessions() {
        var clock: TimeInterval = 0
        let controller = KeepAwakeController(assertion: FakeAssertion(), now: { clock })
        XCTAssertFalse(controller.extend(by: 900))
        controller.start(.untilStopped, keepDisplayAwake: false)
        XCTAssertFalse(controller.extend(by: 900))
        XCTAssertNil(controller.deadline)
        controller.start(.minutes(1), keepDisplayAwake: false)
        clock = 61
        XCTAssertFalse(controller.extend(by: 900))
        XCTAssertFalse(controller.isActive)
    }

    func testExtensionPreservesDraftAndQuickClickPreference() {
        let defaults = UserDefaults(suiteName: "PurrlightTests-\(UUID().uuidString)")!
        func makeModel() -> AppModel {
            AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                     shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults), defaults: defaults)
        }
        let model = makeModel()
        XCTAssertFalse(model.quickToggleOnClick)
        model.quickToggleOnClick = true
        XCTAssertTrue(makeModel().quickToggleOnClick)
        model.startKeepAwake(.minutes(30))
        model.extendKeepAwake()
        XCTAssertEqual(model.selectedDuration, .minutes(45))
        XCTAssertFalse(model.hasPendingDurationChange)
        model.selectedDuration = .minutes(120)
        model.extendKeepAwake()
        XCTAssertEqual(model.selectedDuration, .minutes(120))
        XCTAssertEqual(model.keepAwake.deadline, 3600)
        model.shutdown()
    }
}

@MainActor
final class AutomationTests: XCTestCase {
    private func model(now: @escaping () -> TimeInterval = { 0 }) -> AppModel {
        let defaults = UserDefaults(suiteName: "PurrlightAutomation-\(UUID().uuidString)")!
        return AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: now),
                        shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults), defaults: defaults)
    }

    func testAutomationDefaultsAreOff() {
        let m = model()
        XCTAssertFalse(m.activateAtLaunch)
        XCTAssertFalse(m.activateOnPower)
        XCTAssertFalse(m.stopOnUnplug)
        XCTAssertFalse(m.stopOnLowBattery)
        XCTAssertFalse(m.notifyWhenFinished)
        XCTAssertFalse(m.coloredCat)
        XCTAssertEqual(m.batteryThreshold, 20)
    }

    func testPowerConnectionStartsOnlyOnTransitionAndDoesNotRestart() {
        var now: TimeInterval = 0
        let m = model(now: { now })
        m.activateOnPower = true
        m.handlePowerChange(PowerState(onBattery: false, percentage: 60))
        XCTAssertFalse(m.keepAwake.isActive) // initial observation is not a connection
        m.handlePowerChange(PowerState(onBattery: true, percentage: 60))
        m.handlePowerChange(PowerState(onBattery: false, percentage: 60))
        XCTAssertTrue(m.keepAwake.isActive)
        let deadline = m.keepAwake.deadline
        now = 100
        m.handlePowerChange(PowerState(onBattery: false, percentage: 61))
        XCTAssertEqual(m.keepAwake.deadline, deadline)
        m.stopKeepAwake()
        m.handlePowerChange(PowerState(onBattery: false, percentage: 62))
        XCTAssertFalse(m.keepAwake.isActive) // manual stop remains respected
        m.shutdown()
    }

    func testUnplugAndLowBatteryStopAndDoNotAutoResume() {
        let m = model()
        m.stopOnUnplug = true
        m.handlePowerChange(PowerState(onBattery: false, percentage: 50))
        m.startKeepAwake(.untilStopped)
        m.handlePowerChange(PowerState(onBattery: true, percentage: 50))
        XCTAssertFalse(m.keepAwake.isActive)
        m.stopOnLowBattery = true
        m.startKeepAwake(.minutes(30))
        m.handlePowerChange(PowerState(onBattery: true, percentage: 20))
        XCTAssertFalse(m.keepAwake.isActive)
        m.startKeepAwake()
        XCTAssertFalse(m.keepAwake.isActive)
        XCTAssertNotNil(m.automationMessage)
        m.handlePowerChange(PowerState(onBattery: true, percentage: 21))
        XCTAssertFalse(m.keepAwake.isActive)
        m.startKeepAwake()
        XCTAssertTrue(m.keepAwake.isActive)
        m.shutdown()
    }

    func testBatteryProtectionAppliesImmediatelyAndIgnoresAC() {
        let m = model()
        m.handlePowerChange(PowerState(onBattery: true, percentage: 15))
        m.startKeepAwake()
        m.stopOnLowBattery = true
        XCTAssertFalse(m.keepAwake.isActive)
        m.handlePowerChange(PowerState(onBattery: false, percentage: 10))
        m.startKeepAwake()
        XCTAssertTrue(m.keepAwake.isActive)
        m.handlePowerChange(PowerState(onBattery: true, percentage: 25))
        m.batteryThreshold = 30
        XCTAssertFalse(m.keepAwake.isActive)
        m.shutdown()
    }

    func testNotificationOnlyOnExpiryAndOnce() {
        var now: TimeInterval = 0
        let m = model(now: { now })
        var delivered = 0
        m.onTimerFinished = { delivered += 1 }
        m.notifyWhenFinished = true
        m.startKeepAwake(.minutes(1))
        m.stopKeepAwake()
        XCTAssertEqual(delivered, 0)
        m.startKeepAwake(.minutes(1))
        now = 61
        m.keepAwake.checkExpiration()
        m.keepAwake.checkExpiration()
        XCTAssertEqual(delivered, 1)
        m.notifyWhenFinished = false
        m.startKeepAwake(.minutes(1))
        now = 122
        m.keepAwake.checkExpiration()
        XCTAssertEqual(delivered, 1)
        m.shutdown()
    }

    func testNewPreferencesSurviveRelaunchWithoutStartingSession() {
        let defaults = UserDefaults(suiteName: "PurrlightAutomation-\(UUID().uuidString)")!
        func make() -> AppModel {
            AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                     shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults), defaults: defaults)
        }
        let m = make()
        m.activateAtLaunch = true; m.activateOnPower = true; m.stopOnUnplug = true
        m.stopOnLowBattery = true; m.batteryThreshold = 30; m.coloredCat = true; m.notifyWhenFinished = true
        let restored = make()
        XCTAssertTrue(restored.activateAtLaunch && restored.activateOnPower && restored.stopOnUnplug)
        XCTAssertTrue(restored.stopOnLowBattery && restored.coloredCat && restored.notifyWhenFinished)
        XCTAssertEqual(restored.batteryThreshold, 30)
        XCTAssertFalse(restored.keepAwake.isActive)
    }
}

@MainActor
final class LaunchAutomationTests: XCTestCase {
    func testLaunchOnlyStartsWhenExplicitlyEnabled() {
        let defaults = UserDefaults(suiteName: "PurrlightLaunch-\(UUID().uuidString)")!
        let m = AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                         shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults), defaults: defaults)
        m.start()
        XCTAssertFalse(m.keepAwake.isActive)
        m.shutdown()
        m.activateAtLaunch = true
        m.defaultDuration = .minutes(45)
        m.selectedDuration = .minutes(120)
        m.start()
        XCTAssertEqual(m.keepAwake.duration, .minutes(45))
        m.shutdown()
    }
}

final class LocalizationTests: XCTestCase {
    func testLanguagePreferencePersistsAndInvalidValueFallsBack() {
        let name = "PurrlightLanguage-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(AppLanguage.load(from: defaults), .english)
        defaults.set("ru", forKey: AppLanguage.preferenceKey)
        XCTAssertEqual(AppLanguage.load(from: UserDefaults(suiteName: name)!), .russian)
        defaults.set("unknown", forKey: AppLanguage.preferenceKey)
        XCTAssertEqual(AppLanguage.load(from: defaults), .english)
    }

    func testExplicitLanguagesIgnoreSystemLanguage() {
        XCTAssertEqual(L10n.text("Brightness", language: .russian), "Яркость")
        XCTAssertEqual(L10n.text("Brightness", language: .english), "Brightness")
        XCTAssertEqual(L10n.text("Time for a catnap", language: .russian), "Пора отдохнуть")
        XCTAssertEqual(L10n.format("%dm", 15, language: .russian), "15 мин")
        XCTAssertEqual(L10n.format("Already used for “%@”.", "Яркость", language: .russian), "Уже используется для «Яркость».")
    }

    func testBothResourceCatalogsHaveAllKeys() throws {
        func catalog(_ language: String) throws -> [String: String] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let data = try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Localizable.strings"))
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        }
        let en = try catalog("en"), ru = try catalog("ru")
        XCTAssertEqual(Set(en.keys), Set(ru.keys))
        XCTAssertGreaterThanOrEqual(ru.count, 101)
        XCTAssertTrue(ru.values.allSatisfy { !$0.isEmpty })
    }
}

@MainActor
final class AppleSiliconTests: XCTestCase {
    func testStatusUpdatesOnlyWhenMinuteChanges() {
        XCTAssertNil(AppDelegate.nextLabelUpdate(59))
        XCTAssertNil(AppDelegate.nextLabelUpdate(60))
        XCTAssertEqual(AppDelegate.nextLabelUpdate(120) ?? 0, 60.05, accuracy: 0.001)
        XCTAssertEqual(AppDelegate.nextLabelUpdate(122) ?? 0, 2.05, accuracy: 0.001)
    }

    func testPaletteChoices() {
        XCTAssertEqual(WindowPalette.allCases.count, 3)
        for item in WindowPalette.allCases { XCTAssertEqual(WindowPalette(rawValue: item.rawValue), item) }
    }
}
