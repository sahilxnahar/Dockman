import XCTest
import ConfigKit
@testable import DockKit

final class LinkSafetyTests: XCTestCase {

    // MARK: Finding 11: dockman:// links from outside Dockman

    func testReplaceModeBlocksOutsideLinksFromHidingTheMirrorDock() {
        for command: DockmanURL.Command in [.hide(dock: "Mac Dock"), .toggle(dock: "Mac Dock"), .pin(dock: "Mac Dock")] {
            XCTAssertFalse(DockmanURL.allowsExternal(command, targetMirrorsSystemDock: true, replaceMode: true), "\(command)")
        }
        XCTAssertTrue(DockmanURL.allowsExternal(.show(dock: "Mac Dock"), targetMirrorsSystemDock: true, replaceMode: true))
        XCTAssertTrue(DockmanURL.allowsExternal(.settings(dock: "Mac Dock"), targetMirrorsSystemDock: true, replaceMode: true))
    }

    func testOutsideLinksMayHideOtherDocksOrTheMirrorOutsideReplaceMode() {
        XCTAssertTrue(DockmanURL.allowsExternal(.hide(dock: "Dev"), targetMirrorsSystemDock: false, replaceMode: true))
        XCTAssertTrue(DockmanURL.allowsExternal(.hide(dock: "Mac Dock"), targetMirrorsSystemDock: true, replaceMode: false))
    }

    func testEveryChangingLinkAsksButSettingsDoesNot() {
        XCTAssertTrue(DockmanURL.externalNeedsConfirmation(.hide(dock: "Dev")))
        XCTAssertTrue(DockmanURL.externalNeedsConfirmation(.show(dock: "Dev")))
        XCTAssertTrue(DockmanURL.externalNeedsConfirmation(.toggle(dock: "Dev")))
        XCTAssertTrue(DockmanURL.externalNeedsConfirmation(.pin(dock: "Dev")))
        XCTAssertFalse(DockmanURL.externalNeedsConfirmation(.settings(dock: nil)))
    }

    func testCommandExposesDockName() {
        XCTAssertEqual(DockmanURL.parse(URL(string: "dockman://hide?dock=Mac%20Dock")!)?.dock, "Mac Dock")
        XCTAssertNil(DockmanURL.Command.settings(dock: nil).dock)
    }

    // MARK: Finding 14: action items in imported Docks

    private func open(_ value: String, executable: Bool = false) -> Bool {
        DockmanURL.actionNeedsConfirmation(DockAction(kind: .openURL, value: value), isExecutable: { _ in executable })
    }

    func testWebAndDockmanLinksOpenWithoutAsking() {
        XCTAssertFalse(open("https://example.com"))
        XCTAssertFalse(open("HTTP://example.com/a?b=c"))
        XCTAssertFalse(open("dockman://toggle?dock=Dev"))
    }

    func testRunnableLocalFilesAsk() {
        XCTAssertTrue(open("file:///Users/me/evil.command"))
        XCTAssertTrue(open("file:///Applications/Calculator.app"))
        XCTAssertTrue(open("file:///tmp/run.sh"))
        XCTAssertTrue(open("file:///tmp/link.webloc"))
        XCTAssertTrue(open("/tmp/script.applescript"))
        XCTAssertTrue(open("file:///tmp/no-extension", executable: true))
        XCTAssertTrue(open("/usr/local/bin/tool", executable: true))
    }

    func testPlainLocalFilesOpenWithoutAsking() {
        XCTAssertFalse(open("file:///Users/me/notes.txt"))
        XCTAssertFalse(open("/Users/me/photo.png"))
    }

    func testOtherSchemesAndUnparseableValuesAsk() {
        XCTAssertTrue(open("ssh://host"))
        XCTAssertTrue(open("x-apple.systempreferences:com.apple.preference.security"))
        XCTAssertTrue(open("vscode://file/tmp/x"))
        XCTAssertTrue(open("/Applications/My App.app"))   // space: not a valid URL string
    }

    func testCommandActionsNeverAsk() {
        XCTAssertFalse(DockmanURL.actionNeedsConfirmation(DockAction(kind: .command, value: "dockman://hide?dock=Dev"),
                                                          isExecutable: { _ in true }))
    }

    func testRealExecutableCheckIgnoresDirectories() {
        XCTAssertTrue(DockmanURL.isExecutableFile("/bin/sh"))
        XCTAssertFalse(DockmanURL.isExecutableFile("/bin"))
        XCTAssertFalse(DockmanURL.isExecutableFile("/definitely/not/here"))
    }
}
