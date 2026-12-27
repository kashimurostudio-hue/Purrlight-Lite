import XCTest
import SwiftUI
@testable import Purrlight

@MainActor final class ShelfDetailsTests: XCTestCase {
    func testSelectionTotalsExcludeFoldersAndClearingPreservesFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("first.txt")
        let second = folder.appendingPathComponent("second.txt")
        try Data(repeating: 1, count: 1234).write(to: first)
        try Data(repeating: 2, count: 5678).write(to: second)
        let shelf = FileShelf()
        defer { shelf.shutdown() }
        shelf.add([first, second, folder])
        shelf.selection = Set(shelf.items.map(\.id))
        XCTAssertEqual(shelf.selectedSize.bytes, 6912)
        XCTAssertEqual(shelf.selectedSize.omittedCount, 1)
        shelf.selection = [shelf.items[0].id]
        XCTAssertEqual(shelf.selectedSize.bytes, 1234)
        XCTAssertEqual(shelf.selectedSize.omittedCount, 0)
        shelf.operationSummary = "old result"
        shelf.clear()
        XCTAssertNil(shelf.operationSummary)
        XCTAssertEqual(shelf.selectedSize.bytes, 0)
        XCTAssertEqual(try Data(contentsOf: first).count, 1234)
    }
    func testMissingMetadataAndOverflowAreNotPresentedAsExactTotals() {
        let missing = ShelfFileInfo.read(URL(fileURLWithPath: "/missing-\(UUID().uuidString).mp4"))
        XCTAssertNil(missing.bytes)
        let summary = ShelfSizeSummary([
            ShelfFileInfo(bytes: Int64.max, isDirectory: false, isPreviewable: false),
            ShelfFileInfo(bytes: 1, isDirectory: false, isPreviewable: false), missing])
        XCTAssertEqual(summary.bytes, Int64.max)
        XCTAssertEqual(summary.omittedCount, 2)
    }
    func testQuickStartFitsBothLanguages() {
        for language in AppLanguage.allCases {
            let suite = "guide-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(language.rawValue, forKey: AppLanguage.preferenceKey)
            let host = NSHostingController(rootView: QuickStartView(finish: {}).defaultAppStorage(defaults))
            let size = host.view.fittingSize
            XCTAssertEqual(size.width, 645, accuracy: 1)
            XCTAssertEqual(size.height, 490, accuracy: 1)
            XCTAssertLessThan(size.height, 700)
            XCTAssertGreaterThan(size.height, 350)
        }
    }
}
