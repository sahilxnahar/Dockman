import XCTest
import ConfigKit
@testable import DockKit

final class P5FixTests: XCTestCase {
    override func setUp() { TrustedLaunches.defaults = UserDefaults(suiteName: "P5FixTests")!; TrustedLaunches.defaults.removeObject(forKey: TrustedLaunches.key) }

    func testImportedLaunchWithArgumentsAsksUntilTrusted() {
        let risky = DockAction(kind: .launchApp, value: "/Applications/Google Chrome.app", arguments: ["--gpu-launcher=x"])
        XCTAssertTrue(DockmanURL.actionNeedsConfirmation(risky))
        TrustedLaunches.add(risky)
        XCTAssertFalse(DockmanURL.actionNeedsConfirmation(risky))
        var changed = risky
        changed.arguments = ["--gpu-launcher=y"]
        XCTAssertTrue(DockmanURL.actionNeedsConfirmation(changed), "trust is for the exact arguments")
        XCTAssertFalse(DockmanURL.actionNeedsConfirmation(DockAction(kind: .launchApp, value: "/Applications/Safari.app")))
        XCTAssertEqual(DockmanURL.describe(risky), "/Applications/Google Chrome.app --gpu-launcher=x")
    }

    func testStagedNamesNeverClash() {
        XCTAssertEqual(FileActions.stagedName("README.md", taken: []), "README.md")
        XCTAssertEqual(FileActions.stagedName("README.md", taken: ["readme.md"]), "README 2.md")
        XCTAssertEqual(FileActions.stagedName("Notes", taken: ["notes", "notes 2"]), "Notes 3")
    }
}

final class QuickLinkAddTests: XCTestCase {
    func testOnlyWebLinksWithABlankBecomeQuicklinks() {
        let ok = DockContentView.quickLink(label: " GitHub ", template: "https://github.com/search?q={query}")
        XCTAssertEqual(ok?.label, "GitHub")
        XCTAssertEqual(ok?.kind, .openURL)
        XCTAssertEqual(DockContentView.quickLink(label: "", template: "https://duck.com/?q={query}")?.label, "duck.com")
        XCTAssertNil(DockContentView.quickLink(label: "x", template: "https://github.com/search"))
        XCTAssertNil(DockContentView.quickLink(label: "x", template: "file:///tmp/{query}"))
        XCTAssertNil(DockContentView.quickLink(label: "x", template: "ssh://{query}"))
    }
}
