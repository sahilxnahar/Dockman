import XCTest
@testable import DockKit

final class PreviewCostTests: XCTestCase {
    func testCacheStatsCountsFourBytesAPixel() {
        let stats = PreviewCacheStats(sizes: [(440, 264), (100, 50)])
        XCTAssertEqual(stats.count, 2)
        XCTAssertEqual(stats.bytes, Int64(440 * 264 * 4 + 100 * 50 * 4))
        XCTAssertEqual(PreviewCacheStats(sizes: []).bytes, 0)
    }

    func testCPUMeterNeedsTwoSamples() {
        var meter = CPUMeter()
        XCTAssertNil(meter.add(cpu: 1, wall: 10))
        XCTAssertEqual(meter.add(cpu: 1.5, wall: 11)!, 50, accuracy: 0.001)
    }

    func testCPUMeterSlidesOverItsWindow() {
        var meter = CPUMeter(window: 3)
        _ = meter.add(cpu: 0, wall: 0)
        _ = meter.add(cpu: 10, wall: 1)   // a busy second, then idle
        _ = meter.add(cpu: 10, wall: 2)
        XCTAssertEqual(meter.add(cpu: 10, wall: 3)!, 0, accuracy: 0.001)   // busy second fell out
    }

    func testCPUMeterCanExceedOneCore() {
        var meter = CPUMeter()
        _ = meter.add(cpu: 0, wall: 0)
        XCTAssertEqual(meter.add(cpu: 2, wall: 1)!, 200, accuracy: 0.001)
        XCTAssertEqual(CPUMeter.format(percent: nil), "measuring…")
        XCTAssertEqual(CPUMeter.format(percent: 12.345), "12.3 %")
    }

    func testProcessUsageReadsThisProcess() {
        XCTAssertGreaterThan(ProcessUsage.footprint() ?? 0, 1_000_000)
        XCTAssertGreaterThan(ProcessUsage.cpuSeconds(), 0)
    }

    @MainActor func testShareFileNameIsSafe() {
        XCTAssertEqual(WindowShare.fileName(for: "a/b: c"), "a b  c.png")
        XCTAssertEqual(WindowShare.fileName(for: "  "), "Window.png")
    }
}
