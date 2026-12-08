import XCTest
import ConfigKit
@testable import DockKit

final class SnapZonesTests: XCTestCase {
    private let area = NSRect(x: 0, y: 70, width: 1001, height: 731)

    func testZonesTileTheAreaWithoutGapsOrOverlap() {
        for layout in SnapZones.Layout.allCases {
            let frames = layout.zones.map { SnapZones.frame(of: $0, in: area) }
            XCTAssertEqual(frames.reduce(0) { $0 + $1.width * $1.height }, area.width * area.height, "\(layout)")
            for (i, a) in frames.enumerated() {
                XCTAssertTrue(area.contains(a), "\(layout) zone \(i)")
                for b in frames[(i + 1)...] { XCTAssertTrue(a.intersection(b).isEmpty, "\(layout) overlap") }
            }
        }
    }

    func testZoneFramesReadTopDown() {
        let quarters = SnapZones.Layout.quarters.zones.map { SnapZones.frame(of: $0, in: area) }
        // First quarter is top-left: in AppKit that is the higher y.
        XCTAssertEqual(quarters[0].maxY, area.maxY)
        XCTAssertEqual(quarters[0].minX, area.minX)
        XCTAssertEqual(quarters[3].minY, area.minY)
        XCTAssertEqual(quarters[3].maxX, area.maxX)
        let twoThirds = SnapZones.frame(of: SnapZones.Layout.twoThirdsOneThird.zones[0], in: area)
        XCTAssertEqual(twoThirds, NSRect(x: 0, y: 70, width: 667, height: 731))
    }

    func testUsableCarvesEachDockFromItsEdge() {
        let v = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let bottom = NSRect(x: 400, y: 4, width: 640, height: 70)
        let left = NSRect(x: 0, y: 200, width: 60, height: 400)
        let right = NSRect(x: 1380, y: 200, width: 60, height: 400)
        let top = NSRect(x: 400, y: 825, width: 640, height: 50)
        XCTAssertEqual(WindowSnap.usable(screenVisible: v, dockFrames: [bottom]), NSRect(x: 0, y: 74, width: 1440, height: 801))
        XCTAssertEqual(WindowSnap.usable(screenVisible: v, dockFrames: [left]), NSRect(x: 60, y: 0, width: 1380, height: 875))
        XCTAssertEqual(WindowSnap.usable(screenVisible: v, dockFrames: [right]), NSRect(x: 0, y: 0, width: 1380, height: 875))
        XCTAssertEqual(WindowSnap.usable(screenVisible: v, dockFrames: [top]), NSRect(x: 0, y: 0, width: 1440, height: 825))
        XCTAssertEqual(WindowSnap.usable(screenVisible: v, dockFrames: [bottom, left]), NSRect(x: 60, y: 74, width: 1380, height: 801))
    }

    func testUsableIgnoresDocksElsewhereOrInTheMiddle() {
        let v = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let otherDisplay = NSRect(x: 2000, y: 0, width: 600, height: 70)
        let middle = NSRect(x: 300, y: 300, width: 840, height: 300)
        XCTAssertEqual(WindowSnap.usable(screenVisible: v, dockFrames: [otherDisplay]), v)
        XCTAssertEqual(WindowSnap.usable(screenVisible: v, dockFrames: [middle]), v)
    }

    func testAXConversionOnMultipleDisplays() {
        let primaryMaxY: CGFloat = 900
        // Primary display, top-left window: AX y counts down from the primary's top.
        XCTAssertEqual(WindowSnap.axRect(NSRect(x: 0, y: 700, width: 400, height: 200), primaryMaxY: primaryMaxY),
                       CGRect(x: 0, y: 0, width: 400, height: 200))
        // A display above the primary has negative AX y; one to the left has negative x.
        XCTAssertEqual(WindowSnap.axRect(NSRect(x: 100, y: 1000, width: 400, height: 300), primaryMaxY: primaryMaxY),
                       CGRect(x: 100, y: -400, width: 400, height: 300))
        XCTAssertEqual(WindowSnap.axRect(NSRect(x: -1920, y: -200, width: 960, height: 1080), primaryMaxY: primaryMaxY),
                       CGRect(x: -1920, y: 20, width: 960, height: 1080))
        let r = NSRect(x: -1920, y: -200, width: 960, height: 1080)
        XCTAssertEqual(WindowSnap.appKitRect(WindowSnap.axRect(r, primaryMaxY: primaryMaxY), primaryMaxY: primaryMaxY), r)
    }

    func testTopStripSkipsSeamsAndTheMissionControlEdge() {
        let primary = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let above = NSRect(x: 200, y: 900, width: 1920, height: 1080)
        let screens = [primary, above]
        XCTAssertEqual(SnapZones.screen(inTopStripAt: NSPoint(x: 100, y: 890), screens: screens), primary)
        XCTAssertEqual(SnapZones.screen(inTopStripAt: NSPoint(x: 100, y: 876), screens: screens), primary, "strip bottom")
        XCTAssertNil(SnapZones.screen(inTopStripAt: NSPoint(x: 100, y: 899), screens: screens), "top edge is Mission Control's")
        XCTAssertNil(SnapZones.screen(inTopStripAt: NSPoint(x: 100, y: 898), screens: screens), "top edge is Mission Control's")
        XCTAssertNil(SnapZones.screen(inTopStripAt: NSPoint(x: 500, y: 890), screens: screens), "seam to the display above")
        XCTAssertEqual(SnapZones.screen(inTopStripAt: NSPoint(x: 500, y: 1970), screens: screens), above)
        XCTAssertNil(SnapZones.screen(inTopStripAt: NSPoint(x: 100, y: 870), screens: screens), "below the strip")
    }

    func testWindowUnderPointerIsTopmostNormalOne() {
        func w(_ id: Int, pid: Int, layer: Int = 0, _ r: CGRect) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: r.dictionaryRepresentation]
        }
        let info = [w(1, pid: 9, layer: 25, CGRect(x: 0, y: 0, width: 800, height: 600)),   // status-level panel
                    w(2, pid: 7, CGRect(x: 0, y: 0, width: 800, height: 600)),               // Dockman's own
                    w(3, pid: 5, CGRect(x: 10, y: 10, width: 90, height: 40)),               // too small
                    w(4, pid: 5, CGRect(x: 0, y: 0, width: 400, height: 300)),
                    w(5, pid: 6, CGRect(x: 0, y: 0, width: 800, height: 600))]
        XCTAssertEqual(SnapLayouts.window(at: CGPoint(x: 20, y: 20), in: info, excluding: 7)?.id, 4)
        XCTAssertEqual(SnapLayouts.window(at: CGPoint(x: 500, y: 20), in: info, excluding: 7)?.id, 5)
        XCTAssertNil(SnapLayouts.window(at: CGPoint(x: 900, y: 20), in: info, excluding: 7))
    }

    func testRestingFrameDropsMagnificationHeadroom() {
        let f = NSRect(x: 100, y: 0, width: 600, height: 120)
        XCTAssertEqual(DockPanel.resting(f, edge: .bottom, headroom: 50), NSRect(x: 100, y: 0, width: 600, height: 70))
        XCTAssertEqual(DockPanel.resting(f, edge: .top, headroom: 50), NSRect(x: 100, y: 50, width: 600, height: 70))
        let v = NSRect(x: 1300, y: 100, width: 120, height: 600)
        XCTAssertEqual(DockPanel.resting(v, edge: .right, headroom: 50), NSRect(x: 1350, y: 100, width: 70, height: 600))
        XCTAssertEqual(DockPanel.resting(v, edge: .left, headroom: 50), NSRect(x: 1300, y: 100, width: 70, height: 600))
        XCTAssertEqual(DockPanel.resting(f, edge: .bottom, headroom: 0), f)
    }

    func testPickerHitAndKeepOpen() {
        let t = SnapZones.thumbRect(0)
        XCTAssertEqual(SnapZones.hit(NSPoint(x: t.minX + 5, y: t.midY))?.zone, 0)
        XCTAssertEqual(SnapZones.hit(NSPoint(x: t.maxX - 5, y: t.midY))?.zone, 1)
        let q = SnapZones.thumbRect(2)
        XCTAssertEqual(SnapZones.hit(NSPoint(x: q.maxX - 5, y: q.minY + 5))?.zone, 3, "bottom-right quarter")
        XCTAssertNil(SnapZones.hit(NSPoint(x: 1, y: 1)))

        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let picker = SnapZones.pickerFrame(screen: screen, visible: NSRect(x: 0, y: 0, width: 1440, height: 867))
        XCTAssertEqual(picker.midX, 720, accuracy: 1)
        XCTAssertTrue(SnapZones.keepsOpen(NSPoint(x: 720, y: 900), picker: picker, screen: screen))
        XCTAssertTrue(SnapZones.keepsOpen(NSPoint(x: picker.midX, y: picker.midY), picker: picker, screen: screen))
        XCTAssertFalse(SnapZones.keepsOpen(NSPoint(x: 720, y: 400), picker: picker, screen: screen))
        XCTAssertFalse(SnapZones.keepsOpen(NSPoint(x: 100, y: 899), picker: picker, screen: screen))
    }
}
