import XCTest
@testable import Purrlight

@MainActor final class BrightnessPresetTests: XCTestCase {
    func testDirectPresetsAndClamping() {
        var written: [Float] = []
        let controller = BrightnessKeyController(backlight: BacklightSession(read: { 0.5 }, write: { written.append($0); return true }))
        for value in [1, 16, 8, -2, 99] { XCTAssertTrue(controller.setLevel(value)) }
        XCTAssertEqual(written, [0.0625, 1, 0.5, 0, 1])
    }

    #if LOCAL_BACKLIGHT
    func testLocalDisplayPresetsWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["PURRLIGHT_METER"] == "1" else { return }
        let meter = try XCTUnwrap(BacklightSession.builtIn())
        let initial = try XCTUnwrap(meter.read())
        defer { _ = meter.write(initial) }
        let name = "backlight-test-\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        let model = AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion()),
                             shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: prefs), defaults: prefs)
        defer { model.shutdown() }
        XCTAssertTrue(model.brightness.directAvailable)
        print("METER original", initial, "key access", model.brightness.hasPermission)
        for low in [true, false] {
            model.setBrightness(low: low)
            try await Task.sleep(for: .milliseconds(550))
            let level = try XCTUnwrap(meter.read())
            print("METER", low ? "min" : "max", level)
            XCTAssertEqual(level, low ? 0.0625 : 1, accuracy: 0.02)
        }
        XCTAssertTrue(meter.write(initial))
        try await Task.sleep(for: .milliseconds(350))
        let restored = try XCTUnwrap(meter.read())
        print("METER restored", restored)
        XCTAssertEqual(restored, initial, accuracy: 0.02)
    }
    #endif

    func testKeyboardSequencesAndClamping() {
        XCTAssertEqual(BrightnessKeyController.keySequence(for: 0), Array(repeating: 3, count: 24))
        XCTAssertEqual(BrightnessKeyController.keySequence(for: 1), Array(repeating: 3, count: 24) + [2])
        XCTAssertEqual(BrightnessKeyController.keySequence(for: 7), Array(repeating: 3, count: 24) + Array(repeating: 2, count: 7))
        XCTAssertEqual(BrightnessKeyController.keySequence(for: 16), Array(repeating: 2, count: 24))
        XCTAssertEqual(BrightnessKeyController.keySequence(for: -1), BrightnessKeyController.keySequence(for: 0))
        XCTAssertEqual(BrightnessKeyController.keySequence(for: 999), BrightnessKeyController.keySequence(for: 16))
    }
    func testPresetPersistenceAndShelfShortcutRouting() {
        let name = "presets-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        func model() -> AppModel {
            AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                     shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults), defaults: defaults)
        }
        let first = model()
        XCTAssertEqual(first.lowBrightnessSteps, 1)
        XCTAssertEqual(first.highBrightnessSteps, 16)
        first.configureBrightness(low: 0, high: 10)
        let restored = model()
        XCTAssertEqual(restored.lowBrightnessSteps, 0)
        XCTAssertEqual(restored.highBrightnessSteps, 10)
        restored.configureBrightness(low: 99)
        XCTAssertEqual(restored.lowBrightnessSteps, 10)
        restored.configureBrightness(high: -99)
        XCTAssertEqual(restored.highBrightnessSteps, 10)
        var opened = 0
        restored.onOpenFileShelf = { opened += 1 }
        restored.perform(.openFileShelf)
        XCTAssertEqual(opened, 1)
        XCTAssertFalse(restored.keepAwake.isActive)
        XCTAssertNotNil(restored.shortcuts.shortcut(for: .openFileShelf))
    }
}
