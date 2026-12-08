import XCTest
import ConfigKit
@testable import DockKit

/// Background work runs only when needed and never blocks the main thread (docs/10 findings 13, 17).
final class BackgroundWorkTests: XCTestCase {

    private func dock(_ items: [DockItem], enabled: Bool = true) -> DockModel {
        DockModel(name: "D", items: items, binding: .allSpaces, enabled: enabled)
    }

    // MARK: Clipboard watch (finding 13)

    func testClipboardWatchNeededOnlyForEnabledDockWithClipboardWidget() {
        XCTAssertFalse(DockWidgets.clipboardWatchNeeded(docks: []))
        XCTAssertFalse(DockWidgets.clipboardWatchNeeded(docks: [dock([.widget(.clock), .separator])]))
        XCTAssertFalse(DockWidgets.clipboardWatchNeeded(docks: [dock([.widget(.clipboard)], enabled: false)]))
        XCTAssertTrue(DockWidgets.clipboardWatchNeeded(docks: [dock([.widget(.clipboard)])]))
        XCTAssertTrue(DockWidgets.clipboardWatchNeeded(docks: [
            dock([.widget(.clipboard)], enabled: false), dock([.separator, .widget(.clipboard)])
        ]))
    }

    func testSyncStartsAndStopsTimerAndKeepsHistory() {
        let history = DockWidgets.clipboardHistory
        DockWidgets.syncClipboardWatch(docks: [dock([.widget(.clipboard)])])
        XCTAssertTrue(DockWidgets.isClipboardWatching)
        DockWidgets.syncClipboardWatch(docks: [dock([.widget(.clock)])])
        XCTAssertFalse(DockWidgets.isClipboardWatching)
        XCTAssertEqual(DockWidgets.clipboardHistory, history)
        DockWidgets.syncClipboardWatch(docks: [dock([.widget(.clipboard)], enabled: false)])
        XCTAssertFalse(DockWidgets.isClipboardWatching)
    }

    // MARK: Dock badges (finding 17)

    func testBadgeRefreshDeliversOnMainAndDropsOverlappingCalls() {
        var calls = 0
        let done = expectation(description: "badges delivered")
        DockBadges.refresh { _ in
            XCTAssertTrue(Thread.isMainThread)
            calls += 1
            done.fulfill()
        }
        DockBadges.refresh { _ in calls += 1 }  // in flight: dropped
        wait(for: [done], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(calls, 1)

        // Once the first read lands, a new one is accepted again.
        let again = expectation(description: "second read")
        DockBadges.refresh { _ in again.fulfill() }
        wait(for: [again], timeout: 5)
    }
}
