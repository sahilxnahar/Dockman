import XCTest
import ConfigKit
@testable import DockKit

/// Regressions for the second December review.
final class SecondReviewTests: XCTestCase {
    private let a = DockItem.app(bundlePath: "/A.app", label: nil)
    private let b = DockItem.app(bundlePath: "/B.app", label: nil)
    private let zoom = DockItem.app(bundlePath: "/Zoom.app", label: nil)
    private let docs = DockItem.folder(path: "/Docs", label: nil, style: .grid)

    func testOutsideChangesAreOnlyWhatDockmanDidNotWrite() {
        let change = MacDockPrefs.externalChanges(known: ["/A.app", "/B.app"], fresh: ["/A.app", "/Zoom.app"])
        XCTAssertEqual(change.added, ["/Zoom.app"])
        XCTAssertEqual(change.removed, ["/B.app"])
        let none = MacDockPrefs.externalChanges(known: ["/A.app"], fresh: ["/A.app"])
        XCTAssertTrue(none.added.isEmpty && none.removed.isEmpty)
    }

    func testOldSnapshotPicksUpAppsPinnedAndUnpinnedSince() {
        let snapshot: [DockItem] = [a, b, .runningAppsZone, docs]
        // Zoom pinned outside Dockman, B unpinned: restoring the snapshot keeps Zoom and drops B.
        XCTAssertEqual(MacDockPrefs.applyExternal(snapshot, added: ["/Zoom.app"], removed: ["/B.app"]),
                       [a, zoom, .runningAppsZone, docs])
        // An app already in a folder isn't added twice; one unpinned leaves its folder too.
        let grouped: [DockItem] = [.appGroup(name: "W", apps: ["/A.app", "/Zoom.app", "/B.app"])]
        XCTAssertEqual(MacDockPrefs.applyExternal(grouped, added: ["/Zoom.app"], removed: ["/B.app"]),
                       [.appGroup(name: "W", apps: ["/A.app", "/Zoom.app"])])
    }

    func testMovingAnAppOutOfAFolderPutsItBackOnTheDock() {
        let three = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app", "/Zoom.app"])
        XCTAssertEqual(DockItemOps.moveOutOfGroup([docs, three], at: 1, app: "/B.app"),
                       [docs, .appGroup(name: "W", apps: ["/A.app", "/Zoom.app"]), b])
        let two = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app"])
        XCTAssertEqual(DockItemOps.moveOutOfGroup([two, docs], at: 0, app: "/A.app"), [b, a, docs])
        XCTAssertEqual(DockItemOps.moveOutOfGroup([two], at: 0, app: "/Q.app"), [two])
    }

    func testDropIndexAccountsForAFolderThatEmpties() {
        let two = DockItem.appGroup(name: "W", apps: ["/A.app", "/B.app"])
        let items: [DockItem] = [two, docs, zoom]
        let apps: Set<String> = ["/A.app", "/B.app"]
        let at = DockItemOps.indexAfterRemovingFromGroups(items, apps: apps, index: 2)
        XCTAssertEqual(at, 1)
        let base = DockItemOps.removingFromGroups(items, apps: apps)
        XCTAssertEqual(DockItemOps.insert(base, [a, b], at: at), [docs, a, b, zoom])   // still just before Zoom
        // A folder that keeps an app still counts.
        XCTAssertEqual(DockItemOps.indexAfterRemovingFromGroups(items, apps: ["/A.app"], index: 2), 2)
    }
}
