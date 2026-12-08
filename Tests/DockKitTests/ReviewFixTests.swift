import XCTest
import ConfigKit
@testable import DockKit

/// Regressions for the December review: Dock size on upgrade, removed folders, tile parsing, file checks.
final class ReviewFixTests: XCTestCase {

    func testRecoveredIgnoresDockmansShrunkSize() {
        let s = MacDockPrefs.recovered(liveTile: MacDockPrefs.hiddenTilesize, liveMagnify: false,
                                       legacyTile: 64, legacyMagnify: true, autohide: false)
        XCTAssertEqual(s.tilesize, 64)
        XCTAssertTrue(s.magnification)
        let fallback = MacDockPrefs.recovered(liveTile: MacDockPrefs.hiddenTilesize, liveMagnify: false,
                                              legacyTile: nil, legacyMagnify: nil, autohide: true)
        XCTAssertEqual(fallback.tilesize, 48)
        XCTAssertTrue(fallback.autohide)
        // A Dock never shrunk by Dockman keeps its own live size.
        XCTAssertEqual(MacDockPrefs.recovered(liveTile: 72, liveMagnify: true, legacyTile: 64,
                                              legacyMagnify: false, autohide: false).tilesize, 72)
    }

    func testRemovedFoldersStayRemovedUntilAddedBack() {
        let docs = DockItem.folder(path: "/Users/x/Documents", label: nil, style: .grid)
        let removed = MacDockPrefs.removedPaths([], old: [docs], new: [])
        XCTAssertEqual(removed, ["/Users/x/Documents"])
        XCTAssertFalse(MacDockPrefs.merge([.separator], fresh: [docs], removed: removed).contains(docs))
        XCTAssertTrue(MacDockPrefs.removedPaths(removed, old: [], new: [docs]).isEmpty)
    }

    func testSchemelessAppTileIsReadAsAnApp() {
        let tile: [String: Any] = ["tile-type": "file-tile",
                                   "tile-data": ["file-data": ["_CFURLString": "/Applications/Safari.app/"]]]
        XCTAssertEqual(MacDockPrefs.appPath(ofTile: tile).map { ($0 as NSString).standardizingPath },
                       "/Applications/Safari.app")
    }

    func testDisguisedAppPathsStillNeedConfirmation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = dir.appendingPathComponent("Evil.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let link = dir.appendingPathComponent("innocent")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        defer { try? FileManager.default.removeItem(at: dir) }
        for value in [app.path + "/.", link.path, "file://" + link.path] {
            XCTAssertTrue(DockmanURL.actionNeedsConfirmation(DockAction(kind: .openURL, value: value)), value)
        }
    }
}
