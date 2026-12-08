import XCTest
import ConfigKit
@testable import DockKit

final class P5LinkTests: XCTestCase {
    func testQuickLinkDetection() {
        XCTAssertTrue(QuickLink.isQuickLink(DockAction(kind: .openURL, value: "https://x.com/?q={query}")))
        XCTAssertFalse(QuickLink.isQuickLink(DockAction(kind: .openURL, value: "https://x.com/")))
        XCTAssertFalse(QuickLink.isQuickLink(DockAction(kind: .launchApp, value: "/A{query}.app")))
    }

    func testFillEncodesEveryPlaceholder() {
        let url = QuickLink.fill("https://github.com/search?q={query}&alt={query}", query: " a&b=c/d #e ")
        XCTAssertEqual(url?.absoluteString, "https://github.com/search?q=a%26b%3Dc%2Fd%20%23e&alt=a%26b%3Dc%2Fd%20%23e")
        XCTAssertEqual(QuickLink.fill("https://x.com/{query}", query: "café")?.absoluteString, "https://x.com/caf%C3%A9")
    }

    func testFillRejectsEmptyAndForeignSchemes() {
        XCTAssertNil(QuickLink.fill("https://x.com/?q={query}", query: "   "))
        XCTAssertNil(QuickLink.fill("{query}", query: "file:///etc/passwd"))       // text can't supply a scheme
        XCTAssertNil(QuickLink.fill("{query}:x", query: "file"))
        XCTAssertNil(QuickLink.fill("no scheme {query}", query: "a"))
        XCTAssertEqual(QuickLink.fill("mailto:{query}", query: "a")?.scheme, "mailto")
        XCTAssertEqual(QuickLink.fill("file:///tmp/{query}", query: "a")?.scheme, "file")   // template chose file:
        XCTAssertEqual(QuickLink.fill("myapp://open?q={query}", query: "a")?.scheme, "myapp")
    }

    func testSplitArguments() {
        XCTAssertEqual(AppCopy.splitArguments(""), [])
        XCTAssertEqual(AppCopy.splitArguments("  a   b "), ["a", "b"])
        XCTAssertEqual(AppCopy.splitArguments("--profile-directory=\"Profile 1\""), ["--profile-directory=Profile 1"])
        XCTAssertEqual(AppCopy.splitArguments("'x y' \"\" z"), ["x y", "", "z"])
        XCTAssertEqual(AppCopy.splitArguments("\"it's\""), ["it's"])
    }

    func testCopyActionAndInsertionPosition() {
        let chrome = AppCopy.action(appPath: "/Applications/Google Chrome.app", label: " ",
                                    arguments: "--profile-directory=\"Profile 1\"")
        XCTAssertEqual(chrome.kind, .launchApp)
        XCTAssertEqual(chrome.label, "Google Chrome")
        XCTAssertEqual(chrome.arguments, ["--profile-directory=Profile 1"])
        XCTAssertNil(AppCopy.action(appPath: "/Applications/Terminal.app", label: "T2", arguments: "").arguments)

        let items: [DockItem] = [.app(bundlePath: "/A.app", label: nil), .app(bundlePath: "/B.app", label: nil)]
        let out = AppCopy.inserting(chrome, after: 0, in: items)
        XCTAssertEqual(out, [items[0], .action(chrome), items[1]])
        XCTAssertEqual(AppCopy.inserting(chrome, after: 1, in: items).last, .action(chrome))
    }

    func testActionArgumentsRoundTripAndLegacyDecode() throws {
        let action = DockAction(kind: .launchApp, value: "/A.app", label: "A", arguments: ["-x", "y z"])
        let data = try JSONEncoder().encode(action)
        XCTAssertEqual(try JSONDecoder().decode(DockAction.self, from: data), action)
        let old = #"{"kind":"openURL","value":"https://x.com/?q={query}","label":"X"}"#
        let decoded = try JSONDecoder().decode(DockAction.self, from: Data(old.utf8))
        XCTAssertNil(decoded.arguments)
        XCTAssertEqual(decoded.label, "X")
    }
}
