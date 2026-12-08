import XCTest
import ConfigKit
@testable import DockKit

final class P4LiveIconTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private func date(_ h: Int, _ m: Int, _ s: Int, day: Int = 8) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
    }

    func testNextMinuteIsNextWholeMinute() {
        XCTAssertEqual(LiveIcons.nextMinute(after: date(10, 15, 30), calendar: cal), date(10, 16, 0))
        XCTAssertEqual(LiveIcons.nextMinute(after: date(10, 15, 0), calendar: cal), date(10, 16, 0))
        XCTAssertEqual(LiveIcons.nextMinute(after: date(23, 59, 59), calendar: cal), date(0, 0, 0, day: 9))
    }

    func testHandAngles() {
        XCTAssertEqual(LiveIcons.handAngles(for: date(3, 0, 0), calendar: cal).hour, 90)
        let a = LiveIcons.handAngles(for: date(15, 30, 0), calendar: cal)
        XCTAssertEqual(a.hour, 105)
        XCTAssertEqual(a.minute, 180)
    }

    func testKindByBundleID() {
        XCTAssertEqual(LiveIcons.kind(bundleID: "com.apple.iCal"), .calendar)
        XCTAssertEqual(LiveIcons.kind(bundleID: "com.apple.clock"), .clock)
        XCTAssertNil(LiveIcons.kind(bundleID: "com.apple.Safari"))
        XCTAssertNil(LiveIcons.kind(for: .file(path: "/tmp/Calendar.app", label: nil)))
    }

    func testRelabelNormalises() {
        let items: [DockItem] = [.file(path: "/a.txt", label: "Old")]
        XCTAssertEqual(DockItemOps.relabel(items, at: 0, to: "  Notes \n"), [.file(path: "/a.txt", label: "Notes")])
        XCTAssertEqual(DockItemOps.relabel(items, at: 0, to: "   "), [.file(path: "/a.txt", label: nil)])
        let long = String(repeating: "x", count: 80)
        XCTAssertEqual(DockItemOps.relabel(items, at: 0, to: long).first?.label?.count, 60)
        XCTAssertEqual(DockItemOps.relabel(items, at: 5, to: "X"), items)
    }

    func testRelabelFolderKeepsPathAndStyle() {
        let style = FolderStyle(view: .list, sort: .dateAdded)
        let items: [DockItem] = [.app(bundlePath: "/A.app", label: nil), .folder(path: "/D", label: nil, style: style)]
        XCTAssertEqual(DockItemOps.relabel(items, at: 1, to: "Downloads"),
                       [items[0], .folder(path: "/D", label: "Downloads", style: style)])
        XCTAssertEqual(DockItemOps.relabel(items, at: 0, to: "Nope"), items)   // apps use AppPrefs.label instead
    }
}
