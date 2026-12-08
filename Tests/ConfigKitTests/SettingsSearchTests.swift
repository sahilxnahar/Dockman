import XCTest
@testable import ConfigKit

final class SettingsSearchTests: XCTestCase {
    let entry = SettingsSearchEntry(page: "Appearance", title: "Look",
                                    keywords: ["Icon Size", "Magnification", "End Colour"])

    func testEmptyQueryMatchesEverything() {
        XCTAssertTrue(entry.matches(""))
        XCTAssertTrue(entry.matches("   "))
        XCTAssertNil(entry.matchedKeyword(""))
    }

    func testMatchesTitlePageAndKeywordsIgnoringCase() {
        XCTAssertTrue(entry.matches("look"))
        XCTAssertTrue(entry.matches("APPEARANCE"))
        XCTAssertTrue(entry.matches("magnif"))
        XCTAssertTrue(entry.matches("colóur"))
    }

    func testEveryWordMustMatch() {
        XCTAssertTrue(entry.matches("icon size"))
        XCTAssertTrue(entry.matches("size icon"))
        XCTAssertFalse(entry.matches("icon shortcut"))
        XCTAssertFalse(entry.matches("login"))
    }

    func testMatchedKeyword() {
        XCTAssertEqual(entry.matchedKeyword("magni"), "Magnification")
        XCTAssertNil(entry.matchedKeyword("look"))
    }
}
