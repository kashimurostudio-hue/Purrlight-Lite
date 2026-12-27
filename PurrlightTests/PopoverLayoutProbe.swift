import XCTest
import SwiftUI
@testable import Purrlight

/// Regression test: the popover content must keep one size in every state.
@MainActor
final class PopoverLayoutTests: XCTestCase {
    func testPopoverSizeIsStableAcrossStates() {
        let defaults = UserDefaults(suiteName: "layout-\(UUID().uuidString)")!
        let model = AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                             shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: defaults),
                             defaults: defaults)
        var sizes: [String: NSSize] = [:]
        func measure(_ label: String) {
            for language in ["en", "ru"] {
                let localDefaults = UserDefaults(suiteName: "layout-language-\(UUID().uuidString)")!
                localDefaults.set(language, forKey: AppLanguage.preferenceKey)
                let host = NSHostingController(rootView: PopoverView(model: model, openSettings: {}, quit: {}).defaultAppStorage(localDefaults))
                sizes["\(label)-\(language)"] = host.view.fittingSize
            }
        }
        for minutes in [1, 15, 59, 60, 125, 720, 5999] { model.selectedDuration = .minutes(minutes); measure("stopped-\(minutes)") }
        model.selectedDuration = .untilStopped; measure("stopped-unlimited")
        model.startKeepAwake(.minutes(15)); measure("active-15")
        model.selectedDuration = .minutes(90); measure("active-pending")
        model.startKeepAwake(.untilStopped); measure("active-unlimited")
        for (label, size) in sizes {
            XCTAssertEqual(size.width, PopoverView.size.width, accuracy: 0.5, label)
            XCTAssertEqual(size.height, PopoverView.size.height, accuracy: 0.5, label)
        }
    }
}
