import XCTest
import ConfigKit
@testable import DockKit

final class EdgeTrayTests: XCTestCase {
    typealias L = EdgeTrayLogic
    let main = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let rightOfMain = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
    let leftOfMain = NSRect(x: -1280, y: 100, width: 1280, height: 600)   // shorter, offset vertically

    // MARK: Edge hit

    func testSingleDisplayEdges() {
        XCTAssertEqual(L.screen(touching: .right, at: NSPoint(x: 1439, y: 400), screens: [main]), main)
        XCTAssertEqual(L.screen(touching: .right, at: NSPoint(x: 1437, y: 400), screens: [main]), main)
        XCTAssertNil(L.screen(touching: .right, at: NSPoint(x: 1430, y: 400), screens: [main]))
        XCTAssertEqual(L.screen(touching: .left, at: NSPoint(x: 0, y: 400), screens: [main]), main)
        XCTAssertEqual(L.screen(touching: .left, at: NSPoint(x: 2, y: 400), screens: [main]), main)
        XCTAssertNil(L.screen(touching: .left, at: NSPoint(x: 5, y: 400), screens: [main]))
        XCTAssertNil(L.screen(touching: .left, at: NSPoint(x: 1439, y: 400), screens: [main]))
    }

    func testSeamBetweenDisplaysIsNotAnEdge() {
        let screens = [main, rightOfMain]
        // Main's right side borders the second display: the pointer crosses it, so no reveal.
        XCTAssertNil(L.screen(touching: .right, at: NSPoint(x: 1439, y: 400), screens: screens))
        // The second display's left side borders main: also a seam.
        XCTAssertNil(L.screen(touching: .left, at: NSPoint(x: 1440, y: 400), screens: screens))
        // The outer edges still count, each on its own display.
        XCTAssertEqual(L.screen(touching: .right, at: NSPoint(x: 3359, y: 1000), screens: screens), rightOfMain)
        XCTAssertEqual(L.screen(touching: .left, at: NSPoint(x: 0, y: 400), screens: screens), main)
    }

    func testPartlyCoveredSideIsAnEdgeOnlyWhereNothingContinues() {
        let screens = [leftOfMain, main]
        XCTAssertNil(L.screen(touching: .left, at: NSPoint(x: 0, y: 400), screens: screens))       // beside leftOfMain
        XCTAssertEqual(L.screen(touching: .left, at: NSPoint(x: 0, y: 50), screens: screens), main) // below it
        XCTAssertEqual(L.screen(touching: .left, at: NSPoint(x: -1280, y: 300), screens: screens), leftOfMain)
    }

    func testTrayFrameHugsTheEdge() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let r = L.trayFrame(in: visible, edge: .right)
        XCTAssertEqual(r.maxX, 1440 - L.margin)
        XCTAssertEqual(r.width, 280)
        XCTAssertEqual(r.height, 875 - 2 * L.margin)
        XCTAssertEqual(L.trayFrame(in: visible, edge: .left).minX, L.margin)
    }

    // MARK: Show / hide

    func decide(visible: Bool, drag: Bool, edge: Bool = false, over: Bool = false, items: Bool = false, hover: Bool = false) -> L.Action {
        L.decide(visible: visible, fileDrag: drag, atEdge: edge, overTray: over, hasItems: items, hoverReveal: hover)
    }

    func testOpensOnlyForAFileDragAtTheEdge() {
        XCTAssertEqual(decide(visible: false, drag: true, edge: true), .show)
        XCTAssertEqual(decide(visible: false, drag: false, edge: true), .none)   // a bare pointer never opens it here
        XCTAssertEqual(decide(visible: false, drag: true, edge: false), .none)
    }

    func testStaysWhileTheDragIsOverIt() {
        XCTAssertEqual(decide(visible: true, drag: true, over: true), .keep)
        XCTAssertEqual(decide(visible: true, drag: true, edge: true), .keep)
        XCTAssertEqual(decide(visible: true, drag: true), .hideSoon)             // drag left the tray
    }

    func testAfterTheDragEnds() {
        XCTAssertEqual(decide(visible: true, drag: false, over: true, items: true), .keep)
        XCTAssertEqual(decide(visible: true, drag: false, over: true, items: false), .hideSoon)
        XCTAssertEqual(decide(visible: true, drag: false, over: false, items: true), .hideSoon)
    }

    func testHoverRevealStaysWhilePointerAtEdgeOrOverTray() {
        XCTAssertEqual(decide(visible: true, drag: false, edge: true, hover: true), .keep)
        XCTAssertEqual(decide(visible: true, drag: false, over: true, hover: true), .keep)
        XCTAssertEqual(decide(visible: true, drag: false, edge: true, hover: false), .hideSoon)
    }

    // MARK: Prefs

    func testPrefsDecodeTolerantly() throws {
        let d = JSONDecoder()
        XCTAssertEqual(try d.decode(TrayPrefs.self, from: Data("{}".utf8)), TrayPrefs())
        let p = try d.decode(TrayPrefs.self, from: Data(#"{"enabled":true,"edge":"top","showOnHover":"yes","x":1}"#.utf8))
        XCTAssertEqual(p, TrayPrefs(enabled: true, edge: .right, showOnHover: false))
        let round = TrayPrefs(enabled: true, edge: .left, showOnHover: true)
        XCTAssertEqual(try d.decode(TrayPrefs.self, from: JSONEncoder().encode(round)), round)
    }

    func testPrefsLoadAndSave() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "EdgeTrayTests-\(UUID().uuidString)"))
        XCTAssertEqual(TrayPrefs.load(from: defaults), TrayPrefs())
        TrayPrefs(enabled: true, edge: .left).save(to: defaults)
        XCTAssertEqual(TrayPrefs.load(from: defaults), TrayPrefs(enabled: true, edge: .left))
    }

    // MARK: Shared shelf storage

    func testTrayAndShelfShareOneFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EdgeTray-\(UUID().uuidString)")
        let shelf = root.appendingPathComponent("Shelf")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a); try Data("b".utf8).write(to: b)

        DockWidgets.addToShelf([a], in: shelf)              // the Shelf widget's path
        let view = EdgeTrayView()
        view.shelfDirectory = shelf
        view.reload()
        XCTAssertEqual(view.itemCount, 1)                    // the tray sees it

        DockWidgets.addToShelf([a, b, b], in: shelf)        // dedupe: already parked, and twice in one drop
        let items = DockWidgets.shelfItems(in: shelf)
        XCTAssertEqual(items.map(\.original.lastPathComponent), ["a.txt", "b.txt"])

        try FileManager.default.removeItem(at: items[0].link)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))   // removing never touches the original
        view.reload()
        XCTAssertEqual(view.itemCount, 1)

        let realTrash = DockWidgets.trash
        DockWidgets.trash = { try? FileManager.default.removeItem(at: $0) }   // never touch the user's ~/.Trash
        defer { DockWidgets.trash = realTrash }
        DockWidgets.clearShelf(in: shelf)
        XCTAssertTrue(DockWidgets.shelfItems(in: shelf).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
    }
}
