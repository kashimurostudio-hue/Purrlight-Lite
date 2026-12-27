import XCTest
import SwiftUI
@testable import Purrlight

/// Opt-in artwork renderer. Uses production views and isolated demo state;
/// does not register hotkeys, request permissions, or acquire sleep assertions.
@MainActor final class StoreArtworkCapture: XCTestCase {
    func testWindowTourAndSettings() async throws {
        let name = "tour-\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: name)!
        let old = UserDefaults.standard.object(forKey: AppLanguage.preferenceKey)
        defer { prefs.removePersistentDomain(forName: name); UserDefaults.standard.set(old, forKey: AppLanguage.preferenceKey) }
        XCTAssertEqual(QuickStartView.pages(full: false, camera: true).count, 5)
        XCTAssertEqual(QuickStartView.pages(full: true, camera: true).count, 10)
        XCTAssertFalse(QuickStartView.pages(full: true, camera: false).contains(.notch))
        let model = AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion()),
            shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: prefs), defaults: prefs)
        defer { model.shutdown() }
        for lang in ["ru","en"] {
            UserDefaults.standard.set(lang, forKey: AppLanguage.preferenceKey)
            prefs.set(lang, forKey: AppLanguage.preferenceKey)
            let guide = QuickStartView(full: false, cameraAvailable: true, finish: {}).defaultAppStorage(prefs)
            let settings = SettingsView(model: model).defaultAppStorage(prefs)
            for i in QuickStartView.pages(full: false, camera: true).indices {
                let page = QuickStartView(full: false, cameraAvailable: true, finish: {}, index: i, demo: true)
                let size = NSHostingController(rootView: page.defaultAppStorage(prefs)).view.fittingSize
                XCTAssertEqual(size, NSSize(width: 645, height: 490))
                if i == 3 { capture(page.defaultAppStorage(prefs), size: size, name: lang+"-example") }
            }
            capture(guide, size: NSSize(width: 645,height: 490), name: lang+"-tour")
            capture(settings, size: NSSize(width: 700,height: 600), name: lang+"-settings")
            for tab in 1...3 {
                let page = SettingsView(model: model, selectedTab: tab).defaultAppStorage(prefs)
                capture(page, size: NSSize(width: 700, height: 600), name: lang+"-tab-\(tab)")
            }
            let shelf = FileShelf()
            capture(FileShelfView(shelf: shelf, addFiles: {}).defaultAppStorage(prefs),size:NSSize(width:500,height:520),name:lang+"-shelf")
            shelf.shutdown()

            let panel = PopoverView(model: model, openSettings: {}, quit: {}).defaultAppStorage(prefs)
            capture(panel, size: PopoverView.size, name: lang+"-idle")
            model.startKeepAwake(.minutes(30))
            capture(panel, size: PopoverView.size, name: lang+"-running")
            model.stopKeepAwake()
        }
    }

    func testExportProductionViews() async throws {
        guard ProcessInfo.processInfo.environment["PURRLIGHT_STORE_CAPTURE"] == "1" else {
            throw XCTSkip("Opt-in App Store artwork export")
        }
        let oldLanguage = UserDefaults.standard.object(forKey: AppLanguage.preferenceKey)
        defer { if let oldLanguage { UserDefaults.standard.set(oldLanguage, forKey: AppLanguage.preferenceKey) }
                else { UserDefaults.standard.removeObject(forKey: AppLanguage.preferenceKey) } }
        for lang in ["en", "ru"] {
            UserDefaults.standard.set(lang, forKey: AppLanguage.preferenceKey)
            let name = "store-artwork-\(UUID().uuidString)"
            let prefs = UserDefaults(suiteName: name)!
            defer { prefs.removePersistentDomain(forName: name) }
            prefs.set(lang, forKey: AppLanguage.preferenceKey)
            let model = AppModel(keepAwake: KeepAwakeController(assertion: FakeAssertion(), now: { 0 }),
                                 shortcuts: ShortcutManager(registrar: FakeRegistrar(), defaults: prefs), defaults: prefs)
            model.selectedDuration = .minutes(60)
            capture(PopoverView(model: model, openSettings: {}, quit: {}).defaultAppStorage(prefs)
                .background(Color(red: 0.16, green: 0.18, blue: 0.17)), size: PopoverView.size, name: "\(lang)-panel")
            model.startKeepAwake(.minutes(60))
            capture(PopoverView(model: model, openSettings: {}, quit: {}).defaultAppStorage(prefs)
                .background(Color(red: 0.16, green: 0.18, blue: 0.17)), size: PopoverView.size, name: "\(lang)-awake")
            let fm = FileManager.default
            let container = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let root = container.appendingPathComponent(lang == "ru" ? "Проекты" : "Projects")
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: container) }
            let files = lang == "ru" ? ["Идеи.txt", "План проекта.txt", "Материалы"] : ["Ideas.txt", "Project notes.txt", "Assets"]
            let assets = root.appendingPathComponent(files[2])
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            for (i, file) in files.prefix(2).enumerated() {
                try Data(repeating: 6, count: (i + 1) * 16384).write(to: root.appendingPathComponent(file))
            }
            for i in 1...4 {
                try Data(repeating: 9, count: 8192 * i).write(to: assets.appendingPathComponent("Design-\(i).txt"))
            }
            let shelf = FileShelf()
            XCTAssertEqual(shelf.add(files.map { root.appendingPathComponent($0) }), 3)
            shelf.selection = Set(shelf.items.prefix(2).map(\.id))
            capture(FileShelfView(shelf: shelf, addFiles: {}).defaultAppStorage(prefs),
                    size: NSSize(width: 550, height: 520), name: "\(lang)-batch")
            shelf.shutdown(); model.shutdown()
        }
    }

    private func capture<V: View>(_ view: V, size: NSSize, name: String) {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 3),
                                  pixelsHigh: Int(size.height * 3), bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        let attachment = XCTAttachment(data: rep.representation(using: .png, properties: [:])!, uniformTypeIdentifier: "public.png")
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
