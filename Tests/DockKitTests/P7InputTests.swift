import XCTest
import ConfigKit
@testable import DockKit

final class P7InputTests: XCTestCase {
    // MARK: Double-tap detector

    private let rcmd = ModifierTap.rightCommand, lcmd = ModifierTap.leftCommand

    /// Feed (key, pressed, time) steps; returns what each step reported.
    private func run(_ steps: [(ModifierTap, Bool, Double)], extra: UInt = 0,
                     interruptAfter: Int? = nil) -> [ModifierTap?] {
        var d = ModifierTapDetector()
        return steps.enumerated().map { i, s in
            if let n = interruptAfter, i == n { d.interrupt() }
            return d.flagsChanged(keyCode: s.0.keyCode, flags: (s.1 ? s.0.flagMask : 0) | extra, at: s.2)
        }
    }

    func testCleanDoubleTapFires() {
        let r = run([(rcmd, true, 0), (rcmd, false, 0.08), (rcmd, true, 0.15), (rcmd, false, 0.22)])
        XCTAssertEqual(r.last, rcmd)
        XCTAssertEqual(r.compactMap { $0 }.count, 1)
    }

    func testLeftThenRightDoesNotFire() {
        XCTAssertNil(run([(lcmd, true, 0), (lcmd, false, 0.08), (rcmd, true, 0.15), (rcmd, false, 0.22)]).last!)
    }

    func testInterruptedByKeyOrClick() {
        XCTAssertNil(run([(rcmd, true, 0), (rcmd, false, 0.08), (rcmd, true, 0.15), (rcmd, false, 0.22)],
                         interruptAfter: 2).last!)
    }

    func testTooSlow() {
        XCTAssertNil(run([(rcmd, true, 0), (rcmd, false, 0.1), (rcmd, true, 0.3), (rcmd, false, 0.4)]).last!)
    }

    func testHeldTooLong() {
        XCTAssertNil(run([(rcmd, true, 0), (rcmd, false, 0.05), (rcmd, true, 0.06), (rcmd, false, 0.34)]).last!)
        XCTAssertNil(run([(rcmd, true, 0), (rcmd, false, 0.26), (rcmd, true, 0.27), (rcmd, false, 0.3)]).last!)
    }

    func testOtherModifierHeld() {
        let shift = ModifierTap.leftShift.flagMask
        XCTAssertNil(run([(rcmd, true, 0), (rcmd, false, 0.08), (rcmd, true, 0.15), (rcmd, false, 0.22)], extra: shift).last!)
    }

    func testThirdTapStartsOver() {
        let r = run([(rcmd, true, 0), (rcmd, false, 0.05), (rcmd, true, 0.1), (rcmd, false, 0.15),
                     (rcmd, true, 0.2), (rcmd, false, 0.25)])
        XCTAssertEqual(r.compactMap { $0 }, [rcmd])
    }

    func testUnknownKeyCodeResets() {
        var d = ModifierTapDetector()
        _ = d.flagsChanged(keyCode: rcmd.keyCode, flags: rcmd.flagMask, at: 0)
        _ = d.flagsChanged(keyCode: rcmd.keyCode, flags: 0, at: 0.05)
        _ = d.flagsChanged(keyCode: 57, flags: 0, at: 0.08)   // Caps Lock
        _ = d.flagsChanged(keyCode: rcmd.keyCode, flags: rcmd.flagMask, at: 0.1)
        XCTAssertNil(d.flagsChanged(keyCode: rcmd.keyCode, flags: 0, at: 0.15))
    }

    func testKeyCodesRoundTrip() {
        XCTAssertEqual(ModifierTap.allCases.map(\.keyCode), [55, 54, 58, 61, 59, 62, 56, 60, 63])
        for k in ModifierTap.allCases { XCTAssertEqual(ModifierTap(keyCode: k.keyCode), k) }
        XCTAssertEqual(Set(ModifierTap.allCases.map(\.flagMask)).count, ModifierTap.allCases.count)
    }

    // MARK: Radial sectors

    func testSectorsEight() {
        XCTAssertNil(RadialMath.slot(for: CGPoint(x: 10, y: 10), count: 8))           // dead zone
        XCTAssertEqual(RadialMath.slot(for: CGPoint(x: 0, y: 100), count: 8), 0)       // top
        XCTAssertEqual(RadialMath.slot(for: CGPoint(x: 100, y: 0), count: 8), 2)       // right
        XCTAssertEqual(RadialMath.slot(for: CGPoint(x: 0, y: -100), count: 8), 4)      // bottom
        XCTAssertEqual(RadialMath.slot(for: CGPoint(x: -100, y: 0), count: 8), 6)      // left
        XCTAssertEqual(RadialMath.slot(for: CGPoint(x: -10, y: 100), count: 8), 0)     // just left of top
        XCTAssertEqual(RadialMath.slot(for: CGPoint(x: 70, y: 70), count: 8), 1)
    }

    func testSlotOffsetsMatchSectors() {
        for n in 1...8 {
            for (i, o) in RadialMath.slotOffsets(count: n).enumerated() {
                XCTAssertEqual(RadialMath.slot(for: o, count: n), i)
                XCTAssertEqual(hypot(o.x, o.y), RadialMath.radius, accuracy: 0.001)
            }
        }
        XCTAssertNil(RadialMath.slot(for: CGPoint(x: 100, y: 0), count: 0))
    }

    // MARK: Prefs

    func testPrefsRoundTrip() throws {
        var p = ShortcutPrefs()
        p.radialMenu = KeyShortcut(keyCode: 15, modifiers: KeyShortcut.option, key: "R")
        p.setTap(.rightCommand, for: .search)
        p.setTap(.fn, for: .radialMenu)
        let back = try JSONDecoder().decode(ShortcutPrefs.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
    }

    func testOldPrefsDecodeWithDefaults() throws {
        let p = try JSONDecoder().decode(ShortcutPrefs.self, from: Data(#"{"openItems": true}"#.utf8))
        XCTAssertNil(p.radialMenu)
        XCTAssertEqual(p.modifierTaps, [:])
        XCTAssertEqual(p.search, ShortcutPrefs.defaultSearch)
    }

    func testUnknownTapEntriesDropped() throws {
        let json = #"{"modifierTaps": {"rightCommand": "search", "hyper": "search", "leftShift": "teleport"}}"#
        let p = try JSONDecoder().decode(ShortcutPrefs.self, from: Data(json.utf8))
        XCTAssertEqual(p.modifierTaps, [.rightCommand: .search])
    }

    func testKeyUsedOnce() {
        var p = ShortcutPrefs()
        p.setTap(.rightCommand, for: .search)
        p.setTap(.rightCommand, for: .appsGrid)        // moves the key
        XCTAssertNil(p.tap(for: .search))
        XCTAssertEqual(p.tap(for: .appsGrid), .rightCommand)
        p.setTap(.leftOption, for: .appsGrid)          // an action has one key
        XCTAssertEqual(p.modifierTaps, [.leftOption: .appsGrid])
        p.setTap(nil, for: .appsGrid)
        XCTAssertEqual(p.modifierTaps, [:])
    }

    func testRadialShortcutConflicts() {
        var p = ShortcutPrefs()
        p.radialMenu = KeyShortcut(keyCode: 15, modifiers: KeyShortcut.option, key: "R")
        XCTAssertEqual(p.conflict(p.radialMenu!, for: .search), "Radial menu")
        XCTAssertNotNil(p.conflict(ShortcutPrefs.defaultSearch, for: .radialMenu))
    }
}
