import XCTest
@testable import DockKit

/// ⌥Tab window switcher: ordering and selection rules.
final class WindowSwitcherTests: XCTestCase {

    // MARK: App order (most recently used first)

    func testFrontmostComesFirstThenScreenStacking() {
        let order = WindowSwitcher.appOrder([10, 20, 30, 40], stacking: [30, 30, 20], frontmost: 40)
        XCTAssertEqual(order, [40, 30, 20, 10])
    }

    func testAppsWithNoVisibleWindowsKeepTheirGivenOrderAtTheEnd() {
        let order = WindowSwitcher.appOrder([5, 6, 7, 8], stacking: [7], frontmost: nil)
        XCTAssertEqual(order, [7, 5, 6, 8])
    }

    func testStackingPidsThatAreNotRunningAppsAreIgnored() {
        XCTAssertEqual(WindowSwitcher.appOrder([1, 2], stacking: [99, 2], frontmost: 98), [2, 1])
        XCTAssertEqual(WindowSwitcher.appOrder([], stacking: [1], frontmost: 1), [])
    }

    // MARK: Initial selection

    func testTabStartsOnSecondWindowAndShiftTabOnLast() {
        XCTAssertEqual(WindowSwitcher.initialSelection(count: 5, forward: true), 1)
        XCTAssertEqual(WindowSwitcher.initialSelection(count: 5, forward: false), 4)
    }

    func testSingleOrNoWindowSelectsFirst() {
        XCTAssertEqual(WindowSwitcher.initialSelection(count: 1, forward: true), 0)
        XCTAssertEqual(WindowSwitcher.initialSelection(count: 1, forward: false), 0)
        XCTAssertEqual(WindowSwitcher.initialSelection(count: 0, forward: true), 0)
    }

    // MARK: Cycling

    func testStepWrapsBothWays() {
        XCTAssertEqual(WindowSwitcher.step(1, count: 3, forward: true), 2)
        XCTAssertEqual(WindowSwitcher.step(2, count: 3, forward: true), 0)
        XCTAssertEqual(WindowSwitcher.step(0, count: 3, forward: false), 2)
        XCTAssertEqual(WindowSwitcher.step(2, count: 3, forward: false), 1)
    }

    func testStepWithOneOrNoItems() {
        XCTAssertEqual(WindowSwitcher.step(0, count: 1, forward: true), 0)
        XCTAssertEqual(WindowSwitcher.step(0, count: 1, forward: false), 0)
        XCTAssertEqual(WindowSwitcher.step(0, count: 0, forward: true), 0)
    }

    func testFullCycleVisitsEveryWindowOnce() {
        var index = 0, seen: [Int] = []
        for _ in 0..<4 { index = WindowSwitcher.step(index, count: 4, forward: true); seen.append(index) }
        XCTAssertEqual(seen, [1, 2, 3, 0])
    }

    // MARK: Grid

    func testColumnsFitWidthAndNeverExceedCount() {
        XCTAssertEqual(WindowSwitcher.columns(count: 20, fitting: 1000, tile: 196, spacing: 8), 4)
        XCTAssertEqual(WindowSwitcher.columns(count: 2, fitting: 1000, tile: 196, spacing: 8), 2)
        XCTAssertEqual(WindowSwitcher.columns(count: 3, fitting: 50, tile: 196, spacing: 8), 1)
    }
}
