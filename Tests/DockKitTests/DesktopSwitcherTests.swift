import XCTest
import CoreGraphics
import SpacesKit
@testable import DockKit

final class DesktopSwitcherTests: XCTestCase {
    private func window(_ id: Int, pid: Int32, layer: Int = 0, w: CGFloat = 800, h: CGFloat = 600, owner: String = "App") -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: layer, kCGWindowOwnerName as String: owner,
         kCGWindowBounds as String: CGRect(x: 0, y: 0, width: w, height: h).dictionaryRepresentation as NSDictionary]
    }

    func testCountableWindowsKeepsNormalWindowsOfRegularApps() {
        let info = [window(1, pid: 10), window(2, pid: 10, layer: 25), window(3, pid: 99),
                    window(4, pid: 10, w: 40, h: 40), window(5, pid: 11, owner: "Safari")]
        let found = DesktopSwitcher.countableWindows(info, regularPIDs: [10, 11])
        XCTAssertEqual(found.map(\.id), [1, 5])
        XCTAssertEqual(found.last?.owner, "Safari")
    }

    func testTallyCountsEachSpaceAndNamesFirstOwner() {
        let t = DesktopSwitcher.tally([("Mail", [1]), ("Notes", [1, 2]), ("Safari", [3]), ("", [])])
        XCTAssertEqual(t[1], DesktopSwitcher.Tally(count: 2, owner: "Mail"))
        XCTAssertEqual(t[2]?.count, 1)
        XCTAssertEqual(t[3]?.owner, "Safari")
        XCTAssertNil(t[4])
    }

    private let display = ManagedDisplay(
        displayIdentifier: "A", currentSpace: SpaceInfo(id: 3, uuid: nil, type: .user),
        spaces: [SpaceInfo(id: 1, uuid: nil, type: .user), SpaceInfo(id: 2, uuid: nil, type: .fullscreen),
                 SpaceInfo(id: 9, uuid: nil, type: .system), SpaceInfo(id: 3, uuid: nil, type: .user)])

    func testRowsNumberDesktopsAndNameFullScreenSpaces() {
        let rows = DesktopSwitcher.rows(display, tallies: [2: .init(count: 1, owner: "Keynote"), 3: .init(count: 4)])
        XCTAssertEqual(rows.map(\.title), ["Desktop 1", "Keynote", "Desktop 2"])
        XCTAssertEqual(rows.map(\.desktopNumber), [1, nil, 2])
        XCTAssertEqual(rows.map(\.windows), [0, 1, 4])
        XCTAssertEqual(rows.map(\.isCurrent), [false, false, true])
    }

    func testDisplayLookup() {
        let b = ManagedDisplay(displayIdentifier: "B", currentSpace: nil, spaces: [])
        let separate = SpacesTopology(displays: [display, b], spansDisplays: false)
        XCTAssertEqual(DesktopSwitcher.display(in: separate, uuid: "B")?.displayIdentifier, "B")
        XCTAssertEqual(DesktopSwitcher.display(in: separate, uuid: "zzz")?.displayIdentifier, "A")
        let main = ManagedDisplay(displayIdentifier: "Main", currentSpace: nil, spaces: [])
        XCTAssertEqual(DesktopSwitcher.display(in: SpacesTopology(displays: [main], spansDisplays: true), uuid: "B")?.displayIdentifier, "Main")
    }

    func testHotkeysDefaults() {
        let keys = DesktopSwitcher.hotkeys(from: nil)
        XCTAssertTrue(keys.desktop.isEmpty, "Switch to Desktop N is off unless enabled")
        XCTAssertEqual(keys.left?.keyCode, 123)
        XCTAssertEqual(keys.right?.keyCode, 124)
        XCTAssertTrue(CGEventFlags(rawValue: keys.right!.flags).contains(.maskControl))
    }

    func testHotkeysReadEnabledStateAndCustomBinding() {
        let keys = DesktopSwitcher.hotkeys(from: [
            "118": ["enabled": true],
            "119": ["enabled": true, "value": ["parameters": [65535, 0x13, 0x100000], "type": "standard"]],
            "120": ["enabled": false],
            "79": ["enabled": false],
        ])
        XCTAssertEqual(keys.desktop[1], .init(keyCode: 18, flags: CGEventFlags.maskControl.rawValue))
        XCTAssertEqual(keys.desktop[2], .init(keyCode: 0x13, flags: 0x100000))
        XCTAssertNil(keys.desktop[3])
        XCTAssertNil(keys.left)
        XCTAssertNotNil(keys.right)
    }

    func testPlanPrefersDirectShortcutThenArrows() {
        let rows = DesktopSwitcher.rows(display, tallies: [:])   // Desktop 1, full screen, Desktop 2 (current)
        let ctrl1 = DesktopSwitcher.Hotkey(keyCode: 18, flags: 1)
        let left = DesktopSwitcher.Hotkey(keyCode: 123, flags: 2)
        let right = DesktopSwitcher.Hotkey(keyCode: 124, flags: 2)
        let all = DesktopSwitcher.Hotkeys(desktop: [1: ctrl1], left: left, right: right)
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 2, to: 2, hotkeys: all), .stay)
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 2, to: 0, hotkeys: all), .press(ctrl1, times: 1))
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 2, to: 1, hotkeys: all), .press(left, times: 1))
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 0, to: 2, hotkeys: all), .press(right, times: 2))
        let arrowsOnly = DesktopSwitcher.Hotkeys(desktop: [:], left: left, right: nil)
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 2, to: 0, hotkeys: arrowsOnly), .press(left, times: 2))
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 0, to: 2, hotkeys: arrowsOnly), .unavailable)
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: -1, to: 0, hotkeys: all), .press(ctrl1, times: 1))
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: -1, to: 1, hotkeys: all), .unavailable)
    }

    func testWindowsText() {
        XCTAssertEqual(DesktopSwitcher.windowsText(0), "no windows")
        XCTAssertEqual(DesktopSwitcher.windowsText(1), "1 window")
        XCTAssertEqual(DesktopSwitcher.windowsText(3), "3 windows")
    }

    // MARK: Shared shortcut rules (also used by Move Window to Desktop)

    func testHotkeyEntryRules() {
        let keys = DesktopSwitcher.hotkeys(from: [
            "79": ["value": ["parameters": [65535, 123, 262144]]],            // no "enabled": arrows default on
            "118": ["value": ["parameters": [65535, 18, 262144]]],            // no "enabled": digits default off
            "119": ["enabled": true, "value": ["parameters": [65535, 19]]],   // too few parameters: default key
            "120": ["enabled": true, "value": ["parameters": [65535, 20, -1]]], // bad flags: default key
            "81": ["enabled": 0],
        ])
        XCTAssertEqual(keys.left, .init(keyCode: 123, flags: 262144))
        XCTAssertNil(keys.desktop[1])
        XCTAssertEqual(keys.desktop[2], .init(keyCode: 19, flags: CGEventFlags.maskControl.rawValue))
        XCTAssertEqual(keys.desktop[3], .init(keyCode: 20, flags: CGEventFlags.maskControl.rawValue))
        XCTAssertNil(keys.right)
    }

    func testSeparateSpacesOnSeveralDisplaysUseArrowsOnly() {
        let b = ManagedDisplay(displayIdentifier: "B", currentSpace: nil, spaces: [SpaceInfo(id: 7, uuid: nil, type: .user)])
        XCTAssertTrue(DesktopSwitcher.arrowsOnly(SpacesTopology(displays: [display, b], spansDisplays: false)))
        XCTAssertFalse(DesktopSwitcher.arrowsOnly(SpacesTopology(displays: [display], spansDisplays: false)))
        XCTAssertFalse(DesktopSwitcher.arrowsOnly(SpacesTopology(displays: [display], spansDisplays: true)))

        let rows = DesktopSwitcher.rows(display, tallies: [:])   // Desktop 1, full screen, Desktop 2 (current)
        let ctrl1 = DesktopSwitcher.Hotkey(keyCode: 18, flags: 1)
        let left = DesktopSwitcher.Hotkey(keyCode: 123, flags: 2)
        let all = DesktopSwitcher.Hotkeys(desktop: [1: ctrl1], left: left, right: nil)
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 2, to: 0, hotkeys: all, arrowsOnly: true), .press(left, times: 2))
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: -1, to: 0, hotkeys: all, arrowsOnly: true), .unavailable)
        XCTAssertEqual(DesktopSwitcher.plan(rows: rows, from: 2, to: 0, hotkeys: all, arrowsOnly: false), .press(ctrl1, times: 1))
    }

    func testModifiersHeld() {
        XCTAssertFalse(DesktopSwitcher.modifiersHeld([]))
        XCTAssertFalse(DesktopSwitcher.modifiersHeld([.maskAlphaShift, .maskNonCoalesced, .maskSecondaryFn]), "caps lock and fn don't count")
        for flag: CGEventFlags in [.maskCommand, .maskAlternate, .maskControl, .maskShift] {
            XCTAssertTrue(DesktopSwitcher.modifiersHeld([flag, .maskNonCoalesced]))
        }
    }
}
