import XCTest
import ConfigKit
@testable import DockKit

final class TaskbarTests: XCTestCase {
    let left = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

    func win(_ app: String, _ key: Int, x: CGFloat = 100, minimized: Bool = false, focused: Bool = false) -> TaskbarWindow {
        TaskbarWindow(appPath: app, title: "\(app) \(key)", frame: CGRect(x: x, y: 100, width: 600, height: 400),
                      minimized: minimized, focused: focused, key: key)
    }

    // MARK: Which display

    func testAXFrameFlipsToCocoa() {
        let r = Taskbar.cocoaRect(axOrigin: CGPoint(x: 10, y: 25), size: CGSize(width: 300, height: 200), primaryHeight: 900)
        XCTAssertEqual(r, CGRect(x: 10, y: 675, width: 300, height: 200))
    }

    func testWindowBelongsToScreenWithLargestOverlap() {
        let screens = [left, right]
        XCTAssertEqual(Taskbar.screenIndex(of: CGRect(x: 1300, y: 0, width: 400, height: 300), screens: screens), 1)
        XCTAssertEqual(Taskbar.screenIndex(of: CGRect(x: 1200, y: 0, width: 400, height: 300), screens: screens), 0)
        XCTAssertNil(Taskbar.screenIndex(of: CGRect(x: -5000, y: 0, width: 100, height: 100), screens: screens))
    }

    func testOnlyThisDisplaysWindowsAreShown() {
        let all = [win("/A.app", 1, x: 100), win("/A.app", 2, x: 2000), win("/B.app", 3, x: 1500)]
        let here = Taskbar.windows(all, on: right, screens: [left, right], appOrder: [], previous: [])
        XCTAssertEqual(here.map(\.key), [2, 3])
        XCTAssertTrue(Taskbar.windows(all, on: CGRect(x: 9, y: 9, width: 9, height: 9),
                                      screens: [left, right], appOrder: [], previous: []).isEmpty)
    }

    // MARK: Ordering and grouping

    func testGroupedByAppInDockOrderAndStable() {
        let all = [win("/B.app", 1), win("/A.app", 2), win("/C.app", 3), win("/B.app", 4)]
        let first = Taskbar.windows(all, on: left, screens: [left], appOrder: ["/A.app", "/B.app"], previous: [])
        XCTAssertEqual(first.map(\.key), [2, 1, 4, 3])   // A, then B's two, then unlisted C
        // Accessibility reorders B's windows front to back after a focus change; chips must not jump.
        let reordered = [win("/B.app", 4), win("/A.app", 2), win("/C.app", 3), win("/B.app", 1), win("/B.app", 5)]
        let next = Taskbar.windows(reordered, on: left, screens: [left], appOrder: ["/A.app", "/B.app"],
                                   previous: first.map(\.key))
        XCTAssertEqual(next.map(\.key), [2, 1, 4, 5, 3])   // new window 5 joins the end of its app
    }

    func testChipsPerWindowOrPerApp() {
        let ws = [win("/A.app", 1), win("/A.app", 2), win("/B.app", 3)]
        XCTAssertEqual(Taskbar.chips(ws, groupByApp: false).count, 3)
        let grouped = Taskbar.chips(ws, groupByApp: true)
        XCTAssertEqual(grouped.map(\.appPath), ["/A.app", "/B.app"])
        XCTAssertEqual(grouped[0].windows.count, 2)
    }

    // MARK: Width

    func testChipsKeepPreferredWidthWhenRoomy() {
        let f = Taskbar.fit(count: 3, preferred: 180, available: 1000, gap: 8, minimum: 80)
        XCTAssertEqual(f.width, 180); XCTAssertEqual(f.shown, 3)
        let unbounded = Taskbar.fit(count: 3, preferred: 180, available: .greatestFiniteMagnitude, gap: 8, minimum: 80)
        XCTAssertEqual(unbounded.shown, 3)
    }

    func testChipsShrinkEquallyThenStopAtMinimum() {
        let f = Taskbar.fit(count: 4, preferred: 180, available: 424, gap: 8, minimum: 80)
        XCTAssertEqual(f.width, 100); XCTAssertEqual(f.shown, 4)
        let tight = Taskbar.fit(count: 10, preferred: 180, available: 400, gap: 8, minimum: 80)
        XCTAssertEqual(tight.width, 80); XCTAssertEqual(tight.shown, 4)   // 4×80 + 3×8 = 344 ≤ 400 < 432
        XCTAssertEqual(Taskbar.fit(count: 2, preferred: 180, available: 0, gap: 8, minimum: 80).shown, 0)
    }

    // MARK: Click

    func testClickRaisesBackgroundRestoresMinimisedMinimisesFront() {
        XCTAssertEqual(Taskbar.click(minimized: [false], focused: nil), .raise(0))
        XCTAssertEqual(Taskbar.click(minimized: [true], focused: nil), .raise(0))      // raise restores
        XCTAssertEqual(Taskbar.click(minimized: [false], focused: 0), .minimize(0))
        XCTAssertNil(Taskbar.click(minimized: [], focused: nil))
    }

    func testGroupedChipStepsThroughWindowsWhenAppInFront() {
        XCTAssertEqual(Taskbar.click(minimized: [false, true, false], focused: 0), .raise(2))
        XCTAssertEqual(Taskbar.click(minimized: [false, true, false], focused: 2), .raise(0))
        XCTAssertEqual(Taskbar.click(minimized: [false, true], focused: 0), .minimize(0))
        XCTAssertEqual(Taskbar.click(minimized: [true, false], focused: nil), .raise(1))
    }

    // MARK: VoiceOver and settings

    func testAccessibilityLabels() {
        let one = Taskbar.Chip(appPath: "/Notes.app", windows: [win("/Notes.app", 1, minimized: true)])
        XCTAssertEqual(Taskbar.accessibilityLabel(one, appName: "Notes"), "/Notes.app 1, Notes, minimised")
        let group = Taskbar.Chip(appPath: "/S.app", windows: [win("/S.app", 1, focused: true), win("/S.app", 2)])
        XCTAssertEqual(Taskbar.accessibilityLabel(group, appName: "Safari"), "Safari, 2 windows, active")
    }

    func testOldSettingsLoadAsIconsAndWidthIsClamped() throws {
        let old = try JSONDecoder().decode(Behavior.self, from: Data(#"{"autoHide":true}"#.utf8))
        XCTAssertEqual(old.taskbar, TaskbarPrefs())
        XCTAssertEqual(old.taskbar.show, .icons)
        let odd = try JSONDecoder().decode(TaskbarPrefs.self,
                                           from: Data(#"{"show":"ribbon","chipWidth":9999,"groupByApp":true}"#.utf8))
        XCTAssertEqual(odd.show, .icons)
        XCTAssertEqual(odd.chipWidth, TaskbarPrefs.widthRange.upperBound)
        XCTAssertTrue(odd.groupByApp)
        var b = Behavior(); b.taskbar = TaskbarPrefs(show: .taskbar, chipWidth: 120, groupByApp: true)
        XCTAssertEqual(try JSONDecoder().decode(Behavior.self, from: JSONEncoder().encode(b)), b)
    }

    func testAppOrderIsPinnedThenZone() {
        let items: [DockItem] = [.app(bundlePath: "/A.app", label: nil), .separator,
                                 .appGroup(name: "G", apps: ["/B.app", "/C.app"]), .runningAppsZone]
        let zone = [RunningAppInfo(bundleID: nil, bundlePath: "/Z.app", name: "Z", isActive: false)]
        XCTAssertEqual(DockContentView.appOrder(items: items, zone: zone), ["/A.app", "/B.app", "/C.app", "/Z.app"])
    }
}
