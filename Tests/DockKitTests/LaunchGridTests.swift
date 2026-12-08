import XCTest
@testable import DockKit

final class LaunchGridTests: XCTestCase {
    private typealias M = LaunchGridModel

    private func app(_ name: String) -> M.App { M.App(url: URL(fileURLWithPath: "/\(name).app"), name: name) }

    // MARK: Discovery

    func testDiscoverTopLevelAndOneSubfolderSortedAndDeduped() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LaunchGridTests-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let other = root.appendingPathComponent("Other")
        for dir in ["Zeta.app/Contents", "alpha.app/Contents", "Folder/Beta.app/Contents",
                    "Folder/Deep/Gamma.app/Contents", "Folder/notes", "Other/Delta.app/Contents"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try Data().write(to: root.appendingPathComponent("readme.txt"))
        try Data().write(to: root.appendingPathComponent("Folder/file.txt"))

        // `Other` is listed both as a subfolder of root and as a root itself: Delta appears once.
        let names = M.discover(roots: [root, other, root.appendingPathComponent("missing")]).map(\.name)
        XCTAssertEqual(names, ["alpha", "Beta", "Delta", "Zeta"])   // no Gamma (two levels), no files
    }

    // MARK: Filtering & sorting

    func testSortIsCaseInsensitiveAndNumeric() {
        XCTAssertEqual(M.sorted([app("b"), app("App 10"), app("App 2"), app("A")]).map(\.name),
                       ["A", "App 2", "App 10", "b"])
    }

    func testFilterRanksPrefixThenWordThenAnywhere() {
        let apps = M.sorted([app("Photo Booth"), app("Photos"), app("Adobe Photoshop"), app("Mail"), app("Telephoto")])
        XCTAssertEqual(M.filter(apps, query: "photo").map(\.name),
                       ["Photo Booth", "Photos", "Adobe Photoshop", "Telephoto"])
        XCTAssertEqual(M.filter(apps, query: "  ").count, apps.count)
        XCTAssertEqual(M.filter([app("Café")], query: "cafe").map(\.name), ["Café"])
        XCTAssertTrue(M.filter(apps, query: "xyz").isEmpty)
    }

    // MARK: Paging

    func testLayoutFitsAndCaps() {
        let l = M.Layout(area: CGSize(width: 700, height: 300), cell: CGSize(width: 132, height: 128))
        XCTAssertEqual(l, M.Layout(columns: 5, rows: 2))
        XCTAssertEqual(M.Layout(area: CGSize(width: 5000, height: 5000), cell: CGSize(width: 100, height: 100)),
                       M.Layout(columns: 7, rows: 5))
        XCTAssertEqual(M.Layout(area: CGSize(width: 10, height: 10), cell: CGSize(width: 100, height: 100)),
                       M.Layout(columns: 1, rows: 1))
    }

    func testPageMath() {
        let l = M.Layout(columns: 3, rows: 2)            // 6 per page
        XCTAssertEqual(l.pageCount(0), 1)
        XCTAssertEqual(l.pageCount(6), 1)
        XCTAssertEqual(l.pageCount(7), 2)
        XCTAssertEqual(l.page(of: 6), 1)
        XCTAssertEqual(l.range(page: 1, count: 8), 6..<8)
        XCTAssertEqual(l.range(page: 3, count: 8), 8..<8)
    }

    // MARK: Keyboard movement

    func testMoveWithinPage() {
        let l = M.Layout(columns: 3, rows: 2)
        XCTAssertEqual(M.move(0, .right, count: 14, layout: l), 1)
        XCTAssertEqual(M.move(1, .left, count: 14, layout: l), 0)
        XCTAssertEqual(M.move(1, .down, count: 14, layout: l), 4)
        XCTAssertEqual(M.move(4, .up, count: 14, layout: l), 1)
        XCTAssertEqual(M.move(1, .up, count: 14, layout: l), 1)        // top row stays
        XCTAssertEqual(M.move(4, .down, count: 14, layout: l), 4)      // bottom row stays on the page
        XCTAssertEqual(M.move(0, .left, count: 14, layout: l), 0)      // first item, first page
    }

    func testMoveAcrossPageEdges() {
        let l = M.Layout(columns: 3, rows: 2)            // pages: 0-5, 6-11, 12-13
        XCTAssertEqual(M.move(2, .right, count: 14, layout: l), 6)     // row 0 → next page row 0
        XCTAssertEqual(M.move(5, .right, count: 14, layout: l), 9)     // row 1 → next page row 1
        XCTAssertEqual(M.move(9, .left, count: 14, layout: l), 5)
        XCTAssertEqual(M.move(6, .left, count: 14, layout: l), 2)
        XCTAssertEqual(M.move(11, .right, count: 14, layout: l), 13)   // clamped to the last item
        XCTAssertEqual(M.move(13, .right, count: 14, layout: l), 13)   // last item stays
    }

    func testMoveIntoPartialRow() {
        let l = M.Layout(columns: 3, rows: 2)
        XCTAssertEqual(M.move(2, .down, count: 4, layout: l), 3)       // below is empty → last item
        XCTAssertEqual(M.move(0, .down, count: 3, layout: l), 0)       // no next row
        XCTAssertEqual(M.move(5, .left, count: 0, layout: l), 0)       // empty list
    }
}
