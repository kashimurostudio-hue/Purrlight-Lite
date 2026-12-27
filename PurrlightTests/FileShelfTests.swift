import XCTest
import AppKit
@testable import Purrlight

@MainActor
final class FileShelfTests: XCTestCase {
    func testLargeBatchPreservesOrderAndIgnoresDuplicates() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let files = (0..<500).map { root.appendingPathComponent("item-\($0).txt") }
        for file in files { try Data().write(to: file) }
        for _ in 0..<3 {
            let shelf = FileShelf()
            let start = CFAbsoluteTimeGetCurrent()
            XCTAssertEqual(shelf.add(files + files), files.count)
            print("Batch ms", (CFAbsoluteTimeGetCurrent() - start) * 1000)
            XCTAssertEqual(shelf.items.map(\.url), files)
        }
    }

    func testShelfDeduplicatesAndNeverDeletesOriginals() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("one.txt")
        let second = directory.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        let shelf = FileShelf()
        XCTAssertEqual(shelf.add([first, second, first, directory]), 3)
        shelf.selection = Set(shelf.items.prefix(2).map(\.id))
        XCTAssertEqual(shelf.selectedURLs, [first, second])
        shelf.remove(shelf.selection)
        XCTAssertEqual(shelf.items.count, 1)
        XCTAssertTrue(shelf.selection.isEmpty)
        shelf.clear()
        XCTAssertTrue(shelf.items.isEmpty)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "two")
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }
    func testRejectsMissingFilesAndRemoteURLs() {
        let shelf = FileShelf()
        XCTAssertEqual(shelf.add([URL(fileURLWithPath: "/missing-\(UUID().uuidString)"), URL(string: "https://example.com")!]), 0)
        XCTAssertTrue(shelf.items.isEmpty)
        XCTAssertNotNil(shelf.message)
    }
    func testFileURLPasteboardRoundTrip() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("файл с пробелами.txt")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(pasteboard.writeObjects([url as NSURL]))
        let decoded = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(decoded, [url])
    }
    func testMoveRemovesSourceAndKeepsConflictingFiles() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = base.appendingPathComponent("source")
        let destination = base.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let one = source.appendingPathComponent("one.txt")
        let two = source.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: one)
        try Data("two".utf8).write(to: two)
        try Data("existing".utf8).write(to: destination.appendingPathComponent("two.txt"))
        let shelf = FileShelf()
        shelf.add([one, two])
        XCTAssertEqual(shelf.move(Set(shelf.items.map(\.id)), to: destination), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: one.path))
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("one.txt"), encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("two.txt"), encoding: .utf8), "existing")
        XCTAssertEqual(try String(contentsOf: two, encoding: .utf8), "two")
        XCTAssertEqual(shelf.items.map(\.url), [two])
        XCTAssertNotNil(shelf.message)
    }

    func testCancelledOrReportedDragNeverDeletesOriginal() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("keep".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let shelf = FileShelf()
        shelf.add([url])
        let ids = Set(shelf.items.map(\.id))
        XCTAssertEqual(shelf.dragOperation, .move)
        shelf.moveOnDrag = false
        XCTAssertEqual(shelf.dragOperation, .copy)
        for operation: NSDragOperation in [[], .copy, .move] {
            shelf.finishDrag(ids: ids, operation: operation)
            XCTAssertEqual(shelf.items.count, 1)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "keep")
        }
    }

}
