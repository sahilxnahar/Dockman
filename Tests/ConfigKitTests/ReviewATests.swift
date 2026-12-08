import XCTest
@testable import ConfigKit

final class ReviewATests: XCTestCase {
    func testMergeKeepsThisMacsOnOff() {
        let id = UUID()
        var remote = Config(docks: [DockModel(id: id, name: "A", items: [], binding: Binding())])
        remote.docks[0].enabled = false
        var local = Config(docks: [DockModel(id: id, name: "A", items: [], binding: Binding())])
        local.global.mode = .addOn
        var mirror = DockModel(name: "Mac Dock", items: [], binding: Binding())
        mirror.mirrorsSystemDock = true
        remote.docks.append(mirror)
        let merged = SettingsSync.merge(remote: remote, into: local)
        XCTAssertTrue(merged.docks[0].enabled)    // known Dock: this Mac's switch wins
        XCTAssertFalse(merged.docks[1].enabled)   // new mirror in Keep mode would duplicate the macOS Dock
        XCTAssertEqual(SettingsSync.hash(remote), SettingsSync.hash(local.with(docks: remote.docks.map { var d = $0; d.enabled.toggle(); return d })))
    }

    func testBadShortcutsDecodeAsOff() throws {
        let json = #"{"search":{"keyCode":-1,"modifiers":0,"key":"X"},"appShortcuts":{"/A.app":{"keyCode":5,"modifiers":-3,"key":"G"}}}"#
        let prefs = try JSONDecoder().decode(ShortcutPrefs.self, from: Data(json.utf8))
        XCTAssertNil(prefs.search)
        XCTAssertTrue(prefs.appShortcuts.isEmpty)
    }

    func testRepeatedModifierTapDecodesTheSameWay() throws {
        let json = #"{"modifierTaps":{"leftCommand":"search","rightCommand":"search"}}"#
        for _ in 0..<5 {
            let prefs = try JSONDecoder().decode(ShortcutPrefs.self, from: Data(json.utf8))
            XCTAssertEqual(prefs.tap(for: .search), .rightCommand)
        }
    }

    func testSpacerWidthIsClamped() throws {
        let dock = DockModel(name: "S", items: [.spacer(points: 1e300), .spacer(points: -5000)], binding: Binding())
        let decoded = try JSONDecoder().decode(DockModel.self, from: JSONEncoder().encode(dock))
        XCTAssertEqual(decoded.items, [DockItem.spacer(points: 400), .spacer(points: 1)])
    }

    func testSaveWritesThroughSymlink() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent("real.json")
        try Data("{}".utf8).write(to: real)
        let store = ConfigStore(directory: dir)
        try FileManager.default.createSymbolicLink(at: store.fileURL, withDestinationURL: real)
        try store.save(Config(docks: [DockModel(name: "D", items: [], binding: Binding())]))
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: store.fileURL.path))
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: Data(contentsOf: real)).docks.first?.name, "D")
    }
}

private extension Config {
    func with(docks: [DockModel]) -> Config { var c = self; c.docks = docks; return c }
}
