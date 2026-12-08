import XCTest
import ImageIO
import UniformTypeIdentifiers
import ConfigKit
@testable import DockKit

/// The last open audit findings and noted limits (8 December 2026).
final class OpenIssueTests: XCTestCase {
    private let a = DockItem.app(bundlePath: "/A.app", label: nil)
    private let docs = DockItem.folder(path: "/Docs", label: nil, style: .grid)
    private let dl = DockItem.folder(path: "/Downloads", label: nil, style: .grid)

    private func tile(_ path: String, type: String = "directory-tile") -> [String: Any] {
        ["tile-type": type, "tile-data": ["file-data": ["_CFURLString": URL(fileURLWithPath: path).absoluteString,
                                                       "_CFURLStringType": 15]]]
    }

    // MARK: Folders sync both ways

    func testFolderTakenOffTheMacDockLeavesTheSyncedDock() {
        let current: [DockItem] = [a, .runningAppsZone, .separator, docs, dl, .widget(.trash)]
        let fresh: [DockItem] = [a, .runningAppsZone, .separator, dl, .widget(.trash)]
        let merged = MacDockPrefs.merge(current, fresh: fresh, vanished: ["/Docs"])
        XCTAssertEqual(merged, [a, .runningAppsZone, .separator, dl, .widget(.trash)])
        // Without the vanished set (first run, nothing known yet) it stays, as before.
        XCTAssertTrue(MacDockPrefs.merge(current, fresh: fresh).contains(docs))
    }

    func testOtherTilesAreSplicedKeepingUnknownOnes() {
        let missing = tile("/Volumes/Gone/Stuff")
        let tiles = [tile("/Docs"), missing, tile("/Downloads")]
        let exists: (String) -> Bool = { !$0.hasPrefix("/Volumes/Gone") }
        // Reorder and add a file: the missing folder stays where it was.
        let out = MacDockPrefs.writeBackOthers(tiles: tiles, paths: ["/Downloads", "/Docs", "/Notes.txt"],
                                               exists: exists, isDirectory: { $0 != "/Notes.txt" })
        XCTAssertEqual(out.compactMap(MacDockPrefs.otherPath(ofTile:)),
                       ["/Downloads", "/Volumes/Gone/Stuff", "/Docs", "/Notes.txt"])
        XCTAssertEqual(out.last?["tile-type"] as? String, "file-tile")
        // Removing a folder drops just its tile.
        let removed = MacDockPrefs.writeBackOthers(tiles: tiles, paths: ["/Downloads"], exists: exists, isDirectory: { _ in true })
        XCTAssertEqual(removed.compactMap(MacDockPrefs.otherPath(ofTile:)), ["/Downloads", "/Volumes/Gone/Stuff"])
    }

    func testNewFolderTileLooksLikeTheMacDocks() {
        let out = MacDockPrefs.writeBackOthers(tiles: [], paths: ["/Docs"], exists: { _ in true }, isDirectory: { _ in true })
        XCTAssertEqual(out.first?["tile-type"] as? String, "directory-tile")
        let data = out.first?["tile-data"] as? [String: Any]
        XCTAssertEqual(data?["file-type"] as? Int, 2)
        XCTAssertEqual(data?["file-label"] as? String, "Docs")
    }

    func testOtherPathsInOrderWithoutRepeats() {
        XCTAssertEqual(MacDockPrefs.otherPaths([a, docs, .file(path: "/n.txt", label: nil), docs]), ["/Docs", "/n.txt"])
    }

    // MARK: Switcher scrolls instead of capping

    func testSwitcherViewportScrollsOnlyWhenTheGridIsTooTall() {
        XCTAssertEqual(WindowSwitcher.viewportHeight(grid: 300, screen: 1000, inset: 14), 300)
        XCTAssertEqual(WindowSwitcher.viewportHeight(grid: 3000, screen: 1000, inset: 14), 822)
        XCTAssertGreaterThan(WindowSwitcher.maxItems, 40)
    }

    // MARK: Background photo is downsampled

    func testFillImageIsDecodedNoBiggerThanTheCap() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4000, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dockman-fill-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let image = try XCTUnwrap(DockContentView.fillImage(at: url.path, maxPixels: 1024))
        XCTAssertEqual(max(image.width, image.height), 1024)
        XCTAssertNil(DockContentView.fillImage(at: "/nonexistent.png"))
    }

    // MARK: Taskbar finds the exact window on another desktop

    func testRemoteTokenLayout() {
        let token = RemoteWindows.token(pid: 0x0102_0304, elementID: 7)
        XCTAssertEqual(token.count, 20)
        XCTAssertEqual(Array(token[0..<4]), [0x04, 0x03, 0x02, 0x01])
        XCTAssertEqual(Array(token[8..<12]), [0x6f, 0x63, 0x6f, 0x63])   // "coco"
        XCTAssertEqual(token[12], 7)
    }

    func testOtherDesktopKeyGivesBackItsWindowID() {
        XCTAssertEqual(TaskbarWindows.windowID(fromKey: TaskbarWindows.otherDesktopKey(98_765)), 98_765)
    }

    // MARK: Dock hides over windows that fill the screen

    func testCoveredOnlyWhenAWindowFillsTheWholeDisplay() {
        let displays = ["main": CGRect(x: 0, y: 0, width: 1512, height: 982),
                        "side": CGRect(x: 1512, y: 0, width: 1920, height: 1080)]
        XCTAssertEqual(CoveredDisplays.covered(frontWindows: [CGRect(x: 1512, y: 0, width: 1920, height: 1080)],
                                               displays: displays), ["side"])
        // A zoomed window stops under the menu bar: not covered.
        XCTAssertEqual(CoveredDisplays.covered(frontWindows: [CGRect(x: 0, y: 37, width: 1512, height: 945)],
                                               displays: displays), [])
    }
}
