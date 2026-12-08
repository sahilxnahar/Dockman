import XCTest
import ConfigKit
@testable import DockKit

final class P4StackTests: XCTestCase {
    func testOldConfigDecodesDefaults() throws {
        let old = try JSONDecoder().decode(DockExtras.self, from: Data(#"{"middleClick":"hide"}"#.utf8))
        XCTAssertFalse(old.groupRunningApps)
        XCTAssertEqual(old.previewTrigger, .hover)
        XCTAssertEqual(old.middleClick, .hide)
    }

    func testUnknownTriggerFallsBackToHover() throws {
        let bad = try JSONDecoder().decode(DockExtras.self, from: Data(#"{"previewTrigger":"wink","groupRunningApps":"yes"}"#.utf8))
        XCTAssertEqual(bad.previewTrigger, .hover)
        XCTAssertFalse(bad.groupRunningApps)
    }

    func testRoundTrip() throws {
        var extras = DockExtras()
        extras.groupRunningApps = true
        extras.previewTrigger = .optionClick
        let back = try JSONDecoder().decode(DockExtras.self, from: JSONEncoder().encode(extras))
        XCTAssertEqual(back, extras)
    }

    func testStackHoldsUnpinnedRunningAppsOnce() {
        let running = [
            RunningAppInfo(bundleID: "z", bundlePath: "/Z.app", name: "Zeta", isActive: false),
            RunningAppInfo(bundleID: "p", bundlePath: "/P.app", name: "Pinned", isActive: false),
            RunningAppInfo(bundleID: nil, bundlePath: nil, name: "Helper", isActive: false),
            RunningAppInfo(bundleID: "a", bundlePath: "/A.app", name: "Alpha", isActive: true),
            RunningAppInfo(bundleID: "a", bundlePath: "/A.app", name: "Alpha", isActive: false),
        ]
        let zone = RunningZone.apps(running: running, pinnedAppPaths: ["/P.app"])
        XCTAssertEqual(OpenAppsStack.members(zone).compactMap(\.bundlePath), ["/A.app", "/Z.app"])
        XCTAssertTrue(OpenAppsStack.members(RunningZone.apps(running: [running[1]], pinnedAppPaths: ["/P.app"])).isEmpty)
    }

    func testOptionOpensPreviewOnlyOnRealOptionClick() {
        XCTAssertTrue(PreviewClick.optionOpensPreview(trigger: .optionClick, eventType: .leftMouseUp, modifiers: .option))
        // VoiceOver press: ⌥ held but no mouse-up event.
        XCTAssertFalse(PreviewClick.optionOpensPreview(trigger: .optionClick, eventType: .keyDown, modifiers: [.control, .option]))
        XCTAssertFalse(PreviewClick.optionOpensPreview(trigger: .optionClick, eventType: nil, modifiers: .option))
        XCTAssertFalse(PreviewClick.optionOpensPreview(trigger: .optionClick, eventType: .leftMouseUp, modifiers: []))
        XCTAssertFalse(PreviewClick.optionOpensPreview(trigger: .hover, eventType: .leftMouseUp, modifiers: .option))
        XCTAssertFalse(PreviewClick.optionOpensPreview(trigger: .longPress, eventType: .leftMouseUp, modifiers: .option))
    }

    @MainActor func testLongPressTimerOnlyWithHookAndDroppedOnRemoval() {
        let cell = DockItemCell(item: .app(bundlePath: "/A.app", label: nil), modelIndex: 0, iconSize: 48, edge: .bottom)
        cell.startLongPress()
        XCTAssertNil(cell.pressTimer)
        cell.onLongPress = { true }
        cell.startLongPress()
        XCTAssertNotNil(cell.pressTimer)
        cell.viewWillMove(toWindow: nil)
        XCTAssertNil(cell.pressTimer)
    }
}
