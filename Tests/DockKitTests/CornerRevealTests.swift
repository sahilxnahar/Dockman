import XCTest
import ConfigKit
@testable import DockKit

final class CornerRevealTests: XCTestCase {
    // A second display to the right of the first, AppKit coordinates.
    private let screen = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

    func testEachCornerHitsOnlyItsOwnSquare() {
        let points: [HidePrefs.RevealCorner: CGPoint] = [
            .topLeft: CGPoint(x: 1440, y: 1079), .topRight: CGPoint(x: 3359, y: 1080),
            .bottomLeft: CGPoint(x: 1441, y: 0), .bottomRight: CGPoint(x: 3359, y: 3),
        ]
        for (corner, p) in points {
            for other in HidePrefs.RevealCorner.allCases {
                XCTAssertEqual(Intellihide.inCorner(p, corner: other, screen: screen), other == corner, "\(corner) vs \(other)")
            }
        }
    }

    func testOutsideTheZoneOrScreenMisses() {
        XCTAssertFalse(Intellihide.inCorner(CGPoint(x: 1444, y: 0), corner: .bottomLeft, screen: screen))
        XCTAssertFalse(Intellihide.inCorner(CGPoint(x: 1440, y: 4), corner: .bottomLeft, screen: screen))
        XCTAssertFalse(Intellihide.inCorner(CGPoint(x: 1439, y: 0), corner: .bottomLeft, screen: screen))
        XCTAssertFalse(Intellihide.inCorner(CGPoint(x: 1440, y: 0), corner: .none, screen: screen))
        // x == maxX is the first column of the display to the right.
        XCTAssertFalse(Intellihide.inCorner(CGPoint(x: 3360, y: 0), corner: .bottomRight, screen: screen))
    }

    func testDecodeWithoutKeyAndRoundTrip() throws {
        let old = try JSONDecoder().decode(HidePrefs.self, from: Data(#"{"mode":"anyWindow","pressure":true}"#.utf8))
        XCTAssertEqual(old.revealCorner, .none)
        let bad = try JSONDecoder().decode(HidePrefs.self, from: Data(#"{"revealCorner":"middle"}"#.utf8))
        XCTAssertEqual(bad.revealCorner, .none)
        let prefs = HidePrefs(mode: .maximized, hideDelay: 1, pressure: true, revealCorner: .topRight)
        XCTAssertEqual(try JSONDecoder().decode(HidePrefs.self, from: JSONEncoder().encode(prefs)), prefs)
    }
}
