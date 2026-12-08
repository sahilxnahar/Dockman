import XCTest
import AppKit
import ConfigKit
@testable import DockKit

final class BrowserTabsTests: XCTestCase {
    private func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let d = NSAppleEventDescriptor.list()
        for (i, item) in items.enumerated() { d.insert(item, at: i + 1) }
        return d
    }
    private func s(_ v: String) -> NSAppleEventDescriptor { NSAppleEventDescriptor(string: v) }
    private func n(_ v: Int32) -> NSAppleEventDescriptor { NSAppleEventDescriptor(int32: v) }
    private var missing: NSAppleEventDescriptor { NSAppleEventDescriptor(typeCode: 0x6D73_6E67) }

    /// The shape `{id of windows, name of windows, title of tabs of windows, URL of tabs of windows}` returns.
    private func result(ids: [NSAppleEventDescriptor], names: [String], titles: [[String]], urls: [[NSAppleEventDescriptor]]) -> NSAppleEventDescriptor {
        list([list(ids), list(names.map(s)), list(titles.map { list($0.map(s)) }), list(urls.map(list))])
    }

    func testParseTwoWindows() {
        let d = result(ids: [n(101), n(102)], names: ["Docs", "Mail"],
                       titles: [["Docs", "News"], ["Mail"]],
                       urls: [[s("https://a"), missing], [s("https://m")]])
        let windows = BrowserTabs.parse(d)
        XCTAssertEqual(windows, [
            .init(idLiteral: "101", name: "Docs", tabs: [.init(title: "Docs", url: "https://a"), .init(title: "News", url: "")]),
            .init(idLiteral: "102", name: "Mail", tabs: [.init(title: "Mail", url: "https://m")]),
        ])
    }

    func testParseNoWindowsAndBadShapes() {
        XCTAssertEqual(BrowserTabs.parse(result(ids: [], names: [], titles: [], urls: [])), [])
        XCTAssertNil(BrowserTabs.parse(list([list([])])))
        XCTAssertNil(BrowserTabs.parse(s("nope")))
    }

    func testStringIDIsQuoted() {
        let d = result(ids: [s("A-1\"x")], names: ["T"], titles: [["T"]], urls: [[s("u")]])
        XCTAssertEqual(BrowserTabs.parse(d)?.first?.idLiteral, "\"A-1\\\"x\"")
    }

    func testOutcomeMapsPermissionDenied() {
        guard case .denied = BrowserTabs.outcome(errorCode: -1743, result: .null()) else { return XCTFail() }
        guard case .failed = BrowserTabs.outcome(errorCode: -600, result: .null()) else { return XCTFail() }
        guard case .windows(let w) = BrowserTabs.outcome(errorCode: nil, result: result(ids: [], names: [], titles: [], urls: []))
        else { return XCTFail() }
        XCTAssertTrue(w.isEmpty)
    }

    private func w(_ name: String) -> BrowserTabs.Window { .init(idLiteral: "1", name: name, tabs: []) }

    func testMatchByTitleIgnoringOrder() {
        XCTAssertEqual(BrowserTabs.match(titles: ["B", "A"], windows: [w("A"), w("B")]), [1, 0])
    }

    func testMatchTitleWithSuffix() {
        XCTAssertEqual(BrowserTabs.match(titles: ["Inbox - Work"], windows: [w("Inbox")]), [0])
    }

    func testMatchFallsBackToOrderWhenCountsAgree() {
        XCTAssertEqual(BrowserTabs.match(titles: ["X", "A"], windows: [w("Y"), w("A")]), [0, 1])
    }

    func testMatchOnlyFrontWhenUnsure() {
        XCTAssertEqual(BrowserTabs.match(titles: ["X", "Z", "Q"], windows: [w("Y"), w("W")]), [0, nil, nil])
        XCTAssertEqual(BrowserTabs.match(titles: ["X"], windows: []), [nil])
    }

    func testDuplicateTitlesUseEachWindowOnce() {
        XCTAssertEqual(BrowserTabs.match(titles: ["New Tab", "New Tab"], windows: [w("New Tab"), w("New Tab")]), [0, 1])
    }

    func testDialect() {
        XCTAssertEqual(BrowserTabs.dialect(for: "com.apple.Safari"), .safari)
        XCTAssertEqual(BrowserTabs.dialect(for: "com.google.Chrome"), .chromium)
        XCTAssertEqual(BrowserTabs.dialect(for: "company.thebrowser.Browser"), .chromium)
        XCTAssertNil(BrowserTabs.dialect(for: "org.mozilla.firefox"))
        XCTAssertNil(BrowserTabs.dialect(for: nil))
    }

    func testScripts() {
        XCTAssertTrue(BrowserTabs.listScript(bundleID: "com.apple.Safari", dialect: .safari).contains("name of tabs of windows"))
        XCTAssertTrue(BrowserTabs.listScript(bundleID: "com.brave.Browser", dialect: .chromium).contains("title of tabs of windows"))
        XCTAssertTrue(BrowserTabs.selectScript(bundleID: "com.google.Chrome", dialect: .chromium, windowID: "7", tab: 3)
            .contains("set active tab index of window id 7 to 3"))
        XCTAssertTrue(BrowserTabs.selectScript(bundleID: "com.apple.Safari", dialect: .safari, windowID: "7", tab: 2)
            .contains("set current tab of window id 7 to tab 2 of window id 7"))
        // Both scripts check `running` first, so a browser that quit meanwhile is not relaunched.
        for script in [BrowserTabs.listScript(bundleID: "com.brave.Browser", dialect: .chromium),
                       BrowserTabs.selectScript(bundleID: "com.brave.Browser", dialect: .chromium, windowID: "7", tab: 3)] {
            let guardAt = script.range(of: "if application id \"com.brave.Browser\" is running then")
            let tellAt = script.range(of: "tell application id \"com.brave.Browser\" to")
            XCTAssertNotNil(guardAt)
            XCTAssertTrue(script.contains("end if"))
            if let guardAt, let tellAt { XCTAssertLessThan(guardAt.lowerBound, tellAt.lowerBound) }
        }
    }

    func testPrefsDefaultOffAndRoundTrip() {
        let defaults = UserDefaults(suiteName: "BrowserTabsTests")!
        defaults.removePersistentDomain(forName: "BrowserTabsTests")
        XCTAssertFalse(BrowserTabPrefs.load(from: defaults).enabled)
        BrowserTabPrefs(enabled: true).save(to: defaults)
        XCTAssertTrue(BrowserTabPrefs.load(from: defaults).enabled)
    }
}
