import XCTest
import AppKit
import ConfigKit
@testable import DockKit

final class P4WidgetTests: XCTestCase {

    func testNewWidgetKindsRoundTrip() throws {
        let dock = DockModel(name: "W", items: [.widget(.profiles), .widget(.showDesktop)], binding: .allSpaces)
        let back = try JSONDecoder().decode(DockModel.self, from: JSONEncoder().encode(dock))
        XCTAssertEqual(back.items, [.widget(.profiles), .widget(.showDesktop)])
    }

    func testUnknownWidgetKindIsSkippedNotFatal() throws {
        let dock = DockModel(name: "W", items: [.separator, .widget(.trash)], binding: .allSpaces)
        var json = String(decoding: try JSONEncoder().encode(Config(docks: [dock])), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"trash\"", with: "\"fromTheFuture\"")
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        XCTAssertEqual(config.docks.count, 1)
        XCTAssertEqual(config.docks[0].items, [.separator])
        // Saving again keeps the unread item where it was, so an older build doesn't delete it.
        var edited = config
        edited.docks[0].items.insert(.spacer(points: 8), at: 0)
        let resaved = String(decoding: try JSONEncoder().encode(edited), as: UTF8.self)
        XCTAssertTrue(resaved.contains("fromTheFuture"))
        let again = try JSONDecoder().decode(Config.self, from: Data(resaved.utf8))
        XCTAssertEqual(again.docks[0].unreadItems.map(\.index), [1])
    }

    func testWidgetSymbolsExistOnThisMacOS() {
        for kind in [WidgetKind.profiles, .showDesktop] {
            XCTAssertNotNil(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil), kind.symbol)
        }
    }

    func testShowDesktopHidesThenRestoresExactlyThoseApps() {
        var s = ShowDesktopState()
        XCTAssertEqual(s.toggle(visible: [10, 20]), .hide([10, 20]))
        XCTAssertEqual(s.toggle(visible: [99]), .unhide([10, 20]))
        XCTAssertEqual(s.hidden, [])
    }

    func testShowDesktopForgetsWhenUserActivatesHiddenApp() {
        var s = ShowDesktopState()
        _ = s.toggle(visible: [10, 20])
        s.activated(30)                      // unrelated app: keep the list
        XCTAssertEqual(s.hidden, [10, 20])
        s.activated(20)
        XCTAssertEqual(s.hidden, [])
        XCTAssertEqual(s.toggle(visible: [40]), .hide([40]))  // next click hides afresh
    }

    func testShowDesktopNothingVisible() {
        var s = ShowDesktopState()
        XCTAssertEqual(s.toggle(visible: []), .nothing)
        XCTAssertEqual(s.hidden, [])
    }
}
