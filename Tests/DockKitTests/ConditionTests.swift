import XCTest
import IOKit.ps
import ConfigKit
@testable import DockKit

final class ConditionTests: XCTestCase {
    private let a = DockItem.app(bundlePath: "/A.app", label: nil)
    private let b = DockItem.app(bundlePath: "/B.app", label: nil)
    private let c = DockItem.app(bundlePath: "/C.app", label: nil)

    private func json(_ dock: DockModel) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(dock)) as! [String: Any]
    }

    func testRoundTrip() throws {
        var dock = DockModel(name: "D", items: [a], binding: .allSpaces)
        dock.itemConditions = ["/A.app": .onBattery, "widget:clock": .inMeeting]
        let back = try JSONDecoder().decode(DockModel.self, from: JSONEncoder().encode(dock))
        XCTAssertEqual(back.itemConditions, dock.itemConditions)
    }

    func testMissingFieldDecodesEmpty() throws {
        var obj = try json(DockModel(name: "D", items: [a], binding: .allSpaces))
        obj.removeValue(forKey: "itemConditions")
        let back = try JSONDecoder().decode(DockModel.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(back.itemConditions, [:])
    }

    func testUnknownConditionIsKeptAndRewritten() throws {
        var obj = try json(DockModel(name: "D", items: [a], binding: .allSpaces))
        obj["itemConditions"] = ["/A.app": "vpnOn", "/B.app": "onWifiNamedHome"]
        let back = try JSONDecoder().decode(DockModel.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(back.name, "D")
        XCTAssertEqual(back.itemConditions, ["/A.app": .vpnOn])
        XCTAssertEqual(try json(back)["itemConditions"] as? [String: String], ["/A.app": "vpnOn", "/B.app": "onWifiNamedHome"])
    }

    func testConditionKeyPerKind() {
        XCTAssertEqual(a.conditionKey, "/A.app")
        XCTAssertEqual(DockItem.file(path: "/f.txt", label: nil).conditionKey, "/f.txt")
        XCTAssertEqual(DockItem.folder(path: "/Dl", label: nil, style: .grid).conditionKey, "/Dl")
        XCTAssertEqual(DockItem.action(DockAction(kind: .openURL, value: "https://x.y")).conditionKey, "action:https://x.y\u{1F}")
        XCTAssertEqual(DockItem.widget(.clock).conditionKey, "widget:clock")
        XCTAssertEqual(DockItem.appGroup(name: "Work", apps: []).conditionKey, "group:Work")
        XCTAssertNil(DockItem.spacer(points: 10).conditionKey)
        XCTAssertNil(DockItem.separator.conditionKey)
        XCTAssertNil(DockItem.runningAppsZone.conditionKey)
    }

    func testFilteringKeepsModelIndices() {
        let items = [a, b, .separator, c]
        let conds: [String: ItemCondition] = ["/B.app": .onBattery, "/C.app": .onPower]
        let visible = DockContentView.visibleIndices(items, conditions: conds, active: [.onPower])
        XCTAssertEqual(visible, [0, 2, 3])
        XCTAssertEqual(DockContentView.visibleIndices(items, conditions: conds, active: [.onBattery]), [0, 1, 2])
        // A drop between the visible cells A(0) and separator(2) lands at model index 2 — after hidden B.
        let centers = zip(visible, [10.0, 70.0, 130.0]).map { (index: $0, center: CGFloat($1)) }
        XCTAssertEqual(DockContentView.insertionIndex(cursor: 50, centers: centers, descending: false, itemCount: 4), 2)
        XCTAssertEqual(DockContentView.insertionIndex(cursor: 100, centers: centers, descending: false, itemCount: 4), 3)
        XCTAssertEqual(DockContentView.insertionIndex(cursor: 200, centers: centers, descending: false, itemCount: 4), 4)
    }

    func testVPNInterfaceRule() {
        XCTAssertTrue(ConditionMonitor.vpnConnected(interfaces: ["lo0", "en0", "utun4"]))
        XCTAssertTrue(ConditionMonitor.vpnConnected(interfaces: ["ipsec0"]))
        XCTAssertTrue(ConditionMonitor.vpnConnected(interfaces: ["ppp0"]))
        XCTAssertFalse(ConditionMonitor.vpnConnected(interfaces: ["lo0", "en0", "bridge0"]))
    }

    func testPowerStateParse() {
        let onBattery: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue]
        let onAC: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSPowerSourceStateKey: kIOPSACPowerValue]
        XCTAssertEqual(ConditionMonitor.onBattery(sources: [onBattery]), true)
        XCTAssertEqual(ConditionMonitor.onBattery(sources: [onAC]), false)
        XCTAssertNil(ConditionMonitor.onBattery(sources: []))
        XCTAssertNil(ConditionMonitor.onBattery(sources: [[kIOPSTypeKey: "UPS"]]))
    }

    func testDesktopMacCountsAsOnPower() {
        XCTAssertEqual(ConditionMonitor.powerCondition(onBattery: nil), .onPower)
        XCTAssertEqual(ConditionMonitor.powerCondition(onBattery: false), .onPower)
        XCTAssertEqual(ConditionMonitor.powerCondition(onBattery: true), .onBattery)
    }

    func testCopiesOfOneActionHaveOwnKeys() {
        let plain = DockItem.action(DockAction(kind: .launchApp, value: "/A.app"))
        var named = DockAction(kind: .launchApp, value: "/A.app"); named.label = "Work"
        var withArgs = DockAction(kind: .launchApp, value: "/A.app"); withArgs.arguments = ["-x"]
        let keys = [plain, .action(named), .action(withArgs)].compactMap(\.conditionKey)
        XCTAssertEqual(Set(keys).count, 3)
    }

    func testPruneDropsConditionsOfRemovedItems() {
        var dock = DockModel(name: "D", items: [a, b], binding: .allSpaces)
        dock.itemConditions = ["/A.app": .vpnOn, "/B.app": .onPower]
        dock.items = [a]
        dock.pruneItemConditions()
        XCTAssertEqual(dock.itemConditions, ["/A.app": .vpnOn])
        dock.items = [a, b]   // re-pinned B shows always
        XCTAssertTrue(DockContentView.isShown(b, conditions: dock.itemConditions, active: []))
    }

    func testMeetingFailsOpenWithoutCalendarAccess() {
        XCTAssertTrue(ConditionMonitor.inMeeting(authorized: false) { XCTFail("no query without access"); return false })
        XCTAssertFalse(ConditionMonitor.inMeeting(authorized: true) { false })
        XCTAssertTrue(ConditionMonitor.inMeeting(authorized: true) { true })
    }

    func testOnlyUsedConditionsArePolled() {
        var d1 = DockModel(name: "1", items: [a], binding: .allSpaces)
        let d2 = DockModel(name: "2", items: [b], binding: .allSpaces)
        XCTAssertEqual(ConditionMonitor.usedConditions(docks: [d1, d2]), [])
        d1.itemConditions = ["/A.app": .onBattery]
        XCTAssertEqual(ConditionMonitor.usedConditions(docks: [d1, d2]), [.onBattery])
        XCTAssertFalse(ConditionMonitor.needsPolling([.onBattery, .onPower]))   // power is pushed
        XCTAssertTrue(ConditionMonitor.needsPolling([.onPower, .vpnOn]))
        XCTAssertTrue(ConditionMonitor.needsPolling([.inMeeting]))
    }
}
