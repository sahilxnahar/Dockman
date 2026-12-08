import XCTest
import AppKit
import ConfigKit
@testable import DockKit

final class GestureTests: XCTestCase {
    typealias Step = (NSEvent.Phase, CGFloat, CGFloat)

    private func run(_ steps: [Step], momentum: Bool = false, precise: Bool = true) -> [SwipeAction] {
        var c = SwipeClassifier()
        return steps.compactMap { c.feed(phase: $0.0, momentum: momentum, dx: $0.1, dy: $0.2, precise: precise) }
    }

    func testSwipeDirections() {
        XCTAssertEqual(run([(.began, 0, 5), (.changed, 0, 20), (.changed, 0, 10), (.ended, 0, 0)]), [.showWindows])
        XCTAssertEqual(run([(.began, 0, -5), (.changed, 2, -30), (.ended, 0, 0)]), [.hide])
        XCTAssertEqual(run([(.began, 10, 1), (.changed, 25, 2)]), [.cycle(forward: true)])
        XCTAssertEqual(run([(.began, -10, 0), (.changed, -25, 0)]), [.cycle(forward: false)])
    }

    func testOneActionPerGestureAndBelowThreshold() {
        XCTAssertEqual(run([(.began, 0, 20), (.changed, 0, 20), (.changed, 0, 40), (.changed, 0, 80)]), [.showWindows])
        XCTAssertEqual(run([(.began, 0, 10), (.changed, 0, 10), (.ended, 0, 0)]), [])
        // a new gesture fires again
        XCTAssertEqual(run([(.began, 0, 40), (.ended, 0, 0), (.began, 0, -40)]), [.showWindows, .hide])
    }

    func testMomentumIgnoredAndWheelCycles() {
        XCTAssertEqual(run([(.changed, 0, 100)], momentum: true), [])
        XCTAssertEqual(run([([], 0, 1)], precise: false), [.wheel])
    }

    func testPinchThreshold() {
        var p = PinchClassifier()
        XCTAssertFalse(p.feed(phase: .began, magnification: -0.1))
        XCTAssertFalse(p.feed(phase: .changed, magnification: -0.15))
        XCTAssertTrue(p.feed(phase: .changed, magnification: -0.1))
        XCTAssertFalse(p.feed(phase: .changed, magnification: -0.5))   // once per gesture
        XCTAssertFalse(p.feed(phase: .ended, magnification: 0))
        XCTAssertFalse(p.feed(phase: .began, magnification: 0.5))      // pinch out does nothing
        XCTAssertFalse(p.feed(phase: .changed, magnification: 0.5))
    }

    func testExtrasDecodeDefaultAndRoundTrip() throws {
        let old = try JSONDecoder().decode(DockExtras.self, from: Data("{}".utf8))
        XCTAssertFalse(old.iconSwipes)
        var on = DockExtras()
        on.iconSwipes = true
        let back = try JSONDecoder().decode(DockExtras.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(back.iconSwipes)
    }
}
