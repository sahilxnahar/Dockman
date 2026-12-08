import XCTest
import CoreGraphics
@testable import ConfigKit

final class WindowLayoutsTests: XCTestCase {
    private let a = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let b = CGRect(x: 1440, y: -200, width: 2560, height: 1440)

    func testFingerprintIgnoresOrderButNotPlacement() {
        let one = WindowLayouts.fingerprint([("A", a), ("B", b)])
        XCTAssertEqual(one, WindowLayouts.fingerprint([("B", b), ("A", a)]))
        XCTAssertNotEqual(one, WindowLayouts.fingerprint([("A", a), ("B", b.offsetBy(dx: 0, dy: 100))]))
        XCTAssertNotEqual(one, WindowLayouts.fingerprint([("A", a)]))
    }

    private func e(_ bundle: String, _ title: String, _ index: Int, id: UInt32? = nil,
                   _ frame: CGRect = .zero, seen: Date = Date()) -> WindowLayouts.Entry {
        WindowLayouts.Entry(bundleID: bundle, title: title, index: index, windowID: id, frame: frame, lastSeen: seen)
    }

    func testStaleGenerationOrArrangementIsDropped() {
        let gen = LayoutGeneration()
        let started = gen.current
        XCTAssertTrue(gen.accepts(started, fingerprint: "A", now: "A"))
        XCTAssertFalse(gen.accepts(started, fingerprint: "A", now: "B"))   // displays changed under the read
        gen.bump()
        XCTAssertFalse(gen.accepts(started, fingerprint: "A", now: "A"))   // changed and changed back
    }

    func testMatchPrefersWindowIDThenTitleThenIndex() {
        let saved = [e("x", "Doc", 0, id: 7), e("x", "Doc", 1, id: 8), e("x", "Notes", 2), e("x", "Old", 3), e("y", "Doc", 0)]
        // Same-titled windows swapped order: ids keep them apart.
        XCTAssertEqual(WindowLayouts.match([e("x", "Doc", 0, id: 8), e("x", "Doc", 1, id: 7)], to: saved), [1, 0])
        // Relaunched app (new ids): title, then nearest index among same titles.
        XCTAssertEqual(WindowLayouts.match([e("x", "Doc", 1, id: 99), e("x", "Notes", 0, id: 98)], to: saved), [1, 2])
        // Title changed: falls back to app + index; other apps never match.
        XCTAssertEqual(WindowLayouts.match([e("x", "Renamed", 3), e("z", "Doc", 0)], to: saved), [3, nil])
        // An entry is used once.
        XCTAssertEqual(WindowLayouts.match([e("y", "Doc", 0), e("y", "Doc", 0)], to: saved), [4, nil])
    }

    func testSaveMergesKeepsUnreadWindowsAndAgesOut() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var store = WindowLayouts()
        store.save([e("x", "Doc", 0, id: 1, a), e("hung", "Win", 0, a)], for: "fp", now: t0)
        // Next read: the hung app gave nothing, x's window moved.
        store.save([e("x", "Doc", 0, id: 1, b)], for: "fp", now: t0 + 60)
        var entries = store.entries(for: "fp") ?? []
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first { $0.bundleID == "x" }?.frame, b)
        XCTAssertEqual(entries.first { $0.bundleID == "hung" }?.frame, a)
        // A week later the unseen window is gone.
        store.save([e("x", "Doc", 0, id: 1, b)], for: "fp", now: t0 + WindowLayouts.maxAge + 120)
        entries = store.entries(for: "fp") ?? []
        XCTAssertEqual(entries.map(\.bundleID), ["x"])
    }

    func testSaveCapsEntriesDroppingLeastRecentlySeen() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var store = WindowLayouts()
        for i in 0..<WindowLayouts.entryCap {
            store.save([e("app\(i)", "", 0)], for: "fp", now: t0 + Double(i))
        }
        store.save([e("new", "", 0)], for: "fp", now: t0 + 10_000)
        let bundles = Set((store.entries(for: "fp") ?? []).map(\.bundleID))
        XCTAssertEqual(bundles.count, WindowLayouts.entryCap)
        XCTAssertFalse(bundles.contains("app0"))
        XCTAssertTrue(bundles.contains("new") && bundles.contains("app1"))
    }

    func testSaveCapsLayoutsAndMovesToFront() {
        var store = WindowLayouts()
        for i in 0..<7 { store.save([e("k", "", 0, a)], for: "fp\(i)") }
        XCTAssertEqual(store.layouts.count, WindowLayouts.cap)
        XCTAssertEqual(store.layouts.first?.fingerprint, "fp6")
        XCTAssertNil(store.entries(for: "fp0"))
        store.save([e("k", "", 0, b)], for: "fp3")
        XCTAssertEqual(store.layouts.count, WindowLayouts.cap)
        XCTAssertEqual(store.layouts.first?.fingerprint, "fp3")
        XCTAssertEqual(store.entries(for: "fp3")?.map(\.frame), [b])
    }

    func testRestorePlanSkipsMovedClosedAndInPlaceWindows() {
        let saved = CGRect(x: 1600, y: 100, width: 800, height: 600)
        let piled = CGRect(x: 100, y: 100, width: 800, height: 600)
        let plan = WindowLayouts.restorePlan(
            saved: [e("piled", "", 0, saved), e("moved", "", 0, saved), e("home", "", 0, saved), e("closed", "", 0, saved)],
            atChange: [e("piled", "", 0, piled), e("moved", "", 0, piled), e("home", "", 0, saved), e("new", "", 0, piled)],
            now: [e("piled", "", 0, piled.offsetBy(dx: 1, dy: 0)), e("moved", "", 0, piled.offsetBy(dx: 300, dy: 0)),
                  e("home", "", 0, saved), e("new", "", 0, piled)])
        XCTAssertEqual(plan, [0: saved])
    }

    func testRoundTripsThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("layouts.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var store = WindowLayouts()
        store.save([e("k", "T", 0, id: 3, a)], for: "fp", now: Date(timeIntervalSince1970: 5000))
        store.write(to: url)
        XCTAssertEqual(WindowLayouts.load(from: url), store)
    }

    func testReadsOldFormatWithoutLastSeen() throws {
        let json = #"{"layouts":[{"fingerprint":"fp","frames":{"x|A|B|1":[[1,2],[3,4]]}}]}"#
        let store = try JSONDecoder().decode(WindowLayouts.self, from: Data(json.utf8))
        let entry = try XCTUnwrap(store.entries(for: "fp")?.first)
        XCTAssertEqual([entry.bundleID, entry.title], ["x", "A|B"])
        XCTAssertEqual(entry.index, 1)
        XCTAssertNil(entry.windowID)
        XCTAssertEqual(entry.frame, CGRect(x: 1, y: 2, width: 3, height: 4))
        XCTAssertLessThan(Date().timeIntervalSince(entry.lastSeen), 60)
    }

    func testPrefsDefaultOffAndLenient() throws {
        XCTAssertFalse(WorkspacePrefs().restoreLayouts)
        let decoded = try JSONDecoder().decode(WorkspacePrefs.self, from: Data(#"{"restoreLayouts":"x"}"#.utf8))
        XCTAssertFalse(decoded.restoreLayouts)
    }
}
