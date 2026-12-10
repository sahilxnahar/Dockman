import XCTest
import AppKit
@testable import ConfigKit

final class WidgetToolsConfigTests: XCTestCase {
    func testCalculatorFollowsTheUsualOrderOfOperations() {
        XCTAssertEqual(Calc.evaluate("12 × 4 + 10"), 58)
        XCTAssertEqual(Calc.evaluate("(1 + 2) * 3"), 9)
        XCTAssertEqual(Calc.evaluate("2 ^ 10"), 1024)
        XCTAssertEqual(Calc.evaluate("-3 + 5"), 2)
        XCTAssertEqual(Calc.evaluate("50%"), 0.5)
        XCTAssertEqual(Calc.evaluate("1,000 / 8"), 125)
        XCTAssertEqual(Calc.evaluate("7 ÷ 2"), 3.5)
    }

    func testCalculatorRefusesInsteadOfCrashing() {
        for bad in ["", "1 +", "(2", "2)", "1 / 0", "abc", "1..2", String(repeating: "(", count: 300) + "1"] {
            XCTAssertNil(Calc.evaluate(bad), bad)
        }
    }

    func testCalculatorAnswersReadCleanly() {
        XCTAssertEqual(Calc.format(58), "58")
        XCTAssertEqual(Calc.format(3.5), "3.5")
        XCTAssertEqual(Calc.format(1.0 / 3), "0.3333333333")
    }

    func testTemplatesSkipMissingAppsButKeepWidgets() {
        let items = DockTemplate.developer.items { _ in false }
        XCTAssertFalse(items.contains { $0.appPath != nil })
        XCTAssertTrue(items.contains(.runningAppsZone))
        XCTAssertTrue(items.contains(.widget(.keepAwake)))
        for t in DockTemplate.allCases { XCTAssertFalse(t.items { _ in true }.isEmpty, t.title) }
    }

    func testNewWidgetsRoundTripAndHaveNamesAndSymbols() throws {
        for kind in [WidgetKind.nowPlaying, .timer, .calculator, .colorPicker, .keepAwake, .micCamera] {
            let data = try JSONEncoder().encode(DockItem.widget(kind))
            XCTAssertEqual(try JSONDecoder().decode(DockItem.self, from: data), .widget(kind))
            XCTAssertFalse(kind.displayName.isEmpty)
            XCTAssertNotNil(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil), kind.symbol)
        }
    }
}
