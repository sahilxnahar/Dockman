import XCTest
@testable import ConfigKit

final class ShortcutPrefsTests: XCTestCase {
    func testDefaultsMatchTheOldFixedKeys() {
        let p = ShortcutPrefs()
        XCTAssertEqual(p.search?.display, "⌃⌥Space")
        XCTAssertEqual(p.focus?.display, "⌃⌥0")
        XCTAssertEqual(p.switcher?.display, "⌥Tab")
    }

    func testMissingKeepsDefaultNullTurnsOff() throws {
        let old = try JSONDecoder().decode(GlobalSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.shortcuts, ShortcutPrefs())
        let off = try JSONDecoder().decode(ShortcutPrefs.self, from: Data(#"{"search":null}"#.utf8))
        XCTAssertNil(off.search)
        XCTAssertEqual(off.focus, ShortcutPrefs.defaultFocus)
        // Round trip keeps "off" off.
        let again = try JSONDecoder().decode(ShortcutPrefs.self, from: JSONEncoder().encode(off))
        XCTAssertEqual(again, off)
    }

    func testConflicts() {
        let p = ShortcutPrefs()
        XCTAssertEqual(p.conflict(ShortcutPrefs.defaultSearch, for: .focus), "Search and launch")
        XCTAssertNil(p.conflict(ShortcutPrefs.defaultSearch, for: .search))           // its own
        let back = KeyShortcut(keyCode: 48, modifiers: KeyShortcut.option | KeyShortcut.shift, key: "Tab")
        XCTAssertEqual(p.conflict(back, for: .search), "Switch windows (back)")
        let digit = KeyShortcut(keyCode: 18, modifiers: KeyShortcut.control | KeyShortcut.option, key: "1")
        XCTAssertEqual(p.conflict(digit, for: .search), "Show/hide a dock")
        let free = KeyShortcut(keyCode: 40, modifiers: KeyShortcut.command | KeyShortcut.option, key: "K")
        XCTAssertNil(p.conflict(free, for: .search))
        XCTAssertEqual(free.display, "⌥⌘K")
    }
}
