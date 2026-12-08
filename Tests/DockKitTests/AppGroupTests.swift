import XCTest
import ConfigKit
@testable import DockKit

final class AppGroupTests: XCTestCase {
    private let a = DockItem.app(bundlePath: "/A.app", label: nil)
    private let b = DockItem.app(bundlePath: "/B.app", label: nil)
    private let c = DockItem.app(bundlePath: "/C.app", label: nil)
    private let file = DockItem.file(path: "/notes.txt", label: nil)

    func testDraggingAnAppOntoAnAppMakesAFolderInTheTargetsPlace() {
        let out = DockItemOps.groupApp([a, file, b], from: 2, onto: 0)
        XCTAssertEqual(out, [.appGroup(name: "Apps", apps: ["/A.app", "/B.app"]), file])
    }

    func testDraggingAnAppOntoAFolderAddsItAtTheEnd() {
        let folder = DockItem.appGroup(name: "Work", apps: ["/A.app", "/B.app"])
        XCTAssertEqual(DockItemOps.groupApp([c, folder], from: 0, onto: 1),
                       [.appGroup(name: "Work", apps: ["/A.app", "/B.app", "/C.app"])])
    }

    func testGroupingRefusesNonAppsSelfAndDuplicates() {
        let folder = DockItem.appGroup(name: "Work", apps: ["/A.app", "/B.app"])
        XCTAssertEqual(DockItemOps.groupApp([a, file], from: 0, onto: 1), [a, file])
        XCTAssertEqual(DockItemOps.groupApp([file, a], from: 0, onto: 1), [file, a])
        XCTAssertEqual(DockItemOps.groupApp([a, a], from: 0, onto: 1), [a, a])
        XCTAssertEqual(DockItemOps.groupApp([a, folder], from: 0, onto: 1), [a, folder])
        XCTAssertEqual(DockItemOps.groupApp([a, b], from: 0, onto: 0), [a, b])
        XCTAssertEqual(DockItemOps.groupApp([a, b], from: 5, onto: 0), [a, b])
    }

    func testAddToGroupSkipsAppsAlreadyIn() {
        let folder = DockItem.appGroup(name: "Work", apps: ["/A.app", "/B.app"])
        XCTAssertEqual(DockItemOps.addToGroup([folder], at: 0, apps: ["/B.app", "/C.app", "/C.app"]),
                       [.appGroup(name: "Work", apps: ["/A.app", "/B.app", "/C.app"])])
        XCTAssertEqual(DockItemOps.addToGroup([a], at: 0, apps: ["/C.app"]), [a])
    }

    func testRemovingDownToOneAppDissolvesTheFolderInPlace() {
        let three = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app", "/C.app"])
        XCTAssertEqual(DockItemOps.removeFromGroup([file, three], at: 1, app: "/B.app"),
                       [file, .appGroup(name: "W", apps: ["/A.app", "/C.app"])])
        let two = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app"])
        XCTAssertEqual(DockItemOps.removeFromGroup([file, two, c], at: 1, app: "/A.app"), [file, b, c])
        XCTAssertEqual(DockItemOps.removeFromGroup([two], at: 0, app: "/Z.app"), [two])
    }

    func testDroppingAnAppOutOfAFolderMovesIt() {
        let two = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app"])
        XCTAssertEqual(DockItemOps.removingFromGroups([two, c], apps: ["/B.app"]), [a, c])
        XCTAssertEqual(DockItemOps.removingFromGroups([two], apps: ["/A.app", "/B.app"]), [])
        XCTAssertEqual(DockItemOps.removingFromGroups([two, c], apps: ["/C.app"]), [two, c])
    }

    func testGroupOfOneIsAnAppAndOfNoneIsNothing() {
        XCTAssertNil(DockItemOps.group(name: "X", apps: []))
        XCTAssertEqual(DockItemOps.group(name: "X", apps: ["/A.app", "/A.app"]), a)
        XCTAssertEqual(DockItemOps.group(name: "X", apps: ["/A.app", "/B.app"]),
                       .appGroup(name: "X", apps: ["/A.app", "/B.app"]))
    }

    func testRenameTrimsAndIgnoresBlank() {
        let two = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app"])
        XCTAssertEqual(DockItemOps.renameGroup([two], at: 0, to: "  Dev  "), [.appGroup(name: "Dev", apps: ["/A.app", "/B.app"])])
        XCTAssertEqual(DockItemOps.renameGroup([two], at: 0, to: "   "), [two])
        XCTAssertEqual(DockItemOps.renameGroup([a], at: 0, to: "Dev"), [a])
    }

    func testAppsInFoldersCountAsPinnedSoTheRunningZoneSkipsThem() {
        let two = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app"])
        let pinned = DockItemOps.pinnedAppPaths([two, c, file])
        XCTAssertEqual(pinned, ["/A.app", "/B.app", "/C.app"])
        let running = ["/A.app", "/D.app"].map { RunningAppInfo(bundleID: nil, bundlePath: $0, name: $0, isActive: false) }
        XCTAssertEqual(RunningZone.apps(running: running, pinnedAppPaths: pinned).map(\.bundlePath), ["/D.app"])
    }

    func testBadgeTotalAddsNumbersAndSkipsTheRest() {
        XCTAssertEqual(AppGroupIcon.badgeTotal(["2", "3", "•"]), "5")
        XCTAssertNil(AppGroupIcon.badgeTotal(["•"]))
        XCTAssertNil(AppGroupIcon.badgeTotal([]))
    }

    func testSyncedDockMergeNeverPutsAFoldersAppsBackOrTouchesTheFolder() {
        let two = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app"])
        // The macOS Dock still lists A and B (Keep mode), plus C.
        let merged = MacDockPrefs.merge([two, c, .widget(.trash)], fresh: [a, b, c, .widget(.trash)])
        XCTAssertEqual(merged, [two, c, .widget(.trash)])
    }

    func testOldConfigsStillDecodeAndFoldersRoundTrip() throws {
        let items: [DockItem] = [a, .appGroup(name: "W", apps: ["/A.app", "/B.app"])]
        let data = try JSONEncoder().encode(items)
        XCTAssertEqual(try JSONDecoder().decode([DockItem].self, from: data), items)
    }
}
