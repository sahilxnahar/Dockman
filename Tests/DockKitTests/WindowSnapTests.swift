import XCTest
@testable import DockKit

final class WindowSnapTests: XCTestCase {
    // A secondary-style visible frame: offset origin, menu bar and Dock already excluded.
    private let visible = CGRect(x: 100, y: 50, width: 1000, height: 800)
    private let window = CGRect(x: 300, y: 300, width: 400, height: 300)

    private func snap(_ t: WindowSnap.Target, _ w: CGRect? = nil, _ v: CGRect? = nil) -> CGRect {
        WindowSnap.frame(for: t, window: w ?? window, visible: v ?? visible)
    }

    func testHalves() {
        XCTAssertEqual(snap(.leftHalf), CGRect(x: 100, y: 50, width: 500, height: 800))
        XCTAssertEqual(snap(.rightHalf), CGRect(x: 600, y: 50, width: 500, height: 800))
        // AppKit y grows upward, so the top half sits at the higher y.
        XCTAssertEqual(snap(.topHalf), CGRect(x: 100, y: 450, width: 1000, height: 400))
        XCTAssertEqual(snap(.bottomHalf), CGRect(x: 100, y: 50, width: 1000, height: 400))
    }

    func testMaximizeFillsVisibleFrame() {
        XCTAssertEqual(snap(.maximize), visible)
    }

    func testCenterKeepsSize() {
        XCTAssertEqual(snap(.center), CGRect(x: 400, y: 300, width: 400, height: 300))
    }

    func testOddSizesTileWithoutGapOrOverlap() {
        let odd = CGRect(x: 0, y: 0, width: 1001, height: 801)
        let l = snap(.leftHalf, nil, odd), r = snap(.rightHalf, nil, odd)
        XCTAssertEqual(l.maxX, r.minX)
        XCTAssertEqual(l.width + r.width, 1001)
        let b = snap(.bottomHalf, nil, odd), t = snap(.topHalf, nil, odd)
        XCTAssertEqual(b.maxY, t.minY)
        XCTAssertEqual(t.maxY, odd.maxY)
        for f in [l, r, b, t] { XCTAssertEqual(f.minX, f.minX.rounded()); XCTAssertEqual(f.minY, f.minY.rounded()) }
    }

    func testWindowBiggerThanScreenIsClampedInside() {
        let huge = CGRect(x: -500, y: -500, width: 3000, height: 2000)
        for t in [WindowSnap.Target.center, .nextDisplay] {
            let f = snap(t, huge)
            XCTAssertEqual(f, visible, "\(t)")
        }
    }

    func testNextDisplayCentresOnDestination() {
        let other = CGRect(x: -1440, y: 0, width: 1440, height: 875)
        let f = snap(.nextDisplay, window, other)
        XCTAssertEqual(f.size, window.size)
        XCTAssertTrue(other.contains(f))
    }
}
