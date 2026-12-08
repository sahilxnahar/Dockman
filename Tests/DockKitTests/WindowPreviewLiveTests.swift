import XCTest
@testable import DockKit

final class WindowPreviewLiveTests: XCTestCase {
    func testSkipsTicksWhileACaptureIsInFlight() {
        var gate = LiveRefreshGate()
        XCTAssertTrue(gate.begin(reduceMotion: false))
        XCTAssertFalse(gate.begin(reduceMotion: false))
        gate.end()
        XCTAssertTrue(gate.begin(reduceMotion: false))
    }

    func testReduceMotionKeepsStillsWithoutBlockingLaterTicks() {
        var gate = LiveRefreshGate()
        XCTAssertFalse(gate.begin(reduceMotion: true))
        XCTAssertFalse(gate.inFlight)
        XCTAssertTrue(gate.begin(reduceMotion: false))
    }
}

final class LiveBatchTests: XCTestCase {
    func testBatchRotatesThroughManyTiles() {
        var gate = LiveRefreshGate()
        XCTAssertEqual(gate.batch(count: 3), [0, 1, 2])
        XCTAssertEqual(gate.batch(count: 6), [0, 1, 2, 3])
        XCTAssertEqual(gate.batch(count: 6), [4, 5, 0, 1])
    }
}
