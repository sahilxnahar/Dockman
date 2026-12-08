import XCTest
import ConfigKit
@testable import DockKit

/// P0 items from docs/11: drag off to remove, shrink to fit, crash watcher.
final class P0Tests: XCTestCase {
    func testDropFarFromTheDockRemoves() {
        let dock = NSRect(x: 100, y: 0, width: 600, height: 80)
        XCTAssertTrue(DockContentView.dropsOff(at: NSPoint(x: 300, y: 300), dockFrame: dock, accepted: [], locked: false))
        // Just above the Dock, a drop that something took, or a locked Dock: kept.
        XCTAssertFalse(DockContentView.dropsOff(at: NSPoint(x: 300, y: 110), dockFrame: dock, accepted: [], locked: false))
        XCTAssertFalse(DockContentView.dropsOff(at: NSPoint(x: 300, y: 300), dockFrame: dock, accepted: .copy, locked: false))
        XCTAssertFalse(DockContentView.dropsOff(at: NSPoint(x: 300, y: 300), dockFrame: dock, accepted: [], locked: true))
    }

    func testIconsShrinkOnlyWhenTheyDoNotFit() {
        let apps = (0..<10).map { DockItem.app(bundlePath: "/A\($0).app", label: nil) }
        XCTAssertEqual(DockFit.iconSize(items: apps, iconSize: 48, maxLength: 2000, rows: 1, padding: 6, vertical: false), 48)
        // 60 apps on a 1500-point display: (1500 - 16 - 59*8) / 60 = 16.8 → 16.
        let many = (0..<60).map { DockItem.app(bundlePath: "/A\($0).app", label: nil) }
        let fitted = DockFit.iconSize(items: many + [.runningAppsZone], iconSize: 48, maxLength: 1500, rows: 1, padding: 6, vertical: false)
        XCTAssertEqual(fitted, 16)
        XCTAssertLessThanOrEqual(60 * fitted + 59 * DockContentView.gap + 16, 1500)
        // Two rows give twice the room.
        XCTAssertGreaterThan(DockFit.iconSize(items: many, iconSize: 48, maxLength: 1500, rows: 2, padding: 6, vertical: false), fitted)
    }

    func testCrashWatcherRestoresOnlyWhenTheMarkerIsLeft() {
        let script = MacDockPrefs.watcherScript(pid: 4242, restore: [["write", "com.apple.dock", "tilesize", "-float", "61"],
                                                                     ["write", "x", "it's"]])
        XCTAssertTrue(script.hasPrefix("while /bin/kill -0 4242"))
        XCTAssertTrue(script.contains("= \"1000\" ] || { exit 0; }"))
        XCTAssertTrue(script.contains("pgrep -x dockman); do /bin/ps -o args= -p $p | /usr/bin/grep -q -- --selftest || exit 0; done"))
        XCTAssertTrue(script.contains("/usr/bin/defaults 'write' 'com.apple.dock' 'tilesize' '-float' '61'"))
        XCTAssertTrue(script.contains("'it'\\''s'"))
        XCTAssertTrue(script.hasSuffix("/usr/bin/killall Dock"))
    }

    func testDockGuardRestoresThenRemovesItselfOnlyWhenDockmanIsGone() {
        let plist = MacDockPrefs.guardPlist(restore: [["write", "com.apple.dock", "autohide", "-bool", "true"]],
                                            plistPath: "/Users/x/Library/LaunchAgents/g.plist")
        XCTAssertEqual(plist["Label"] as? String, MacDockPrefs.guardLabel)
        XCTAssertEqual(plist["StartInterval"] as? Int, 30)
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, false)
        let script = try! XCTUnwrap((plist["ProgramArguments"] as? [String])?.last)
        let lines = script.components(separatedBy: "\n")
        // No marker: just clean up. Marker set: stop while any Dockman runs, else restore then clean up.
        XCTAssertTrue(lines[0].hasSuffix("|| { /bin/rm -f '/Users/x/Library/LaunchAgents/g.plist'; /bin/launchctl bootout gui/$(/usr/bin/id -u)/xyz.waqas.dockman.dockguard; exit 0; }"))
        XCTAssertTrue(lines[1].contains("pgrep -x dockman"))
        XCTAssertEqual(lines[2], "/usr/bin/defaults 'write' 'com.apple.dock' 'autohide' '-bool' 'true'")
        XCTAssertEqual(lines[3], "/usr/bin/killall Dock")
        XCTAssertEqual(lines.last, "/bin/launchctl bootout gui/$(/usr/bin/id -u)/xyz.waqas.dockman.dockguard")
    }

    func testZoneReservesRoomForPinnedItemsAfterIt() {
        let tail: [DockItem] = [.separator, .folder(path: "/tmp", label: nil, style: .grid), .app(bundlePath: "/a.app", label: nil)]
        let gap = DockContentView.gap
        XCTAssertEqual(DockFit.tailLength(tail, cellLen: 50), 3 * gap + DockGapCell.separatorLength + 100)
        XCTAssertEqual(DockFit.tailLength([], cellLen: 50), 0)
    }
}
