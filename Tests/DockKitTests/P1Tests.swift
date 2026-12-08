import XCTest
import ConfigKit
@testable import DockKit

/// P1 items from docs/11: intellihide, pressure, AX back-off, Downloads progress, login items.
final class P1Tests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let dock = CGRect(x: 400, y: 900, width: 700, height: 70)   // bottom Dock, top-left coordinates

    func testIntellihideModes() {
        let clear = [Intellihide.Window(pid: 1, bounds: CGRect(x: 0, y: 40, width: 800, height: 600))]
        let touching = [Intellihide.Window(pid: 2, bounds: CGRect(x: 300, y: 300, width: 900, height: 650))]
        let full = [Intellihide.Window(pid: 3, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))]
        XCTAssertTrue(Intellihide.shouldHide(mode: .always, dock: dock, display: display, windows: [], frontPID: nil))
        XCTAssertFalse(Intellihide.shouldHide(mode: .anyWindow, dock: dock, display: display, windows: clear, frontPID: 1))
        XCTAssertTrue(Intellihide.shouldHide(mode: .anyWindow, dock: dock, display: display, windows: touching, frontPID: 1))
        // Focused app: only the front app's window counts.
        XCTAssertFalse(Intellihide.shouldHide(mode: .focusedApp, dock: dock, display: display, windows: touching, frontPID: 1))
        XCTAssertTrue(Intellihide.shouldHide(mode: .focusedApp, dock: dock, display: display, windows: touching, frontPID: 2))
        // Maximised: a big window touching isn't enough; one filling the display is.
        XCTAssertFalse(Intellihide.shouldHide(mode: .maximized, dock: dock, display: display, windows: touching, frontPID: 2))
        XCTAssertTrue(Intellihide.shouldHide(mode: .maximized, dock: dock, display: display, windows: full, frontPID: 3))
    }

    func testPushCountsOnlyTowardTheEdge() {
        XCTAssertEqual(Intellihide.push(edge: .bottom, dx: 0, dy: 12), 12)
        XCTAssertEqual(Intellihide.push(edge: .bottom, dx: 0, dy: -12), 0)
        XCTAssertEqual(Intellihide.push(edge: .left, dx: -5, dy: 0), 5)
        XCTAssertEqual(Intellihide.push(edge: .right, dx: 5, dy: 9), 5)
        XCTAssertEqual(Intellihide.push(edge: .top, dx: 0, dy: -7), 7)
    }

    func testHidePrefsDecodeOldConfigsAndClamp() throws {
        let old = try JSONDecoder().decode(Behavior.self, from: Data(#"{"autoHide":true}"#.utf8))
        XCTAssertEqual(old.hiding, HidePrefs())
        let odd = try JSONDecoder().decode(HidePrefs.self, from: Data(#"{"mode":"anyWindow","hideDelay":9,"pressure":true}"#.utf8))
        XCTAssertEqual(odd, HidePrefs(mode: .anyWindow, hideDelay: 2, pressure: true))
        let unknown = try JSONDecoder().decode(HidePrefs.self, from: Data(#"{"mode":"someday"}"#.utf8))
        XCTAssertEqual(unknown.mode, .always)
    }

    func testBackoffRestsATimedOutAppThenForgivesIt() {
        var clock = Date(timeIntervalSince1970: 0)
        let b = AXBackoff(now: { clock })
        XCTAssertFalse(b.isResting(42))
        b.record(42, timedOut: true)
        XCTAssertTrue(b.isResting(42))
        clock += 31
        XCTAssertFalse(b.isResting(42))
        b.record(42, timedOut: true)          // second timeout: 60 s
        clock += 45
        XCTAssertTrue(b.isResting(42))
        b.record(42, timedOut: false)         // answered in time
        XCTAssertFalse(b.isResting(42))
        XCTAssertFalse(b.isResting(7))
    }

    func testDownloadsOverallProgress() {
        XCTAssertNil(DownloadProgress.overall([]))
        XCTAssertEqual(DownloadProgress.overall([(completed: 0, total: -1)]), 0)       // size not known yet
        XCTAssertEqual(DownloadProgress.overall([(completed: 50, total: 100), (completed: 150, total: 300)]), 0.5)
    }

    func testAppleScriptQuoting() {
        XCTAssertEqual(LoginItems.quoted(#"/Apps/My "Best" App\.app"#), #""/Apps/My \"Best\" App\\.app""#)
    }
}
