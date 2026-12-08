import XCTest
import AppKit
import ConfigKit
@testable import DockKit

final class ReviewETests: XCTestCase {
    func testHexRejectsSignCharacters() {
        XCTAssertNil(NSColor(hex: "#+FFFFF"))
        XCTAssertNil(NSColor(hex: "-00000"))
        XCTAssertNil(NSColor(hex: "+FFFFFFF"))
        XCTAssertNotNil(NSColor(hex: "#1A2b3C"))
    }

    func testSyncedFileWithoutExtensionIsCheckedAtOpenTime() {
        let defaults = UserDefaults(suiteName: "ReviewESyncedFiles")!
        defaults.removePersistentDomain(forName: "ReviewESyncedFiles")
        SyncedFiles.defaults = defaults
        defer { SyncedFiles.defaults = .standard; defaults.removePersistentDomain(forName: "ReviewESyncedFiles") }
        SyncedFiles.markNew(incoming: [.file(path: "/nowhere/payload", label: nil)], local: [])
        XCTAssertFalse(SyncedFiles.needsConfirmation("/nowhere/payload", isRunnable: { _ in false }))
        XCTAssertTrue(SyncedFiles.needsConfirmation("/nowhere/payload", isRunnable: { _ in true }))   // exec bit arrived later
    }

    func testRecentDocumentsDecodesSecureArchive() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("reviewE-\(UUID().uuidString).txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let bookmark = try file.bookmarkData()
        let root: NSDictionary = ["items": [["Bookmark": bookmark]]]
        let data = try NSKeyedArchiver.archivedData(withRootObject: root, requiringSecureCoding: true)
        XCTAssertEqual(RecentDocuments.parse(data).map { $0.resolvingSymlinksInPath().path }, [file.resolvingSymlinksInPath().path])
    }

    func testTemporaryFileParkedOnceAndUnparkTrashesKeptCopy() throws {
        let fm = FileManager.default
        let realTrash = DockWidgets.trash
        DockWidgets.trash = { try? fm.removeItem(at: $0) }   // never touch the user's ~/.Trash
        defer { DockWidgets.trash = realTrash }
        let shelf = fm.temporaryDirectory.appendingPathComponent("reviewE-shelf-\(UUID().uuidString)")
        try fm.createDirectory(at: shelf, withIntermediateDirectories: true)
        let original = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("reviewE-\(UUID().uuidString).txt")
        try "hello".write(to: original, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: shelf); try? fm.removeItem(at: original) }

        DockWidgets.addToShelf([original], in: shelf)
        DockWidgets.addToShelf([original], in: shelf)
        let items = DockWidgets.shelfItems(in: shelf)
        XCTAssertEqual(items.count, 1)   // same name, size and date: parked once

        let keptFolder = items[0].original.resolvingSymlinksInPath().deletingLastPathComponent()
        XCTAssertTrue(fm.fileExists(atPath: keptFolder.path))
        DockWidgets.unpark(items[0].link, in: shelf, discardKept: true)
        XCTAssertTrue(DockWidgets.shelfItems(in: shelf).isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: keptFolder.path))
        XCTAssertTrue(fm.fileExists(atPath: original.path))
    }
}
