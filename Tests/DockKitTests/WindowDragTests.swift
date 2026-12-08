import XCTest
@testable import DockKit

final class WindowDragTests: XCTestCase {
    func testSegmentSplitsWidthEvenly() {
        XCTAssertEqual(WindowDrag.segment(x: 0, width: 60, count: 3), 0)
        XCTAssertEqual(WindowDrag.segment(x: 19.9, width: 60, count: 3), 0)
        XCTAssertEqual(WindowDrag.segment(x: 20, width: 60, count: 3), 1)
        XCTAssertEqual(WindowDrag.segment(x: 45, width: 60, count: 3), 2)
        XCTAssertEqual(WindowDrag.segment(x: 60, width: 60, count: 3), 2)   // right edge stays in the last
    }

    func testSegmentOutsideOrEmpty() {
        XCTAssertNil(WindowDrag.segment(x: -1, width: 60, count: 3))
        XCTAssertNil(WindowDrag.segment(x: 61, width: 60, count: 3))
        XCTAssertNil(WindowDrag.segment(x: 10, width: 60, count: 0))
        XCTAssertNil(WindowDrag.segment(x: 0, width: 0, count: 3))
    }

    func testTokenRoundTripAndRejectsJunk() {
        let parsed = WindowDrag.parse(WindowDrag.token(pid: 412, windowID: 9001))
        XCTAssertEqual(parsed?.pid, 412)
        XCTAssertEqual(parsed?.windowID, 9001)
        for bad in ["", "12", "a:b", "0:5", "5:0", "-3:5", "1:2:3"] { XCTAssertNil(WindowDrag.parse(bad), bad) }
    }
}
