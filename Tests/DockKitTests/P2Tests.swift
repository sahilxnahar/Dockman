import AppKit
import ConfigKit
import XCTest
@testable import DockKit

final class P2Tests: XCTestCase {
    func testExtrasDecodeClampsAndDefaults() throws {
        let d = try JSONDecoder().decode(DockExtras.self, from: Data(#"{"magnifySpread": 9, "middleClick": "bogus"}"#.utf8))
        XCTAssertEqual(d.magnifySpread, 4)
        XCTAssertEqual(d.middleClick, .newWindow)
        XCTAssertFalse(d.dotPerWindow)
        var e = DockExtras(); e.middleClick = .quit; e.dotPerWindow = true; e.magnifySpread = 3
        XCTAssertEqual(try JSONDecoder().decode(DockExtras.self, from: JSONEncoder().encode(e)), e)
    }

    func testBehaviorWithoutExtrasKeepsDefaults() throws {
        let b = try JSONDecoder().decode(Behavior.self, from: Data("{}".utf8))
        XCTAssertEqual(b.extras, DockExtras())
    }

    func testSpreadWidensMagnification() {
        let narrow = Magnifier.scale(distance: 100, stride: 50, maxScale: 2, spread: 1)
        let wide = Magnifier.scale(distance: 100, stride: 50, maxScale: 2, spread: 4)
        XCTAssertEqual(narrow, 1)
        XCTAssertGreaterThan(wide, 1)
    }

    func testWindowCountsSkipsSmallAndOtherLayers() {
        func w(_ pid: Int32, layer: Int = 0, size: CGFloat = 400) -> [String: Any] {
            [kCGWindowLayer as String: layer, kCGWindowOwnerPID as String: NSNumber(value: pid),
             kCGWindowBounds as String: CGRect(x: 0, y: 0, width: size, height: size).dictionaryRepresentation]
        }
        let counts = WindowCounts.count([w(1), w(1), w(1, layer: 25), w(1, size: 10), w(2), w(3)]) { pid in
            pid == 3 ? nil : "/Apps/\(pid).app"
        }
        XCTAssertEqual(counts, ["/Apps/1.app": 2, "/Apps/2.app": 1])
    }
}

final class P2URLTests: XCTestCase {
    func testOpenAndSearchLinks() {
        XCTAssertEqual(DockmanURL.parse(URL(string: "dockman://open?dock=Dev&item=3")!), .open(dock: "Dev", item: 3))
        XCTAssertNil(DockmanURL.parse(URL(string: "dockman://open?dock=Dev&item=0")!))
        XCTAssertNil(DockmanURL.parse(URL(string: "dockman://open?dock=Dev")!))
        XCTAssertEqual(DockmanURL.parse(URL(string: "dockman://search")!), .search)
        XCTAssertFalse(DockmanURL.externalNeedsConfirmation(.search))
        XCTAssertTrue(DockmanURL.externalNeedsConfirmation(.open(dock: "Dev", item: 1)))
        XCTAssertTrue(DockmanURL.allowsExternal(.open(dock: "D", item: 1), targetMirrorsSystemDock: true, replaceMode: true))
    }

    func testOpenItemShortcutsDecodeAndConflict() throws {
        var p = try JSONDecoder().decode(ShortcutPrefs.self, from: Data("{}".utf8))
        XCTAssertFalse(p.openItems)
        let k = KeyShortcut(keyCode: 18, modifiers: ShortcutPrefs.openItemModifiers, key: "1")
        XCTAssertNil(p.conflict(k, for: .search))
        p.openItems = true
        XCTAssertEqual(p.conflict(k, for: .search), "Open Dock item")
        XCTAssertEqual(try JSONDecoder().decode(ShortcutPrefs.self, from: JSONEncoder().encode(p)), p)
    }
}

final class RecentDocumentsTests: XCTestCase {
    func testParsesBookmarksAndSkipsJunk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dockman-recent-test.txt")
        try Data("x".utf8).write(to: file)
        let bookmark = try file.bookmarkData()
        let root: NSDictionary = ["items": [["Bookmark": bookmark], ["Name": "no bookmark"]], "properties": [:]]
        let data = try NSKeyedArchiver.archivedData(withRootObject: root, requiringSecureCoding: false)
        XCTAssertEqual(RecentDocuments.parse(data).map(\.lastPathComponent), ["dockman-recent-test.txt"])
        XCTAssertEqual(RecentDocuments.parse(Data("junk".utf8)), [])
        XCTAssertEqual(RecentDocuments.list(appPath: "/nonexistent/App.app"), [])
    }
}
