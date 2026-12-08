import XCTest
import ConfigKit
@testable import DockKit

/// Phase B: behave like the macOS Dock (docs/10 upgrade plan, findings 6 and 12).
final class MacDockBehaviorTests: XCTestCase {

    // MARK: Drags between Docks carry their source Dock

    func testDragTokenParsesTokenAndIndex() {
        let parsed = DockContentView.parseDragToken("6F1C-AB:12")
        XCTAssertEqual(parsed?.token, "6F1C-AB")
        XCTAssertEqual(parsed?.index, 12)
    }

    func testOldIndexOnlyDragsAreRejected() {
        // An index alone could point at the wrong item in another Dock.
        XCTAssertNil(DockContentView.parseDragToken("3"))
        XCTAssertNil(DockContentView.parseDragToken(":3"))
        XCTAssertNil(DockContentView.parseDragToken("token:x"))
    }

    // MARK: Stack sort order

    private func info(_ name: String, added: TimeInterval = 0, modified: TimeInterval = 0,
                      created: TimeInterval = 0, kind: String = "Document") -> FolderContents.Info {
        FolderContents.Info(url: URL(fileURLWithPath: "/x/\(name)"), added: Date(timeIntervalSince1970: added),
                            modified: Date(timeIntervalSince1970: modified),
                            created: Date(timeIntervalSince1970: created), kind: kind)
    }
    private func names(_ infos: [FolderContents.Info]) -> [String] { infos.map(\.name) }

    func testNameSortIsNaturalAndCaseInsensitive() {
        let out = FolderContents.sorted([info("file10"), info("File2"), info("apple")], by: .name)
        XCTAssertEqual(names(out), ["apple", "File2", "file10"])
    }

    func testDateSortsAreNewestFirstWithNameTieBreak() {
        let infos = [info("old", added: 1, modified: 30), info("new", added: 9, modified: 10),
                     info("b-same", added: 5), info("a-same", added: 5)]
        XCTAssertEqual(names(FolderContents.sorted(infos, by: .dateAdded)), ["new", "a-same", "b-same", "old"])
        XCTAssertEqual(names(FolderContents.sorted(infos, by: .dateModified)).first, "old")
    }

    func testKindSortGroupsByKindThenName() {
        let infos = [info("z", kind: "PDF"), info("b", kind: "Folder"), info("a", kind: "PDF")]
        XCTAssertEqual(names(FolderContents.sorted(infos, by: .kind)), ["b", "a", "z"])
    }

    // MARK: Stack view

    func testAutomaticIsAFanWhenShortAndAGridWhenLong() {
        XCTAssertEqual(FolderStackView.resolvedView(.automatic, count: 5), .fan)
        XCTAssertEqual(FolderStackView.resolvedView(.automatic, count: 40), .grid)
        XCTAssertEqual(FolderStackView.resolvedView(.list, count: 5), .list)
    }

    // MARK: Magnification matches the macOS Dock

    func testMagnifiedIconsReachTheMacDocksLargeSize() {
        let s = MacDockPrefs.size(tile: 48, large: 96, magnification: true)
        XCTAssertEqual(s.iconSize, 48)
        XCTAssertTrue(s.magnifies)
        XCTAssertEqual(s.scale, 2, accuracy: 0.001)
    }

    func testNoLargeSizeSetMeansTheDefault128() {
        XCTAssertEqual(MacDockPrefs.size(tile: 64, large: nil, magnification: true).scale, 2, accuracy: 0.001)
    }

    func testLargeSizeNotBiggerThanIconsMeansNoMagnification() {
        // The user's own Dock: tilesize 61, largesize 58.
        XCTAssertFalse(MacDockPrefs.size(tile: 61, large: 58, magnification: true).magnifies)
    }

    func testScaleIsCappedAndSmallIconsAreKept() {
        let s = MacDockPrefs.size(tile: 16, large: 128, magnification: true)
        XCTAssertEqual(s.iconSize, 16)
        XCTAssertEqual(s.scale, 3)
    }

    // MARK: Recent apps

    func testRecentsSkipPinnedAndRunningAndStopAtThree() {
        let recent = ["/A.app", "/B.app", "/C.app", "/D.app", "/E.app", "/F.app"]
        let out = MacDockExtras.recents(recent, pinned: ["/A.app"], running: ["/C.app"])
        XCTAssertEqual(out, ["/B.app", "/D.app", "/E.app"])
    }
}
