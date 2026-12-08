import XCTest
@testable import DockKit
import ConfigKit

@MainActor
final class ReviewCTests: XCTestCase {
    private let a = DockItem.app(bundlePath: "/Applications/A.app", label: nil)
    private let b = DockItem.app(bundlePath: "/Applications/B.app", label: nil)
    private let c = DockItem.app(bundlePath: "/Applications/C.app", label: nil)

    func testLiveIndexFollowsTheItemAfterTheDockShifts() {
        let view = DockContentView(frame: .zero)
        view.configure(items: [a, b, c], iconSize: 40, running: [])
        XCTAssertEqual(view.liveIndex(of: c, was: 2), 2)
        view.configure(items: [b, c], iconSize: 40, running: [])          // a sync removed A while the menu was open
        XCTAssertEqual(view.liveIndex(of: c, was: 2), 1, "slot 2 is gone: find C where it moved")
        XCTAssertEqual(view.liveIndex(of: b, was: 1), 0, "slot 1 now holds C: never act on it for B")
        XCTAssertNil(view.liveIndex(of: a, was: 0), "A is gone: do nothing")
    }

    func testLiveIndexNeverGuessesBetweenRepeatedSeparators() {
        let view = DockContentView(frame: .zero)
        view.configure(items: [a, .separator, b, .separator, c], iconSize: 40, running: [])
        XCTAssertEqual(view.liveIndex(of: .separator, was: 3), 3)
        view.configure(items: [.separator, b, .separator, c], iconSize: 40, running: [])   // a sync removed A
        XCTAssertNil(view.liveIndex(of: .separator, was: 3), "two separators: can't tell which was clicked")
        view.configure(items: [b, .separator, c], iconSize: 40, running: [])
        XCTAssertEqual(view.liveIndex(of: .separator, was: 3), 1, "only one left: it's the one")
    }

    func testKeyboardFocusSurvivesARebuildAndClamps() {
        let view = DockContentView(frame: .zero)
        view.configure(items: [a, b, c], iconSize: 40, running: [])
        view.keyboardIndex = 2
        view.configure(items: [a, b], iconSize: 40, running: [])
        XCTAssertEqual(view.keyboardIndex, 1)
        let cells = view.focusableViews.compactMap { $0 as? DockItemCell }
        XCTAssertEqual(cells.count, 2)
    }
}
