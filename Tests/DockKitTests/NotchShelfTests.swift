import XCTest
import ConfigKit
@testable import DockKit

final class NotchShelfTests: XCTestCase {
    typealias L = NotchShelfLogic
    // A 14" MacBook Pro: 1512×982, 32 pt notch ~185 wide, as reported by the auxiliary areas.
    let laptop = NSRect(x: 0, y: 0, width: 1512, height: 982)
    let external = NSRect(x: 1512, y: 0, width: 1920, height: 1080)

    func testNotchRectFromAuxiliaryAreas() {
        let notch = L.notchRect(frame: laptop, topInset: 32, leftWidth: 663, rightWidth: 664)
        XCTAssertEqual(notch, NSRect(x: 663, y: 950, width: 185, height: 32))
        // On a display placed elsewhere, the rect follows its frame.
        let moved = NSRect(x: -1512, y: 200, width: 1512, height: 982)
        XCTAssertEqual(L.notchRect(frame: moved, topInset: 32, leftWidth: 663, rightWidth: 664),
                       NSRect(x: -849, y: 1150, width: 185, height: 32))
    }

    func testNoNotch() {
        XCTAssertNil(L.notchRect(frame: external, topInset: 0, leftWidth: nil, rightWidth: nil))
        XCTAssertNil(L.notchRect(frame: external, topInset: 24, leftWidth: nil, rightWidth: 600))
        XCTAssertNil(L.notchRect(frame: laptop, topInset: 32, leftWidth: 800, rightWidth: 800))   // nonsense widths
    }

    // The external display's menu bar is 24 pt: visibleFrame stops there.
    var externalVisible: NSRect { NSRect(x: 1512, y: 0, width: 1920, height: 1056) }

    func testHotspotFallsBackToFakeOnlyWhenAllowed() {
        XCTAssertNil(L.hotspot(frame: external, visibleFrame: externalVisible, notch: nil, allowFake: false))
        XCTAssertEqual(L.hotspot(frame: external, visibleFrame: externalVisible, notch: nil, allowFake: true),
                       NSRect(x: 1512 + 960 - 100, y: 1056, width: 200, height: 24))
        let notch = NSRect(x: 663, y: 950, width: 185, height: 32)
        XCTAssertEqual(L.hotspot(frame: laptop, visibleFrame: laptop, notch: notch, allowFake: true), notch)
    }

    func testFakeHotspotIsMenuBarTallAndSkippedWhenItAutoHides() {
        let tall = NSRect(x: 1512, y: 0, width: 1920, height: 1043)   // 37 pt menu bar
        XCTAssertEqual(L.hotspot(frame: external, visibleFrame: tall, notch: nil, allowFake: true)?.height, 37)
        // Auto-hiding menu bar: visibleFrame reaches the top, so no hotspot that would sit over windows.
        XCTAssertNil(L.hotspot(frame: external, visibleFrame: external, notch: nil, allowFake: true))
        // A Dock on the left trims visibleFrame's side, not its top.
        let dockLeft = NSRect(x: 1600, y: 0, width: 1832, height: 1056)
        XCTAssertEqual(L.hotspot(frame: external, visibleFrame: dockLeft, notch: nil, allowFake: true)?.height, 24)
    }

    func testShapeIsNeckInMenuBarAndBodyBelow() {
        let notch = NSRect(x: 663, y: 950, width: 185, height: 32)
        let panel = L.expandedFrame(around: notch, in: laptop)
        let s = L.shape(panel: panel, spot: notch)
        XCTAssertEqual(s.neck, notch)
        XCTAssertEqual(s.body, NSRect(x: panel.minX, y: panel.minY, width: panel.width, height: panel.height - 32))
        XCTAssertEqual(s.body.maxY, 950)   // the body starts at the menu bar's bottom
        // Neck and body count as over the panel.
        XCTAssertTrue(L.inShape(NSPoint(x: 700, y: 982), panel: panel, spot: notch))
        XCTAssertTrue(L.inShape(NSPoint(x: panel.minX + 2, y: 900), panel: panel, spot: notch))
        // The menu-bar band beside the notch (status items) is off the panel, so the shelf closes.
        let beside = NSPoint(x: notch.maxX + 20, y: 970)
        XCTAssertTrue(L.contains(panel, beside))
        XCTAssertFalse(L.inShape(beside, panel: panel, spot: notch))
        XCTAssertFalse(L.inShape(NSPoint(x: notch.minX - 1, y: 960), panel: panel, spot: notch))
        XCTAssertEqual(L.decide(isOpen: true, inHotspot: false,
                                overPanel: L.inShape(beside, panel: panel, spot: notch), fileDrag: false), .closeSoon)
        // While the panel is still the size of the notch (start of the animation) there is no body.
        let start = L.shape(panel: notch, spot: notch)
        XCTAssertEqual(start.neck, notch)
        XCTAssertEqual(start.body.height, 0)
    }

    func testDragPasteboardReadOncePerDrag() {
        var probe = L.DragProbe(lastCount: 5)
        var reads = 0
        let count = { () -> Int in reads += 1; return 6 }
        XCTAssertTrue(probe.probe(count: count, hasFiles: { true }))
        XCTAssertTrue(probe.probe(count: count, hasFiles: { XCTFail("read again"); return false }))
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(probe.checked)
        // Mouse up / down starts a new drag; the same pasteboard (no new session) isn't a file drag.
        probe.reset()
        XCTAssertFalse(probe.checked)
        XCTAssertFalse(probe.fileDrag)
        XCTAssertFalse(probe.probe(count: count, hasFiles: { XCTFail("stale count needs no file check"); return true }))
        XCTAssertEqual(reads, 2)
        XCTAssertFalse(probe.probe(count: count, hasFiles: { true }))
        XCTAssertEqual(reads, 2)
    }

    func testHitTestingIsInclusiveAtTheTopEdge() {
        let notch = NSRect(x: 663, y: 950, width: 185, height: 32)
        let spots = [notch, L.hotspot(frame: external, visibleFrame: externalVisible, notch: nil, allowFake: true)!]
        XCTAssertEqual(L.hotspot(containing: NSPoint(x: 700, y: 982), in: spots), notch)   // very top
        XCTAssertEqual(L.hotspot(containing: NSPoint(x: 663, y: 950), in: spots), notch)   // corner
        XCTAssertNil(L.hotspot(containing: NSPoint(x: 662, y: 970), in: spots))            // beside, over menu extras
        XCTAssertNil(L.hotspot(containing: NSPoint(x: 700, y: 949), in: spots))            // just below
        XCTAssertEqual(L.hotspot(containing: NSPoint(x: 2472, y: 1080), in: spots), spots[1])
        XCTAssertNil(L.hotspot(containing: NSPoint(x: 700, y: 982), in: []))
    }

    func testExpandedFrameCentredAndClamped() {
        let notch = NSRect(x: 663, y: 950, width: 185, height: 32)
        let f = L.expandedFrame(around: notch, in: laptop)
        XCTAssertEqual(f.size, L.expandedSize)
        XCTAssertEqual(f.midX, notch.midX, accuracy: 0.001)
        XCTAssertEqual(f.maxY, laptop.maxY)
        // A hotspot near a side is pulled back onto the screen.
        let left = L.expandedFrame(around: NSRect(x: 10, y: 950, width: 100, height: 32), in: laptop)
        XCTAssertEqual(left.minX, laptop.minX)
        let right = L.expandedFrame(around: NSRect(x: 1450, y: 950, width: 60, height: 32), in: laptop)
        XCTAssertEqual(right.maxX, laptop.maxX)
        // A screen narrower than the panel gets a panel as wide as the screen.
        let tiny = NSRect(x: 100, y: 0, width: 300, height: 400)
        let t = L.expandedFrame(around: NSRect(x: 150, y: 368, width: 200, height: 32), in: tiny)
        XCTAssertEqual(t, NSRect(x: 100, y: 400 - L.expandedSize.height, width: 300, height: L.expandedSize.height))
    }

    func testOpenCloseDecisions() {
        // Closed
        XCTAssertEqual(L.decide(isOpen: false, inHotspot: true, overPanel: false, fileDrag: false), .startDwell)
        XCTAssertEqual(L.decide(isOpen: false, inHotspot: true, overPanel: false, fileDrag: true), .openNow)
        XCTAssertEqual(L.decide(isOpen: false, inHotspot: false, overPanel: false, fileDrag: true), .cancelDwell)
        XCTAssertEqual(L.decide(isOpen: false, inHotspot: false, overPanel: false, fileDrag: false), .cancelDwell)
        // Open
        XCTAssertEqual(L.decide(isOpen: true, inHotspot: true, overPanel: false, fileDrag: false), .keep)
        XCTAssertEqual(L.decide(isOpen: true, inHotspot: false, overPanel: true, fileDrag: false), .keep)
        XCTAssertEqual(L.decide(isOpen: true, inHotspot: false, overPanel: true, fileDrag: true), .keep)
        XCTAssertEqual(L.decide(isOpen: true, inHotspot: false, overPanel: false, fileDrag: true), .closeSoon)
        XCTAssertEqual(L.decide(isOpen: true, inHotspot: false, overPanel: false, fileDrag: false), .closeSoon)
    }

    func testPrefsDefaultOffAndLenient() throws {
        XCTAssertFalse(NotchShelfPrefs().enabled)
        let decoded = try JSONDecoder().decode(NotchShelfPrefs.self, from: Data(#"{"enabled":true,"showWithoutNotch":"x"}"#.utf8))
        XCTAssertEqual(decoded, NotchShelfPrefs(enabled: true, showWithoutNotch: false))
    }
}
