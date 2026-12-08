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

    func testSyncedRunnableFilesAskOnceAndLocalOnesNever() {
        let defaults = UserDefaults(suiteName: "SyncedFilesTests")!
        defaults.removePersistentDomain(forName: "SyncedFilesTests")
        SyncedFiles.defaults = defaults
        defer { SyncedFiles.defaults = .standard; defaults.removePersistentDomain(forName: "SyncedFilesTests") }
        let local: [DockItem] = [.file(path: "/x/mine.sh", label: nil)]
        let incoming: [DockItem] = local + [.file(path: "/x/new.command", label: nil), .file(path: "/x/doc.txt", label: nil)]
        SyncedFiles.markNew(incoming: incoming, local: local)
        XCTAssertTrue(SyncedFiles.needsConfirmation("/x/new.command"))
        XCTAssertFalse(SyncedFiles.needsConfirmation("/x/mine.sh"))
        XCTAssertFalse(SyncedFiles.needsConfirmation("/x/doc.txt"))
        SyncedFiles.trust("/x/new.command")
        XCTAssertFalse(SyncedFiles.needsConfirmation("/x/new.command"))
        // A trailing slash is the same file: search hands over URL.path, which drops it.
        SyncedFiles.markNew(incoming: [.file(path: "/x/b.pkg/", label: nil)], local: [])
        XCTAssertTrue(SyncedFiles.needsConfirmation("/x/b.pkg"))
    }

    func testSyncedSymlinkIsJudgedByItsTarget() throws {
        let defaults = UserDefaults(suiteName: "SyncedFilesSymlinkTests")!
        defaults.removePersistentDomain(forName: "SyncedFilesSymlinkTests")
        SyncedFiles.defaults = defaults
        defer { SyncedFiles.defaults = .standard; defaults.removePersistentDomain(forName: "SyncedFilesSymlinkTests") }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("symlink-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let target = dir.appendingPathComponent("x.terminal")
        try "x".write(to: target, atomically: true, encoding: .utf8)   // no exec bit
        let link = dir.appendingPathComponent("notes.txt")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        SyncedFiles.markNew(incoming: [.file(path: link.path, label: nil)], local: [])
        XCTAssertTrue(SyncedFiles.needsConfirmation(link.path))
    }
}
