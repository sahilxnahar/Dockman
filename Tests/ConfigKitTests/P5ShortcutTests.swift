import XCTest
@testable import ConfigKit

final class P5ShortcutTests: XCTestCase {
    let safari = "/Applications/Safari.app", slack = "/Applications/Slack.app", notes = "/System/Applications/Notes.app"
    let mods = ShortcutSuggestions.modifiers

    func testOldConfigDecodesWithNoAppShortcutsAndRoundTrips() throws {
        let old = try JSONDecoder().decode(ShortcutPrefs.self, from: Data(#"{"search":null,"openItems":true}"#.utf8))
        XCTAssertEqual(old.appShortcuts, [:])
        XCTAssertTrue(old.openItems)
        var p = ShortcutPrefs()
        p.appShortcuts[safari] = KeyShortcut(keyCode: 1, modifiers: mods, key: "S")
        XCTAssertEqual(try JSONDecoder().decode(ShortcutPrefs.self, from: JSONEncoder().encode(p)), p)
    }

    func testConflictBothWays() {
        var p = ShortcutPrefs()
        let s = KeyShortcut(keyCode: 1, modifiers: mods, key: "S")
        p.appShortcuts[safari] = s
        XCTAssertEqual(p.conflict(s, for: .search), "Open Safari")          // named sees app shortcuts
        XCTAssertEqual(p.conflict(s, forApp: slack), "Open Safari")         // other apps see it
        XCTAssertNil(p.conflict(s, forApp: safari))                          // its own
        XCTAssertEqual(p.conflict(ShortcutPrefs.defaultSearch, forApp: slack), "Search and launch")   // app sees named
        let back = KeyShortcut(keyCode: 48, modifiers: KeyShortcut.option | KeyShortcut.shift, key: "Tab")
        XCTAssertEqual(p.conflict(back, forApp: slack), "Switch windows (back)")
        let digit = KeyShortcut(keyCode: 18, modifiers: KeyShortcut.control | KeyShortcut.option, key: "1")
        XCTAssertEqual(p.conflict(digit, forApp: slack), "Show/hide a dock")
    }

    func testDecay() {
        var c = [safari: 10.0, slack: 0.05]
        ShortcutSuggestions.decay(&c, days: 0)
        XCTAssertEqual(c[safari], 10)
        ShortcutSuggestions.decay(&c, days: 2)
        XCTAssertEqual(c[safari]!, 8.1, accuracy: 1e-9)
        XCTAssertNil(c[slack])   // faded below the floor
    }

    func testRecordKeepsTopNAndNeverEvictsTheNewcomer() {
        var c: [String: Double] = [:]
        for i in 0..<ShortcutSuggestions.limit { c["/A/\(i).app"] = Double(i + 2) }
        ShortcutSuggestions.record(safari, in: &c)
        XCTAssertEqual(c.count, ShortcutSuggestions.limit)
        XCTAssertEqual(c[safari], 1)
        XCTAssertNil(c["/A/0.app"])   // the least used went
    }

    func testThreshold() {
        XCTAssertTrue(ShortcutSuggestions.suggest(counts: [safari: 19.9], prefs: ShortcutPrefs(), dismissed: []).isEmpty)
        XCTAssertEqual(ShortcutSuggestions.suggest(counts: [safari: 20], prefs: ShortcutPrefs(), dismissed: []).count, 1)
    }

    func testSuggestionsSkipTakenAndDismissedAndPickFreeShortcuts() {
        var p = ShortcutPrefs()
        p.appShortcuts[notes] = KeyShortcut(keyCode: 1, modifiers: mods, key: "S")   // ⌃⌥⌘S taken
        let counts = [notes: 50.0, safari: 30, slack: 20, "/Applications/Mail.app": 10, "/Applications/Sketch.app": 5,
                      "/Applications/Xcode.app": 1]
        let s = ShortcutSuggestions.suggest(counts: counts, prefs: p, dismissed: ["/Applications/Mail.app"])
        XCTAssertEqual(s.map(\.path), [safari, slack, "/Applications/Sketch.app"])
        // S is taken by Notes, so Safari falls back to the first digit; Slack and Sketch then
        // must not reuse it or each other's.
        XCTAssertEqual(s.map(\.shortcut.display), ["⌃⌥⌘1", "⌃⌥⌘2", "⌃⌥⌘3"])
        XCTAssertTrue(s.allSatisfy { p.conflict($0.shortcut, forApp: $0.path) == nil })
    }

    func testProposalUsesFirstLetter() {
        XCTAssertEqual(ShortcutSuggestions.propose(for: safari, in: ShortcutPrefs())?.display, "⌃⌥⌘S")
        XCTAssertEqual(ShortcutSuggestions.propose(for: "/Applications/1Password.app", in: ShortcutPrefs())?.display, "⌃⌥⌘1")
    }
}
