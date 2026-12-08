import XCTest
import ConfigKit
@testable import DockKit

/// The former known limits: grouped apps, the fan arc, minimised thumbnails, other desktops.
final class KnownLimitTests: XCTestCase {

    func testAppsInAnAppFolderStayInTheMacDockWhereTheFolderSits() {
        let items: [DockItem] = [.app(bundlePath: "/A.app", label: nil),
                                 .appGroup(name: "Work", apps: ["/B.app", "/C.app"]),
                                 .app(bundlePath: "/D.app", label: nil),
                                 .appGroup(name: "Again", apps: ["/A.app"])]
        XCTAssertEqual(MacDockPrefs.pinnedApps(items), ["/A.app", "/B.app", "/C.app", "/D.app"])
    }

    func testFanBowsOutMoreTowardsTheTop() {
        let offsets = FolderStackView.fanOffsets(count: 5)
        XCTAssertEqual(offsets.last, 0)                       // bottom row, nearest the Dock, is flush
        XCTAssertEqual(offsets.first, FolderStackView.fanCurve)
        XCTAssertEqual(offsets, offsets.sorted(by: >))
        XCTAssertEqual(FolderStackView.fanOffsets(count: 1), [0])
        XCTAssertEqual(FolderStackView.fanOffsets(count: 0), [])
    }

    func testFanIsMirroredForEachDockEdge() {
        XCTAssertEqual(FolderStackView.fan(for: .bottom), .init(firstAtTop: false, curvesLeft: false, iconTrailing: true))
        XCTAssertEqual(FolderStackView.fan(for: .top), .init(firstAtTop: true, curvesLeft: false, iconTrailing: true))
        XCTAssertEqual(FolderStackView.fan(for: .left), .init(firstAtTop: false, curvesLeft: false, iconTrailing: false))
        XCTAssertEqual(FolderStackView.fan(for: .right), .init(firstAtTop: false, curvesLeft: true, iconTrailing: true))
        // A top Dock's fan is flush at the top and bows out going down.
        let down = FolderStackView.fanOffsets(count: 4, flushAtTop: true)
        XCTAssertEqual(down.first, 0)
        XCTAssertEqual(down, FolderStackView.fanOffsets(count: 4).reversed())
    }

    func testMinimisedWindowUsesItsLastPicture() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let shot = try XCTUnwrap(ctx.makeImage())
        let window = MinimizedWindow(appPath: "/T.app", title: "Report", element: AXUIElementCreateApplication(1))
        XCTAssertNil(MacDockExtras.icon(for: window))
        MacDockExtras.remember(shot, appPath: "/T.app", window: window.element)
        XCTAssertEqual(MacDockExtras.icon(for: window)?.size, NSSize(width: 128, height: 128))
        // Another window with the same title doesn't borrow this picture.
        let twin = MinimizedWindow(appPath: "/T.app", title: "Report", element: AXUIElementCreateApplication(2))
        XCTAssertNil(MacDockExtras.icon(for: twin))
    }

    func testThumbnailCacheEvictsOldestAndKeepsTheNewest() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let shot = try XCTUnwrap(ctx.makeImage())
        let windows = (0...MacDockExtras.thumbnailLimit).map {
            MinimizedWindow(appPath: "/Evict.app", title: "", element: AXUIElementCreateApplication(pid_t(1000 + $0)))
        }
        for w in windows { MacDockExtras.remember(shot, appPath: w.appPath, window: w.element) }
        XCTAssertNil(MacDockExtras.icon(for: windows[0]))
        XCTAssertNotNil(MacDockExtras.icon(for: windows[windows.count - 1]))
    }

    func testOnlyShelfLinksCanBeRemovedByATrashDrop() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("thesis.txt")
        try Data("x".utf8).write(to: original)
        let shelf = dir.appendingPathComponent("Shelf")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        let link = shelf.appendingPathComponent("thesis.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        let plain = shelf.appendingPathComponent("real.txt")
        try Data("y".utf8).write(to: plain)
        XCTAssertTrue(DockWidgets.isShelfLink(link.path, in: shelf))
        XCTAssertFalse(DockWidgets.isShelfLink(original.path, in: shelf))       // the original, outside the shelf
        XCTAssertFalse(DockWidgets.isShelfLink(plain.path, in: shelf))          // a real file, not a link
        XCTAssertFalse(DockWidgets.isShelfLink(shelf.path + "/../thesis.txt", in: shelf))
        XCTAssertFalse(DockWidgets.isShelfLink(shelf.path, in: shelf))
    }

    private func info(_ id: Int, pid: Int32, title: String?, onscreen: Bool = false,
                      rect: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600)) -> [String: Any] {
        var w: [String: Any] = [kCGWindowLayer as String: 0, kCGWindowIsOnscreen as String: onscreen,
                                kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowNumber as String: NSNumber(value: id),
                                kCGWindowBounds as String: rect.dictionaryRepresentation as NSDictionary]
        if let title { w[kCGWindowName as String] = title }
        return w
    }

    func testOtherDesktopWindowsSkipKnownHelperAndClosedWindows() {
        let known = TaskbarWindow(appPath: "/S.app", title: "Here", frame: CGRect(x: 0, y: 300, width: 800, height: 600),
                                  minimized: false, focused: false, key: 1)
        let list = [info(10, pid: 7, title: "There", rect: CGRect(x: 40, y: 40, width: 700, height: 500)),  // kept
                     info(11, pid: 7, title: "Here"),                               // already known
                     info(12, pid: 7, title: nil),                                  // untitled helper
                     info(13, pid: 7, title: "Visible", onscreen: true),           // on screen: Accessibility has it
                     info(14, pid: 7, title: "Tiny", rect: CGRect(x: 0, y: 0, width: 50, height: 50)),
                     info(15, pid: 9, title: "Unknown app"),
                     info(16, pid: 7, title: "Closed")]                             // on no desktop
        let found = TaskbarWindows.otherDesktopWindows(list, paths: [7: "/S.app"], known: [known], primaryHeight: 900,
                                                       onADesktop: { $0 != 16 })
        XCTAssertEqual(found.map(\.title), ["There"])
        XCTAssertEqual(found.first?.otherDesktop, true)
        XCTAssertNotEqual(found.first?.key, 10)                                     // tagged, apart from CFHash keys
        XCTAssertEqual(found.first?.key, TaskbarWindows.otherDesktopKey(10))
    }

    func testSameTitleWindowOnAnotherDesktopStillShows() {
        let known = TaskbarWindow(appPath: "/S.app", title: "zsh", frame: CGRect(x: 0, y: 300, width: 800, height: 600),
                                  minimized: false, focused: false, key: 1)
        let found = TaskbarWindows.otherDesktopWindows(
            [info(30, pid: 7, title: "zsh", rect: CGRect(x: 100, y: 100, width: 600, height: 400))],
            paths: [7: "/S.app"], known: [known], primaryHeight: 900, onADesktop: { _ in true })
        XCTAssertEqual(found.map(\.title), ["zsh"])
    }

    func testInactiveTabSharingAKnownFrameIsSkipped() {
        let known = TaskbarWindow(appPath: "/S.app", title: "Tab 1", frame: CGRect(x: 0, y: 300, width: 800, height: 600),
                                  minimized: false, focused: false, key: 1)
        let found = TaskbarWindows.otherDesktopWindows([info(20, pid: 7, title: "Tab 2")], paths: [7: "/S.app"],
                                                       known: [known], primaryHeight: 900, onADesktop: { _ in true })
        XCTAssertTrue(found.isEmpty)
    }

    func testCurrentDesktopOnlyDecodesAndDefaultsOff() throws {
        XCTAssertFalse(TaskbarPrefs().currentDesktopOnly)
        let prefs = try JSONDecoder().decode(TaskbarPrefs.self, from: Data(#"{"currentDesktopOnly":true}"#.utf8))
        XCTAssertTrue(prefs.currentDesktopOnly)
    }
}
