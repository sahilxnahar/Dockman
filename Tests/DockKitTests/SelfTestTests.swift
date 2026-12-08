import XCTest
@testable import DockKit

/// The `--selftest` logic checks also run in CI, so a broken decision fails here first.
final class SelfTestTests: XCTestCase {
    func testSelfTestLogicChecksPass() {
        let checks = DockSelfTest.checks()
        XCTAssertGreaterThan(checks.count, 20)
        for check in checks where !check.pass { XCTFail("\(check.name): \(check.detail)") }
    }
}
