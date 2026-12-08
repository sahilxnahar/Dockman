import XCTest
import CoreGraphics
import SpacesKit
@testable import DockKit

final class WindowToDesktopTests: XCTestCase {
    private typealias W = WindowToDesktop

    // MARK: Grab point

    func testGrabPointDefaultsToTopCentre() {
        let p = W.grabPoint(window: CGRect(x: 100, y: 50, width: 800, height: 600), title: nil)
        XCTAssertEqual(p, CGPoint(x: 500, y: 62))
    }

    func testGrabPointGoesPastTitleText() {
        let window = CGRect(x: 100, y: 50, width: 800, height: 600)
        let title = CGRect(x: 450, y: 54, width: 100, height: 16)
        XCTAssertEqual(W.grabPoint(window: window, title: title), CGPoint(x: 566, y: 62))
    }

    func testGrabPointIgnoresTitleOutsideTheTitleBar() {
        let window = CGRect(x: 0, y: 0, width: 400, height: 300)
        XCTAssertEqual(W.grabPoint(window: window, title: CGRect(x: 10, y: 200, width: 50, height: 16)),
                       CGPoint(x: 200, y: 12))
        XCTAssertEqual(W.grabPoint(window: window, title: CGRect(x: 300, y: 4, width: 80, height: 16)),
                       CGPoint(x: 200, y: 12), "no room right of the title")
    }

    func testGrabPointStaysInsideNarrowWindows() {
        XCTAssertEqual(W.grabPoint(window: CGRect(x: 0, y: 0, width: 120, height: 80), title: nil).x, 60)
    }

    // MARK: Topology

    private func space(_ id: UInt64, _ type: SpaceType = .user) -> SpaceInfo { SpaceInfo(id: id, uuid: nil, type: type) }

    func testDisplayHoldingFindsTheWindowsOwnDisplay() {
        let topo = SpacesTopology(displays: [
            ManagedDisplay(displayIdentifier: "A", currentSpace: nil, spaces: [space(1), space(2, .fullscreen)]),
            ManagedDisplay(displayIdentifier: "B", currentSpace: nil, spaces: [space(4)]),
        ], spansDisplays: false)
        XCTAssertEqual(W.display(holding: 4, in: topo)?.displayIdentifier, "B")
        XCTAssertEqual(W.display(holding: 2, in: topo)?.displayIdentifier, "A")
        XCTAssertNil(W.display(holding: 9, in: topo))
    }

    // MARK: Screens

    func testGrabPointMustBeOnAScreen() {
        // Primary 1000x800 at the origin, a second screen to its right; AX y grows downward.
        let screens = [NSRect(x: 0, y: 0, width: 1000, height: 800), NSRect(x: 1000, y: 200, width: 500, height: 600)]
        XCTAssertTrue(W.isOnScreen(CGPoint(x: 500, y: 12), screens: screens, primaryHeight: 800))
        XCTAssertTrue(W.isOnScreen(CGPoint(x: 1200, y: 100), screens: screens, primaryHeight: 800))
        XCTAssertFalse(W.isOnScreen(CGPoint(x: 1200, y: 700), screens: screens, primaryHeight: 800), "below the second screen")
        XCTAssertFalse(W.isOnScreen(CGPoint(x: -5, y: 12), screens: screens, primaryHeight: 800))
        XCTAssertFalse(W.isOnScreen(CGPoint(x: 500, y: -30), screens: screens, primaryHeight: 800), "title bar above the screen")
    }

    func testAppKitRectFlipsY() {
        XCTAssertEqual(W.appKitRect(CGRect(x: 10, y: 20, width: 100, height: 50), primaryHeight: 1000),
                       NSRect(x: 10, y: 930, width: 100, height: 50))
    }
}
