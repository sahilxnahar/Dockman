import XCTest
@testable import DockKit

final class FileActionsTests: XCTestCase {
    func testZipNameSingleAndMultiple() {
        let a = URL(fileURLWithPath: "/tmp/x/Report.pdf"), b = URL(fileURLWithPath: "/tmp/x/b.txt")
        XCTAssertEqual(FileActions.zipURL(for: [a], exists: { _ in false }).path, "/tmp/x/Report.pdf.zip")
        XCTAssertEqual(FileActions.zipURL(for: [a, b], exists: { _ in false }).path, "/tmp/x/Archive.zip")
    }

    func testZipNameCollisions() {
        let taken: Set = ["/tmp/x/Archive.zip", "/tmp/x/Archive 2.zip"]
        let urls = [URL(fileURLWithPath: "/tmp/x/a"), URL(fileURLWithPath: "/tmp/x/b")]
        XCTAssertEqual(FileActions.zipURL(for: urls, exists: taken.contains).path, "/tmp/x/Archive 3.zip")
        let one = FileActions.zipURL(for: [URL(fileURLWithPath: "/tmp/x/Dir")], exists: { $0 == "/tmp/x/Dir.zip" })
        XCTAssertEqual(one.path, "/tmp/x/Dir 2.zip")
    }

    func testShellEscaping() {
        XCTAssertEqual(FileActions.shellEscaped("/usr/local/bin/a-b_c.1"), "/usr/local/bin/a-b_c.1")
        XCTAssertEqual(FileActions.shellEscaped("/a b/c"), "'/a b/c'")
        XCTAssertEqual(FileActions.shellEscaped("/it's \"q\""), "'/it'\\''s \"q\"'")
        XCTAssertEqual(FileActions.shellEscaped("/café/日本 🎉"), "'/café/日本 🎉'")
        XCTAssertEqual(FileActions.shellEscaped("/$HOME;rm"), "'/$HOME;rm'")
    }

    func testPathJoining() {
        let urls = [URL(fileURLWithPath: "/a b"), URL(fileURLWithPath: "/c")]
        XCTAssertEqual(FileActions.pathList(urls), "/a b\n/c")
        XCTAssertEqual(FileActions.terminalList(urls), "'/a b' /c")
    }

    func testDittoRoundTrip() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("fa-test-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a file.txt"), b = dir.appendingPathComponent("b.txt")
        try "hello".write(to: a, atomically: true, encoding: .utf8)
        try "world".write(to: b, atomically: true, encoding: .utf8)
        let folder = dir.appendingPathComponent("Folder")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "hello".write(to: folder.appendingPathComponent("a file.txt"), atomically: true, encoding: .utf8)

        for (urls, expected) in [([a], ["a file.txt"]), ([a, b], ["a file.txt", "b.txt"]), ([folder], ["Folder"])] {
            let zip = FileActions.zipURL(for: urls)
            try FileActions.zip(urls, to: zip)
            let out = dir.appendingPathComponent("out-\(UUID().uuidString)")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", zip.path, out.path]
            try p.run(); p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: out.path).sorted(), expected)
            let root = urls == [folder] ? out.appendingPathComponent("Folder") : out
            XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a file.txt"), encoding: .utf8), "hello")
        }
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("a file.txt.zip").path))
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("Archive.zip").path))
    }
}
