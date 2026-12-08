import XCTest
import CoreGraphics
@testable import DockKit

/// Rects are in AX coordinates: origin top-left of the primary display, y grows downward.
final class TiledResizeTests: XCTestCase {
    private let left = CGRect(x: 0, y: 25, width: 800, height: 600)
    private let right = CGRect(x: 802, y: 25, width: 700, height: 600)
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    func testSideBySideEdgesBothWays() {
        XCTAssertEqual(TiledResize.sharedEdge(left, right), .maxX)
        XCTAssertEqual(TiledResize.sharedEdge(right, left), .minX)
    }

    func testStackedEdgesUseTopLeftOrigin() {
        let top = CGRect(x: 0, y: 25, width: 800, height: 400)      // smaller y = higher on screen
        let bottom = CGRect(x: 0, y: 425, width: 800, height: 500)
        XCTAssertEqual(TiledResize.sharedEdge(top, bottom), .maxY)
        XCTAssertEqual(TiledResize.sharedEdge(bottom, top), .minY)
    }

    func testToleranceIsFourPoints() {
        XCTAssertNotNil(TiledResize.sharedEdge(left, right.offsetBy(dx: 2, dy: 0)))     // gap 4
        XCTAssertNil(TiledResize.sharedEdge(left, right.offsetBy(dx: 3, dy: 0)))        // gap 5
        XCTAssertNotNil(TiledResize.sharedEdge(left, right.offsetBy(dx: -6, dy: 0)))    // overlap 4
    }

    func testOverlapMustBeHalfTheShorterWindow() {
        let short = CGRect(x: 800, y: 25, width: 300, height: 200)
        XCTAssertEqual(TiledResize.sharedEdge(left, short.offsetBy(dx: 0, dy: 500)), .maxX) // exactly 100 of 200
        XCTAssertNil(TiledResize.sharedEdge(left, short.offsetBy(dx: 0, dy: 501)))         // 99 of 200
        XCTAssertNil(TiledResize.sharedEdge(left, short.offsetBy(dx: 0, dy: 700)))         // no overlap at all
    }

    func testCandidatesRejectClicksAwayFromEdgesCheaply() {
        let far = CGRect(x: 100, y: 700, width: 300, height: 200)
        // On the seam: the pressed window first, then only windows with an edge near the pointer.
        XCTAssertEqual(TiledResize.candidates(at: CGPoint(x: 803, y: 300), windows: [far, right, left]), [1, 2])
        // Middle of a window, or a front window covering a seam behind it: rejected before pair matching.
        XCTAssertNil(TiledResize.candidates(at: CGPoint(x: 400, y: 300), windows: [right, left]))
        let cover = CGRect(x: 600, y: 100, width: 400, height: 400)
        XCTAssertNil(TiledResize.candidates(at: CGPoint(x: 801, y: 300), windows: [cover, right, left]))
        // An edge but no neighbour near it.
        XCTAssertNil(TiledResize.candidates(at: CGPoint(x: 1, y: 300), windows: [left, far]))
    }

    func testPairNeedsPressNearTheSharedEdgeOnOneDisplay() {
        let hit = TiledResize.pair(at: CGPoint(x: 803, y: 300), windows: [right, left], displays: [screen])
        XCTAssertEqual(hit?.a, 0)              // frontmost window under the pointer
        XCTAssertEqual(hit?.b, 1)
        XCTAssertEqual(hit?.edge, .minX)
        XCTAssertNil(TiledResize.pair(at: CGPoint(x: 790, y: 300), windows: [left, right], displays: [screen]))  // 10 pt in
        XCTAssertNil(TiledResize.pair(at: CGPoint(x: 400, y: 300), windows: [left, right], displays: [screen]))
        // Two windows meeting at the seam between two displays aren't tiled.
        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let a = CGRect(x: 712, y: 25, width: 800, height: 600), b = CGRect(x: 1512, y: 25, width: 800, height: 600)
        XCTAssertNil(TiledResize.pair(at: CGPoint(x: 1511, y: 300), windows: [a, b], displays: [screen, second]))
    }

    func testFollowerTracksEachEdgeAndKeepsTheGap() {
        // Left window's right edge drags 100 pt right: the right window's left edge follows, far edge stays.
        let grown = CGRect(x: 0, y: 25, width: 900, height: 600)
        XCTAssertEqual(TiledResize.followerFrame(edge: .maxX, driverStart: left, driverNow: grown, followerStart: right),
                       CGRect(x: 902, y: 25, width: 600, height: 600))
        // Right window's left edge drags 100 pt left: the left window's right edge follows.
        let wider = CGRect(x: 702, y: 25, width: 800, height: 600)
        XCTAssertEqual(TiledResize.followerFrame(edge: .minX, driverStart: right, driverNow: wider, followerStart: left),
                       CGRect(x: 0, y: 25, width: 700, height: 600))
        // Top window's bottom edge drags down 50; bottom window's top edge follows.
        let top = CGRect(x: 0, y: 25, width: 800, height: 400), bottom = CGRect(x: 0, y: 425, width: 800, height: 500)
        XCTAssertEqual(TiledResize.followerFrame(edge: .maxY, driverStart: top, driverNow: CGRect(x: 0, y: 25, width: 800, height: 450),
                                                 followerStart: bottom), CGRect(x: 0, y: 475, width: 800, height: 450))
        XCTAssertEqual(TiledResize.followerFrame(edge: .minY, driverStart: bottom, driverNow: CGRect(x: 0, y: 375, width: 800, height: 550),
                                                 followerStart: top), CGRect(x: 0, y: 25, width: 800, height: 350))
    }

    func testFollowerStopsAtMinimumSize() {
        let tooFar = CGRect(x: 0, y: 25, width: 1350, height: 600)    // leaves the right window 152 wide
        XCTAssertNil(TiledResize.followerFrame(edge: .maxX, driverStart: left, driverNow: tooFar, followerStart: right))
        let justFits = CGRect(x: 0, y: 25, width: 1300, height: 600)  // leaves exactly 200
        XCTAssertEqual(TiledResize.followerFrame(edge: .maxX, driverStart: left, driverNow: justFits, followerStart: right)?.width, 200)
        let top = CGRect(x: 0, y: 25, width: 800, height: 400), bottom = CGRect(x: 0, y: 425, width: 800, height: 500)
        XCTAssertNil(TiledResize.followerFrame(edge: .maxY, driverStart: top, driverNow: CGRect(x: 0, y: 25, width: 800, height: 760),
                                               followerStart: bottom))   // 140 tall
    }

    func testMovingTheDriverStopsFollowing() {
        XCTAssertNil(TiledResize.followerFrame(edge: .maxX, driverStart: left, driverNow: left.offsetBy(dx: 50, dy: 0),
                                               followerStart: right))
    }
}
