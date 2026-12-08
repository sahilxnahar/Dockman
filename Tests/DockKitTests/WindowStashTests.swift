import XCTest
@testable import DockKit

final class WindowStashTests: XCTestCase {
    private let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let rightOfMain = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
    private let leftOfMain = CGRect(x: -1920, y: 0, width: 1920, height: 1080)

    func testSingleDisplayUsesNearerEdge() {
        let leftWin = CGRect(x: 100, y: 50, width: 600, height: 400)
        XCTAssertEqual(WindowStash.stashedOrigin(window: leftWin, display: main, others: []), CGPoint(x: 12 - 600, y: 50))
        let rightWin = CGRect(x: 800, y: 50, width: 600, height: 400)
        XCTAssertEqual(WindowStash.stashedOrigin(window: rightWin, display: main, others: []), CGPoint(x: 1440 - 12, y: 50))
    }

    func testNeverPushesOntoNeighbour() {
        let rightWin = CGRect(x: 800, y: 50, width: 600, height: 400)
        // Nearer edge (right) has a display: falls back to the free left edge.
        XCTAssertEqual(WindowStash.stashedOrigin(window: rightWin, display: main, others: [rightOfMain]),
                       CGPoint(x: 12 - 600, y: 50))
        // Displays on both sides: nowhere to go.
        XCTAssertNil(WindowStash.stashedOrigin(window: rightWin, display: main, others: [rightOfMain, leftOfMain]))
    }

    func testNeighbourOutsideWindowRowDoesNotBlock() {
        let win = CGRect(x: 800, y: 50, width: 600, height: 400)
        let lowerRight = CGRect(x: 1440, y: 900, width: 1920, height: 1080)   // below the window's rows
        XCTAssertEqual(WindowStash.stashedOrigin(window: win, display: main, others: [lowerRight]),
                       CGPoint(x: 1440 - 12, y: 50))
    }

    func testRestoreKeepsOriginalPlaceWhileOnScreen() {
        let screens = [(frame: main, visible: main)]
        let original = CGRect(x: 100, y: 50, width: 600, height: 400)
        XCTAssertEqual(WindowStash.restoredOrigin(original: original, current: original.offsetBy(dx: -688, dy: 0), screens: screens),
                       original.origin)
    }

    func testRestoreOffUnpluggedDisplayClampsOntoSliverDisplay() {
        // Visible frame of the main display, below a 25 pt menu bar.
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let screens = [(frame: main, visible: visible), (frame: leftOfMain, visible: leftOfMain)]
        // It was on a display to the right that is gone; its sliver sits on main's right edge.
        let original = CGRect(x: 2000, y: 600, width: 600, height: 400)
        let sliver = CGRect(x: 1428, y: 600, width: 600, height: 400)
        XCTAssertEqual(WindowStash.restoredOrigin(original: original, current: sliver, screens: screens),
                       CGPoint(x: 1440 - 600, y: 900 - 400))   // clamped on both axes
        // Bigger than the display: pinned to its top-left.
        let huge = CGRect(x: 3000, y: -500, width: 2000, height: 1200)
        XCTAssertEqual(WindowStash.restoredOrigin(original: huge, current: huge.offsetBy(dx: -1000, dy: 0), screens: screens),
                       CGPoint(x: 0, y: 25))
    }

    func testCocoaToAXFlip() {
        // A bottom-left visible frame under a 25 pt menu bar on a 900 pt primary display.
        XCTAssertEqual(WindowStash.axRect(CGRect(x: 0, y: 0, width: 1440, height: 875), primaryHeight: 900),
                       CGRect(x: 0, y: 25, width: 1440, height: 875))
        // A display stacked above the primary has negative AX y.
        XCTAssertEqual(WindowStash.axRect(CGRect(x: 0, y: 900, width: 1920, height: 1080), primaryHeight: 900),
                       CGRect(x: 0, y: -1080, width: 1920, height: 1080))
    }
}
