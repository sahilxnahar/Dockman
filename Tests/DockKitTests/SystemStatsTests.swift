import XCTest
import ConfigKit
@testable import DockKit

final class SystemStatsTests: XCTestCase {
    func testCPUUsageFromDeltas() {
        let a = SystemStats.CPUTicks(user: 100, system: 50, idle: 800, nice: 50)
        let b = SystemStats.CPUTicks(user: 160, system: 70, idle: 900, nice: 70)
        XCTAssertEqual(SystemStats.cpuUsage(from: a, to: b), 100.0 / 200.0, accuracy: 1e-9)
        XCTAssertEqual(SystemStats.cpuUsage(from: b, to: b), 0)
    }

    func testCPUUsageSurvivesCounterWrap() {
        let a = SystemStats.CPUTicks(user: UInt32.max - 9, system: 0, idle: UInt32.max - 29, nice: 0)
        let b = SystemStats.CPUTicks(user: 10, system: 0, idle: 30, nice: 0)   // +20 busy, +60 idle
        XCTAssertEqual(SystemStats.cpuUsage(from: a, to: b), 0.25, accuracy: 1e-9)
    }

    func testMemoryPercent() {
        let used = SystemStats.memoryUsed(active: 300, wired: 100, compressed: 100, pageSize: 16_384)
        XCTAssertEqual(used, 500 * 16_384)
        XCTAssertEqual(SystemStats.fraction(used, of: 1000 * 16_384), 0.5, accuracy: 1e-9)
        XCTAssertEqual(SystemStats.fraction(10, of: 0), 0)
        XCTAssertEqual(SystemStats.fraction(20, of: 10), 1)
        XCTAssertEqual(SystemStats.percent(0.614), 61)
    }

    func testNetworkDeltaCountsOnlyPhysicalInterfacesPresentInBoth() {
        let old = ["en0": SystemStats.NetCounters(received: 100, sent: 1000),
                   "utun3": SystemStats.NetCounters(received: 0, sent: 0)]
        let new = ["en0": SystemStats.NetCounters(received: 1100, sent: 1500),
                   "en7": SystemStats.NetCounters(received: 9_000_000, sent: 9_000_000),   // new: no baseline
                   "utun3": SystemStats.NetCounters(received: 5_000_000, sent: 5_000_000), // VPN: same bytes twice
                   "bridge0": SystemStats.NetCounters(received: 5_000_000, sent: 5_000_000)]
        let d = SystemStats.networkDelta(old: old, new: new)
        XCTAssertEqual(d.down, 1000)
        XCTAssertEqual(d.up, 500)
    }

    func testNetworkDeltaIgnoresATickWhereACounterWentBackwards() {
        let old = ["en0": SystemStats.NetCounters(received: UInt32.max - 99, sent: 1000),
                   "en1": SystemStats.NetCounters(received: 0, sent: 0)]
        let wrapped = ["en0": SystemStats.NetCounters(received: 900, sent: 1500),
                       "en1": SystemStats.NetCounters(received: 50, sent: 50)]
        XCTAssertTrue(SystemStats.networkDelta(old: old, new: wrapped) == (0, 0))
        let reset = ["en0": SystemStats.NetCounters(received: UInt32.max, sent: 10),   // sent reset
                     "en1": SystemStats.NetCounters(received: 50, sent: 50)]
        XCTAssertTrue(SystemStats.networkDelta(old: old, new: reset) == (0, 0))
    }

    func testRateFormatting() {
        XCTAssertEqual(SystemStats.formatRate(1_200_000), "1.2 MB/s")
        XCTAssertEqual(SystemStats.formatRate(512), "512 B/s")
        XCTAssertEqual(SystemStats.formatRate(40_000), "40.0 KB/s")
        XCTAssertEqual(SystemStats.formatRate(-5), "0 B/s")
        XCTAssertEqual(SystemStats.formatRate(3_400_000_000), "3.4 GB/s")
    }

    func testSamplingReadsSaneValues() {
        SystemStats.sample()
        SystemStats.sample()
        let c = SystemStats.current
        XCTAssert((0...1).contains(c.cpu) && (0...1).contains(c.memory))
        XCTAssertGreaterThan(c.totalBytes, 0)
        XCTAssertTrue(SystemStats.accessibilityText().hasPrefix("System Stats, CPU "))
    }

    // MARK: Attach when touched (window-server, top-left-origin coordinates)

    private let dock = CGRect(x: 400, y: 1000, width: 600, height: 64)   // floats 16 pt above a 1080-high screen's bottom

    private func win(_ r: CGRect) -> Intellihide.Window { Intellihide.Window(pid: 1, bounds: r) }

    func testAttachesWhenAWindowReachesTheGap() {
        // A maximized window stretching to the bottom edge fills the gap.
        XCTAssertTrue(Intellihide.touches(dock: dock, gap: 16, windows: [win(CGRect(x: 0, y: 25, width: 1920, height: 1055))]))
        // A window ending 10 pt above the Dock is within the gap.
        XCTAssertTrue(Intellihide.touches(dock: dock, gap: 16, windows: [win(CGRect(x: 500, y: 100, width: 300, height: 890))]))
    }

    func testFloatsWhenWindowsStayClear() {
        XCTAssertFalse(Intellihide.touches(dock: dock, gap: 16, windows: []))
        XCTAssertFalse(Intellihide.touches(dock: dock, gap: 16, windows: [win(CGRect(x: 500, y: 100, width: 300, height: 870))]))
        XCTAssertFalse(Intellihide.touches(dock: dock, gap: 16, windows: [win(CGRect(x: 0, y: 900, width: 300, height: 180))]))
    }

    func testAttachedFrameSitsFlush() {
        var a = Appearance()
        a.edge = .bottom
        a.edgeGap = 16
        let screen = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let size = NSSize(width: 600, height: 64)
        XCTAssertEqual(DockController.frame(for: a, size: size, screenFrame: screen).minY, 16)
        let flush = DockController.frame(for: a, size: size, screenFrame: screen, attached: true)
        XCTAssertEqual(flush.minY, 0)
        XCTAssertEqual(flush.minX, DockController.frame(for: a, size: size, screenFrame: screen).minX)
    }

    func testExtrasDecodeDefaults() throws {
        let empty = try JSONDecoder().decode(DockExtras.self, from: Data("{}".utf8))
        XCTAssertFalse(empty.attachWhenTouched)
        let on = try JSONDecoder().decode(DockExtras.self, from: Data(#"{"attachWhenTouched":true}"#.utf8))
        XCTAssertTrue(on.attachWhenTouched)
        let round = try JSONDecoder().decode(DockExtras.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(round.attachWhenTouched)
    }

    func testStatsNotificationReachesObservers() {
        // The same subscription DockItemCell and the popover labels make.
        var got = false
        let token = DockWidgets.observe(.systemStats) { got = true }
        defer { NotificationCenter.default.removeObserver(token) }
        NotificationCenter.default.post(name: DockWidgets.changed, object: WidgetKind.clock)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(got)
        NotificationCenter.default.post(name: DockWidgets.changed, object: WidgetKind.systemStats)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(got)
    }

    @MainActor
    func testAttachSquaresTheSlabInPlaceWithoutARebuild() {
        let view = DockContentView(frame: .zero)
        view.configure(items: [], iconSize: 48, running: [], style: .solid, cornerRadius: 10)
        let slab = view.styleWrapper
        XCTAssertEqual(slab?.layer?.cornerRadius, 10)
        view.setSlabCorner(0)
        XCTAssertTrue(view.styleWrapper === slab)
        XCTAssertEqual(slab?.layer?.cornerRadius, 0)
        // The next configure pass (which passes 0 while attached) finds nothing to restyle.
        view.configure(items: [], iconSize: 48, running: [], style: .solid, cornerRadius: 0)
        XCTAssertTrue(view.styleWrapper === slab)
        view.setSlabCorner(10)
        XCTAssertEqual(slab?.layer?.cornerRadius, 10)
    }
}
