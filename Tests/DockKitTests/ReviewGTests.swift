import XCTest
@testable import DockKit
import ConfigKit

@MainActor
final class ReviewGTests: XCTestCase {
    private let a = DockItem.app(bundlePath: "/Applications/A.app", label: nil)
    private let b = DockItem.app(bundlePath: "/Applications/B.app", label: nil)
    private let c = DockItem.app(bundlePath: "/Applications/C.app", label: nil)

    func testDropRefusedByAnotherDockIsNotDraggedOff() {
        let dock = NSRect(x: 0, y: 0, width: 600, height: 80)
        let far = NSPoint(x: 300, y: 500)
        XCTAssertTrue(DockContentView.dropsOff(at: far, dockFrame: dock, accepted: [], locked: false))
        XCTAssertFalse(DockContentView.dropsOff(at: far, dockFrame: dock, accepted: [], locked: false, overDock: true))
    }

    func testGroupWithReFindsBothItemsAfterTheDockShifts() {
        let view = DockContentView(frame: .zero)
        view.configure(items: [a, b, c], iconSize: 40, running: [])
        let menuItem = NSMenuItem()
        menuItem.representedObject = (0, a, 2, c)
        view.configure(items: [b, a, c], iconSize: 40, running: [])   // a sync moved A while the menu was open
        var result: [DockItem]?
        view.onItemsChanged = { result = $0 }
        view.ctxGroupWith(menuItem)
        XCTAssertEqual(result, DockItemOps.groupApp([b, a, c], from: 1, onto: 2))
    }

    func testWatcherCountsAnyProcessByName() throws {
        let script = MacDockPrefs.watcherScript(pid: 1, restore: [])
        let line = try XCTUnwrap(script.split(separator: "\n").first { $0.contains("pgrep -x dockman") })
        // exit 0 = "another Dockman is running"; 3 = none found. Read-only: pgrep/ps only list processes.
        func status(_ name: String) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", line.replacingOccurrences(of: "pgrep -x dockman", with: "pgrep -x \(name)") + "\nexit 3"]
            try p.run(); p.waitUntilExit()
            return p.terminationStatus
        }
        XCTAssertEqual(try status("no-such-proc-q2"), 3)
        let child = Process()   // our own child, so at least one "sleep" exists, without --selftest in its args
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["5"]
        try child.run()
        defer { child.terminate() }
        XCTAssertEqual(try status("sleep"), 0)
    }
}
