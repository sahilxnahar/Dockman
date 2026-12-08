import XCTest
import ConfigKit
@testable import DockKit

final class BackgroundDimTests: XCTestCase {
    typealias D = BackgroundDim
    let own: pid_t = 1
    let app: pid_t = 50
    let other: pid_t = 60
    let main: CGDirectDisplayID = 10
    let side: CGDirectDisplayID = 20
    var displays: [CGDirectDisplayID: CGRect] {
        [main: CGRect(x: 0, y: 0, width: 1440, height: 900), side: CGRect(x: 1440, y: 0, width: 1920, height: 1080)]
    }

    func win(_ id: CGWindowID, pid: pid_t, layer: Int = 0, _ rect: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
             alpha: Double = 1) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: layer, kCGWindowAlpha as String: NSNumber(value: alpha),
         kCGWindowBounds as String: rect.dictionaryRepresentation]
    }

    func plan(_ info: [[String: Any]], front: pid_t? = 50, others: Bool = true) -> D.Plan? {
        D.plan(info: info, frontPID: front, ownPID: own, displays: displays, dimOtherDisplays: others)
    }

    func testSitsUnderFrontAppsFirstNormalWindow() {
        let info = [win(1, pid: other, layer: 25), win(2, pid: app, layer: 0, CGRect(x: 0, y: 0, width: 1, height: 1)),
                    win(3, pid: app, alpha: 0), win(4, pid: other), win(5, pid: app), win(6, pid: app)]
        XCTAssertEqual(plan(info), D.Plan(below: 5, displays: [main, side]))
    }

    func testPopupsAndSheetsStayAboveTheHaze() {
        let doc = CGRect(x: 100, y: 100, width: 800, height: 600)
        let sheet = CGRect(x: 250, y: 128, width: 500, height: 300)      // inside its parent
        let list = CGRect(x: 260, y: 140, width: 300, height: 150)       // a list inside the sheet
        // Without Accessibility: walk down through windows lying inside the next one.
        XCTAssertEqual(plan([win(7, pid: app, list), win(6, pid: app, sheet), win(5, pid: app, doc), win(4, pid: other)])?.below, 5)
        // A separate same-size window behind is not a parent.
        XCTAssertEqual(plan([win(5, pid: app, doc), win(6, pid: app, doc)])?.below, 5)
        // A popup spilling outside its window stops the walk without Accessibility...
        let spill = CGRect(x: 700, y: 150, width: 400, height: 200)
        let info = [win(8, pid: app, spill), win(5, pid: app, doc), win(4, pid: other)]
        XCTAssertEqual(plan(info)?.below, 8)
        // ...but the Accessibility main window wins when it is on screen; an off-screen one is ignored.
        XCTAssertEqual(D.plan(info: info, frontPID: app, ownPID: own, mainWindow: 5, displays: displays,
                              dimOtherDisplays: true)?.below, 5)
        XCTAssertEqual(D.plan(info: info, frontPID: app, ownPID: own, mainWindow: 99, displays: displays,
                              dimOtherDisplays: true)?.below, 8)
    }

    func testNoDimWhenDockmanFrontOrNoWindowOrNoFrontApp() {
        let info = [win(4, pid: other), win(5, pid: own)]
        XCTAssertNil(plan(info, front: own))
        XCTAssertNil(plan(info, front: app), "front app without windows (Finder on the desktop)")
        XCTAssertNil(plan(info, front: nil))
    }

    func testNoDimWhenFrontWindowFillsItsDisplay() {
        XCTAssertNil(plan([win(5, pid: app, CGRect(x: 1440, y: 0, width: 1920, height: 1080)), win(4, pid: other)]))
        // A maximized window below the menu bar is not full screen.
        XCTAssertNotNil(plan([win(5, pid: app, CGRect(x: 0, y: 25, width: 1440, height: 875))]))
    }

    func testOnlyFrontDisplayWhenOtherDisplaysOff() {
        XCTAssertEqual(plan([win(5, pid: app, CGRect(x: 1500, y: 100, width: 600, height: 400))], others: false)?.displays, [side])
        // Straddling: the display holding its center wins.
        XCTAssertEqual(plan([win(5, pid: app, CGRect(x: 1000, y: 100, width: 600, height: 400))], others: false)?.displays, [main])
    }

    func testInPlaceOnlyWhenOurOverlayIsNextNormalWindow() {
        XCTAssertTrue(D.isInPlace(info: [win(5, pid: app), win(9, pid: other, layer: 3), win(7, pid: own), win(4, pid: other)],
                                  below: 5, ownPID: own))
        XCTAssertFalse(D.isInPlace(info: [win(5, pid: app), win(4, pid: other), win(7, pid: own)], below: 5, ownPID: own))
        XCTAssertFalse(D.isInPlace(info: [win(7, pid: own)], below: 5, ownPID: own))
    }

    func testOpacityAndPrefsClamp() {
        XCTAssertEqual(D.effectiveOpacity(0.3, increaseContrast: false), 0.3, accuracy: 0.001)
        XCTAssertEqual(D.effectiveOpacity(0.3, increaseContrast: true), 0.45, accuracy: 0.001)
        XCTAssertEqual(D.effectiveOpacity(0.65, increaseContrast: true), 0.7, accuracy: 0.001)
        XCTAssertEqual(DimPrefs(opacity: 2).opacity, 0.7)
        XCTAssertEqual(DimPrefs(opacity: 0).opacity, 0.05)
        let decoded = try? JSONDecoder().decode(DimPrefs.self, from: Data(#"{"enabled":true,"opacity":"x"}"#.utf8))
        XCTAssertEqual(decoded, DimPrefs(enabled: true))
    }
}
