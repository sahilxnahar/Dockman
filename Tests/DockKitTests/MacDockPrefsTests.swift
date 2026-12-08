import XCTest
import ConfigKit
@testable import DockKit

/// Phase A safety rules: writing to the real macOS Dock must never lose a tile, restore
/// must be exact, and a synced Dock must keep what the user added (docs/10 findings 1, 7, 8, 9).
final class MacDockPrefsTests: XCTestCase {

    // MARK: splice

    func testSpliceReordersSlotsAndLeavesEverythingElseInPlace() {
        // Uppercase = slot (an app Dockman shows); lowercase = a tile it doesn't model.
        let out = MacDockPrefs.splice(["A", "s", "B", "x", "C"], isSlot: { $0 == $0.uppercased() }, with: ["C", "A", "B"])
        XCTAssertEqual(out, ["C", "s", "A", "x", "B"])
    }

    func testSpliceRemovalDropsOnlyASlot() {
        let out = MacDockPrefs.splice(["A", "s", "B", "x"], isSlot: { $0 == $0.uppercased() }, with: ["B"])
        XCTAssertEqual(out, ["B", "s", "x"])
    }

    func testSpliceAddsNewAfterTheLastSlot() {
        let out = MacDockPrefs.splice(["A", "s", "B", "x"], isSlot: { $0 == $0.uppercased() }, with: ["A", "B", "C"])
        XCTAssertEqual(out, ["A", "s", "B", "C", "x"])
    }

    func testSpliceWithNoSlotsAppends() {
        XCTAssertEqual(MacDockPrefs.splice(["s"], isSlot: { _ in false }, with: ["A"]), ["s", "A"])
    }

    // MARK: writeBack (persistent-apps)

    private func appTile(_ path: String, label: String = "keep-me") -> [String: Any] {
        ["tile-type": "file-tile", "GUID": label,
         "tile-data": ["file-label": label,
                       "file-data": ["_CFURLString": URL(fileURLWithPath: path).absoluteString, "_CFURLStringType": 15]]]
    }
    private let spacer: [String: Any] = ["tile-type": "spacer-tile", "tile-data": [:] as [String: Any]]
    private func paths(_ tiles: [[String: Any]]) -> [String] {
        tiles.map { MacDockPrefs.appPath(ofTile: $0) ?? ($0["tile-type"] as? String ?? "?") }
    }

    func testWriteBackKeepsSpacersAndAppsOnUnpluggedDrives() {
        let tiles = [appTile("/Applications/A.app"), spacer, appTile("/Volumes/SANDISK/Off.app"),
                     appTile("/Applications/B.app")]
        let exists: (String) -> Bool = { !$0.hasPrefix("/Volumes/") }
        // The user swapped A and B on the synced Dock (which never showed Off.app or the spacer).
        let out = MacDockPrefs.writeBack(tiles: tiles, apps: ["/Applications/B.app", "/Applications/A.app"], exists: exists)
        XCTAssertEqual(paths(out), ["/Applications/B.app", "spacer-tile", "/Volumes/SANDISK/Off.app", "/Applications/A.app"])
    }

    func testWriteBackReusesExistingTilesAndCreatesNewOnes() {
        let tiles = [appTile("/Applications/A.app", label: "original")]
        let out = MacDockPrefs.writeBack(tiles: tiles, apps: ["/Applications/A.app", "/Applications/New.app"],
                                         exists: { _ in true })
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0]["GUID"] as? String, "original")   // metadata kept
        XCTAssertEqual(MacDockPrefs.appPath(ofTile: out[1]), "/Applications/New.app")
        XCTAssertEqual((out[1]["tile-data"] as? [String: Any])?["file-label"] as? String, "New")
    }

    func testAppPathIgnoresNonAppAndNonFileTiles() {
        XCTAssertNil(MacDockPrefs.appPath(ofTile: spacer))
        XCTAssertNil(MacDockPrefs.appPath(ofTile: appTile("/Users/me/Downloads")))
        var web = appTile("/x.app"); web["tile-data"] = ["file-data": ["_CFURLString": "https://example.com/x.app"]]
        XCTAssertNil(MacDockPrefs.appPath(ofTile: web))
    }

    // MARK: hide / restore

    func testRestorePutsBackTheUsersOwnDelay() {
        let saved = MacDockPrefs.Saved(autohide: false, autohideDelay: 0.2, tilesize: 61, magnification: true)
        let args = MacDockPrefs.restoreArgs(saved)
        XCTAssertTrue(args.contains(["write", "com.apple.dock", "autohide-delay", "-float", "0.2"]))
        XCTAssertTrue(args.contains(["write", "com.apple.dock", "autohide", "-bool", "false"]))
        XCTAssertTrue(args.contains(["write", "com.apple.dock", "tilesize", "-float", "61.0"]))
        XCTAssertTrue(args.contains(["write", "com.apple.dock", "magnification", "-bool", "true"]))
    }

    func testRestoreDeletesTheDelayWhenTheUserHadNoneOrOnlyOurs() {
        for delay in [nil, MacDockPrefs.hiddenDelay] as [Double?] {
            let saved = MacDockPrefs.Saved(autohide: true, autohideDelay: delay, tilesize: 48, magnification: false)
            XCTAssertTrue(MacDockPrefs.restoreArgs(saved).contains(["delete", "com.apple.dock", "autohide-delay"]))
        }
    }

    func testHideUsesTheMarkerDelay() {
        XCTAssertTrue(MacDockPrefs.hideArgs.contains(["write", "com.apple.dock", "autohide-delay", "-float", "1000.0"]))
    }

    // MARK: merge (synced Dock)

    private let a = DockItem.app(bundlePath: "/A.app", label: nil)
    private let b = DockItem.app(bundlePath: "/B.app", label: nil)
    private let c = DockItem.app(bundlePath: "/C.app", label: nil)
    private let downloads = DockItem.folder(path: "/Users/me/Downloads", label: nil, style: .grid)
    private let docs = DockItem.folder(path: "/Users/me/Documents", label: nil, style: .grid)

    func testMergeKeepsWhatTheUserAddedOnTheSyncedDock() {
        let current: [DockItem] = [a, b, .runningAppsZone, .widget(.clock), downloads, .widget(.trash)]
        let fresh: [DockItem] = [b, c, a, .runningAppsZone, .separator, downloads, docs, .widget(.trash)]
        let merged = MacDockPrefs.merge(current, fresh: fresh)
        XCTAssertEqual(merged, [b, c, a, .runningAppsZone, .widget(.clock), downloads, docs, .widget(.trash)])
    }

    func testMergeIntoAnEmptyDockTakesTheMacDock() {
        XCTAssertEqual(MacDockPrefs.merge([], fresh: [a, .widget(.trash)]), [a, .widget(.trash)])
    }

    // MARK: which displays get a window

    private let pinned = Binding(mode: .spaces, spaces: [SpaceRef(spaceID: 19, displayUUID: "BENQ")])

    func testPinnedDockOnlyOnItsDisplayWhenSpacesAreSeparate() {
        XCTAssertEqual(DockController.targetScreenIndices(uuids: ["BENQ", "BUILTIN"], binding: pinned,
                                                          spansDisplays: false, mainIndex: 1), [0])
    }

    func testPinnedDockOnEveryDisplayWhenDisplaysShareSpaces() {
        let main = Binding(mode: .spaces, spaces: [SpaceRef(spaceID: 3, displayUUID: "Main")])
        XCTAssertEqual(DockController.targetScreenIndices(uuids: ["BENQ", "BUILTIN"], binding: main,
                                                          spansDisplays: true, mainIndex: 1), [0, 1])
    }

    func testUnpluggedOwnerParksOneDockOnTheMainScreen() {
        XCTAssertEqual(DockController.targetScreenIndices(uuids: ["BUILTIN", "OTHER"], binding: pinned,
                                                          spansDisplays: false, mainIndex: 1), [1])
    }

    func testDisplayFilterStillApplies() {
        var b = Binding.allSpaces; b.displayUUIDs = ["BUILTIN"]
        XCTAssertEqual(DockController.targetScreenIndices(uuids: ["BENQ", "BUILTIN"], binding: b,
                                                          spansDisplays: false, mainIndex: 0), [1])
    }

    func testDockKeptToAnUnpluggedDisplayMovesToTheMainScreen() {
        var b = Binding.allSpaces; b.displayUUIDs = ["GONE"]
        XCTAssertEqual(DockController.targetScreenIndices(uuids: ["BENQ", "BUILTIN"], binding: b,
                                                          spansDisplays: false, mainIndex: 1), [1])
    }

    func testBehindWindowsIsOffForOldConfigsAndRoundTrips() throws {
        XCTAssertFalse(try JSONDecoder().decode(DockExtras.self, from: Data("{}".utf8)).behindWindows)
        var e = DockExtras(); e.behindWindows = true
        XCTAssertTrue(try JSONDecoder().decode(DockExtras.self, from: JSONEncoder().encode(e)).behindWindows)
    }
}
