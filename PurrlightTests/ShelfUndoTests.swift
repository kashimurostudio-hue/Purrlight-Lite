import XCTest
@testable import Purrlight

@MainActor final class ShelfUndoTests: XCTestCase {
    private func fixture(_ body: (FileShelf, URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = source.appendingPathComponent("sample.txt")
        try Data("original".utf8).write(to: file)
        let shelf = FileShelf()
        defer { shelf.shutdown() }
        shelf.add([file])
        XCTAssertEqual(shelf.move(Set(shelf.items.map(\.id)), to: destination), 1)
        XCTAssertTrue(shelf.canUndoMove)
        try body(shelf, file, destination.appendingPathComponent("sample.txt"))
    }

    func testUndoReturnsFileAndRestoresShelfEntry() throws {
        try fixture { shelf, original, moved in
            XCTAssertEqual(shelf.undoLastMove(), 1)
            XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "original")
            XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))
            XCTAssertFalse(shelf.canUndoMove)
            XCTAssertEqual(shelf.selectedURLs, [original])
        }
    }

    func testUndoNeverOverwritesOriginalLocationAndCanRetry() throws {
        try fixture { shelf, original, moved in
            try Data("new occupant".utf8).write(to: original)
            XCTAssertEqual(shelf.undoLastMove(), 0)
            XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "new occupant")
            XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "original")
            XCTAssertTrue(shelf.canUndoMove)
            XCTAssertNotNil(shelf.message)
            try FileManager.default.removeItem(at: original)
            XCTAssertEqual(shelf.undoLastMove(), 1)
        }
    }

    func testUndoDoesNotMoveReplacementFileAtDestination() throws {
        try fixture { shelf, original, moved in
            let preserved = moved.deletingLastPathComponent().appendingPathComponent("preserved.txt")
            try FileManager.default.moveItem(at: moved, to: preserved)
            try Data("replacement".utf8).write(to: moved)
            XCTAssertEqual(shelf.undoLastMove(), 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
            XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "replacement")
            XCTAssertEqual(try String(contentsOf: preserved, encoding: .utf8), "original")
        }
    }

    func testFailedNextMoveAndClearingShelfKeepUndoAvailable() throws {
        try fixture { shelf, original, moved in
            shelf.add([moved])
            XCTAssertEqual(shelf.move(Set(shelf.items.map(\.id)), to: moved.deletingLastPathComponent()), 0)
            shelf.clear()
            XCTAssertTrue(shelf.canUndoMove)
            XCTAssertEqual(shelf.undoLastMove(), 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        }
    }
}
