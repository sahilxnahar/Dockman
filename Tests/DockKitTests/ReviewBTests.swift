import XCTest
@testable import DockKit

final class ReviewBTests: XCTestCase {
    private func w(_ name: String) -> BrowserTabs.Window { .init(idLiteral: "1", name: name, tabs: []) }

    func testLongestWindowNameWinsOverEarlierPrefix() {
        XCTAssertEqual(BrowserTabs.match(titles: ["Inbox (3) – Gmail", "Inbox"],
                                         windows: [w("Inbox"), w("Inbox (3) – Gmail")]), [1, 0])
        XCTAssertEqual(BrowserTabs.match(titles: ["New Tab", "New Tab"], windows: [w("New Tab"), w("New Tab")]), [0, 1])
    }
}
