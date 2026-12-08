import XCTest
import AppKit
import SpacesKit
import ConfigKit
@testable import DockKit

final class ReviewDTests: XCTestCase {

    // The ordinal counts user desktops only, the same list the picker saves into.
    func testOrdinalSkipsFullScreenSpaces() {
        let spaces = [SpaceInfo(id: 10, uuid: nil, type: .user),
                      SpaceInfo(id: 11, uuid: nil, type: .fullscreen),
                      SpaceInfo(id: 12, uuid: nil, type: .user)]
        let topo = SpacesTopology(displays: [ManagedDisplay(displayIdentifier: "Main", currentSpace: spaces[0], spaces: spaces)],
                                  spansDisplays: true)
        let binding = Binding(mode: .spaces, spaces: [SpaceRef(spaceID: 4, displayUUID: "Main", ordinalIndex: 1)])
        XCTAssertEqual(BindingResolver.resolve(binding, topology: topo, displayUUID: "Main"), [12])
    }

    func testRadialCenterClampedOnScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let c = RadialMath.clampedCenter(CGPoint(x: 500, y: 30), side: 300, screen: screen)
        XCTAssertEqual(c, CGPoint(x: 500, y: 150))
        XCTAssertEqual(RadialMath.clampedCenter(CGPoint(x: 400, y: 400), side: 300, screen: screen), CGPoint(x: 400, y: 400))
        // A screen smaller than the ring leaves the point alone.
        XCTAssertEqual(RadialMath.clampedCenter(CGPoint(x: 5, y: 5), side: 300, screen: NSRect(x: 0, y: 0, width: 100, height: 100)),
                       CGPoint(x: 5, y: 5))
    }

    func testClampedRadialHighlightsNothingUntilThePointerMoves() {
        // Unclamped, nearest-icon matches the sector rule.
        for p in [CGPoint(x: 0, y: 100), CGPoint(x: 100, y: 0), CGPoint(x: 70, y: 70), CGPoint(x: -10, y: 100)] {
            XCTAssertEqual(RadialMath.nearestSlot(to: p, count: 8), RadialMath.slot(for: p, count: 8))
        }
        // Clamped 120 pt up from a bottom-edge pointer: the start is outside the centre's dead zone but picks nothing.
        let start = CGPoint(x: 0, y: -120)
        XCTAssertNil(RadialMath.nearestSlot(to: start, start: start, count: 8))
        XCTAssertNil(RadialMath.nearestSlot(to: CGPoint(x: 0, y: -100), start: start, count: 8))   // 20 pt: still resting
        XCTAssertEqual(RadialMath.nearestSlot(to: CGPoint(x: 80, y: -80), start: start, count: 8), 3)   // toward the lower-right icon
        XCTAssertEqual(RadialMath.nearestSlot(to: CGPoint(x: 0, y: 90), start: start, count: 8), 0)     // across to the top
        XCTAssertNil(RadialMath.nearestSlot(to: CGPoint(x: 5, y: 5), start: start, count: 8))           // the centre cancels
    }

    private let monitors = [
        MonitorInfo(uuid: "D1", ordinal: 1, name: "Built-in", isMain: true, frame: NSRect(x: 0, y: 0, width: 1000, height: 800)),
        MonitorInfo(uuid: "D2", ordinal: 2, name: "External", isMain: false, frame: NSRect(x: 1000, y: 0, width: 1000, height: 800)),
    ]

    func testMapRefusesToDeselectLastMonitorAndIsAccessible() {
        let map = MonitorMapView(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        map.monitors = monitors
        map.multiSelect = true
        map.selected = ["D1"]
        let children = map.accessibilityChildren() as? [NSAccessibilityElement] ?? []
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(children[1].accessibilityLabel(), "Monitor 2, External")
        _ = children[0].accessibilityPerformPress()
        XCTAssertEqual(map.selected, ["D1"])   // empty would mean "all monitors"
        _ = children[1].accessibilityPerformPress()
        XCTAssertEqual(map.selected, ["D1", "D2"])
        XCTAssertEqual(children[1].accessibilityValue() as? Int, 1)
    }

    func testPinHereUsesSelectedMonitorsCurrentSpace() {
        let d1 = [SpaceInfo(id: 11, uuid: nil, type: .user), SpaceInfo(id: 12, uuid: nil, type: .user)]
        let d2 = [SpaceInfo(id: 21, uuid: nil, type: .user), SpaceInfo(id: 22, uuid: nil, type: .user)]
        let topo = SpacesTopology(displays: [ManagedDisplay(displayIdentifier: "D1", currentSpace: d1[0], spaces: d1),
                                             ManagedDisplay(displayIdentifier: "D2", currentSpace: d2[1], spaces: d2)],
                                  spansDisplays: false)
        let picker = MonitorSpacePicker(frame: NSRect(x: 0, y: 0, width: 380, height: 400))
        var committed: Binding?
        picker.onCommit = { committed = $0 }
        picker.configure(dockName: "Test", topology: topo, monitors: monitors,
                         currentBinding: Binding(mode: .allSpaces, displayUUIDs: ["D2"]), activeSpaceID: 11)
        picker.pinHere()
        XCTAssertEqual(committed?.mode, .spaces)
        XCTAssertEqual(committed?.spaces.first?.spaceID, 22)
    }
}
