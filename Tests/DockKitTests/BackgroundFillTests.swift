import XCTest
import ConfigKit
@testable import DockKit

final class BackgroundFillTests: XCTestCase {

    private func assertPoint(_ p: CGPoint, _ x: CGFloat, _ y: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.x, x, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(p.y, y, accuracy: 0.0001, file: file, line: line)
    }

    func testGradientPoints() {
        let (s0, e0) = DockContentView.gradientPoints(angle: 0)
        assertPoint(s0, 0, 0.5); assertPoint(e0, 1, 0.5)          // left to right
        let (s90, e90) = DockContentView.gradientPoints(angle: 90)
        assertPoint(s90, 0.5, 0); assertPoint(e90, 0.5, 1)        // bottom to top
    }

    func testFillViewBuildsForEveryKindAndOpaqueFallback() {
        let view = DockContentView(frame: .zero)
        let gradient = view.makeFillView(.gradient("#000000", "#FFFFFF", angle: 45), opaque: false, radius: 10)
        XCTAssertTrue(gradient.layer is CAGradientLayer)
        XCTAssertEqual(gradient.layer?.cornerRadius, 10)

        let flat = view.makeFillView(.gradient("#FF0000", "#00FF00", angle: 0), opaque: true, radius: 10)
        XCTAssertFalse(flat.layer is CAGradientLayer)
        XCTAssertEqual(flat.layer?.backgroundColor?.alpha, 1)

        let translucent = view.makeFillView(.color("#FF000080"), opaque: true, radius: 4)
        XCTAssertEqual(translucent.layer?.backgroundColor?.alpha, 1, "Reduce Transparency forces opaque")

        let missing = view.makeFillView(.image("/no/such/file.png"), opaque: false, radius: 4)
        XCTAssertNil(missing.layer?.contents)
        XCTAssertNotNil(missing.layer?.backgroundColor, "unreadable image still draws a slab")
    }
}
