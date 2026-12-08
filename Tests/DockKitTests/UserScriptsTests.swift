import XCTest
@testable import DockKit

final class UserScriptsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("us-\(UUID().uuidString)/Scripts")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    @discardableResult
    private func file(_ name: String, _ body: String = "#!/bin/sh\necho hi\n", mode: Int = 0o700, in folder: URL? = nil) -> URL {
        let url = (folder ?? dir).appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: Data(body.utf8))
        chmod(url.path, mode_t(mode))
        return url
    }

    func testFileNameToEvent() {
        XCTAssertEqual(UserScripts.event(forFileName: "appLaunched.sh"), .appLaunched)
        XCTAssertEqual(UserScripts.event(forFileName: "appLaunched-notify.py"), .appLaunched)
        XCTAssertEqual(UserScripts.event(forFileName: "displaysChanged.zsh"), .displaysChanged)
        XCTAssertEqual(UserScripts.event(forFileName: "wake"), .wake)
        XCTAssertEqual(UserScripts.event(forFileName: "sleep_lock"), .sleep)
        XCTAssertNil(UserScripts.event(forFileName: "wakeful.sh"))
        XCTAssertNil(UserScripts.event(forFileName: ".appQuit.sh"))
        XCTAssertNil(UserScripts.event(forFileName: "README.txt"))
        XCTAssertNil(UserScripts.event(forFileName: "dockman-scripts.log"))
        XCTAssertNil(UserScripts.event(forFileName: "AppLaunched.sh"))
    }

    func testSafetyChecks() throws {
        XCTAssertNil(UserScripts.rejection(of: file("ok.sh"), in: dir))
        XCTAssertNotNil(UserScripts.rejection(of: file("noexec.sh", mode: 0o600), in: dir))
        XCTAssertNotNil(UserScripts.rejection(of: file("groupw.sh", mode: 0o720), in: dir))
        XCTAssertNotNil(UserScripts.rejection(of: file("worldw.sh", mode: 0o702), in: dir))
        XCTAssertNotNil(UserScripts.rejection(of: file("other.sh"), in: dir, uid: getuid() + 1))
        XCTAssertNotNil(UserScripts.rejection(of: dir.appendingPathComponent("missing.sh"), in: dir))
        let sub = dir.appendingPathComponent("wake.d")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        XCTAssertNotNil(UserScripts.rejection(of: sub, in: dir), "folders never run")

        // Links: fine inside the folder, refused when they lead outside it.
        let inside = dir.appendingPathComponent("wake.sh")
        try FileManager.default.createSymbolicLink(at: inside, withDestinationURL: dir.appendingPathComponent("ok.sh"))
        XCTAssertNil(UserScripts.rejection(of: inside, in: dir))
        let outsideTarget = file("evil.sh", in: dir.deletingLastPathComponent())
        let outside = dir.appendingPathComponent("sleep.sh")
        try FileManager.default.createSymbolicLink(at: outside, withDestinationURL: outsideTarget)
        XCTAssertNotNil(UserScripts.rejection(of: outside, in: dir))
        let dotdot = dir.appendingPathComponent("appQuit.sh")
        try FileManager.default.createSymbolicLink(atPath: dotdot.path, withDestinationPath: "../evil.sh")
        XCTAssertNotNil(UserScripts.rejection(of: dotdot, in: dir))
    }

    func testFolderMustBePrivate() {
        XCTAssertNil(UserScripts.folderRejection(dir))
        chmod(dir.path, 0o777)
        XCTAssertNotNil(UserScripts.folderRejection(dir))
        file("wake.sh")
        XCTAssertNotNil(UserScripts(folder: dir).scan().first?.problem)
        chmod(dir.path, 0o700)
        XCTAssertNil(UserScripts(folder: dir).scan().first?.problem)
    }

    func testScanListsOnlyEventFiles() {
        file("appLaunched.sh"); file("appQuit-x.sh", mode: 0o600); file("notes.txt")
        let found = UserScripts(folder: dir).scan()
        XCTAssertEqual(found.map(\.name), ["appLaunched.sh", "appQuit-x.sh"])
        XCTAssertNil(found[0].problem)
        XCTAssertNotNil(found[1].problem)
    }

    func testEnvironmentIsMinimal() {
        let env = UserScripts.environment(for: .appLaunched,
                                          .init(appName: "Safari", bundleID: "com.apple.Safari", appPath: "/Applications/Safari.app", pid: 42),
                                          home: "/Users/me", user: "me")
        XCTAssertEqual(env, [
            "PATH": UserScripts.path, "HOME": "/Users/me", "USER": "me", "DOCKMAN_EVENT": "appLaunched",
            "DOCKMAN_APP_NAME": "Safari", "DOCKMAN_APP_BUNDLE_ID": "com.apple.Safari",
            "DOCKMAN_APP_PATH": "/Applications/Safari.app", "DOCKMAN_APP_PID": "42",
        ])
        let d = UserScripts.environment(for: .displaysChanged, .init(displays: 2, focusModes: ["Work", "Sleep"]), home: "/h", user: "u")
        XCTAssertEqual(d["DOCKMAN_DISPLAYS"], "2")
        XCTAssertEqual(d["DOCKMAN_FOCUS_MODES"], "Work,Sleep")
        XCTAssertNil(d["DOCKMAN_APP_NAME"])
    }

    func testLogRotatesOnce() throws {
        let log = dir.appendingPathComponent("dockman-scripts.log")
        UserScripts.appendLog(String(repeating: "a", count: 60), to: log, cap: 100)
        UserScripts.appendLog(String(repeating: "b", count: 30), to: log, cap: 100)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8).count, 90)
        UserScripts.appendLog(String(repeating: "c", count: 30), to: log, cap: 100)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), String(repeating: "c", count: 30))
        XCTAssertEqual(try String(contentsOf: log.appendingPathExtension("1"), encoding: .utf8).count, 90)
        UserScripts.appendLog(String(repeating: "d", count: 80), to: log, cap: 100)
        XCTAssertEqual(try String(contentsOf: log.appendingPathExtension("1"), encoding: .utf8), String(repeating: "c", count: 30))
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path + ".1.1"))
    }

    func testGateCapsConcurrency() {
        let gate = UserScripts.Gate(max: 4)
        XCTAssertEqual((0..<6).filter { _ in gate.tryAcquire() }.count, 4)
        gate.release()
        XCTAssertTrue(gate.tryAcquire())
        XCTAssertFalse(gate.tryAcquire())
        for _ in 0..<10 { gate.release() }
        XCTAssertEqual(gate.running, 0)
    }

    func testOutputIsCapped() {
        let out = UserScripts.Output()
        out.append(Data(repeating: 65, count: UserScripts.outputCap + 10))
        out.append(Data("more".utf8))
        XCTAssertTrue(out.text.contains("[output cut at 64 KB]"))
        XCTAssertLessThan(out.text.utf8.count, UserScripts.outputCap + 100)
    }

    func testRunsScriptWithEnvironmentAndLogsOutput() throws {
        file("appLaunched.sh", "#!/bin/sh\necho \"$DOCKMAN_EVENT $DOCKMAN_APP_NAME $FOO\"\nread x && echo got-stdin\nexit 0\n")
        file("appLaunched-bad.sh", mode: 0o666)
        setenv("FOO", "leaked", 1)
        let scripts = UserScripts(folder: dir)
        scripts.fire(.appLaunched, .init(appName: "Notes"))
        let deadline = Date().addingTimeInterval(5)
        var text = ""
        while Date() < deadline {
            text = (try? String(contentsOf: scripts.logURL, encoding: .utf8)) ?? ""
            if text.contains("exit") { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(text.contains("skip appLaunched-bad.sh"), text)
        XCTAssertTrue(text.contains("appLaunched.sh (appLaunched) exit 0"), text)
        XCTAssertTrue(text.contains("appLaunched Notes \n"), "env is minimal and stdin is closed: \(text)")
        XCTAssertFalse(text.contains("leaked") || text.contains("got-stdin"), text)
        XCTAssertEqual(scripts.gate.running, 0)
    }

    /// A background child keeps the output pipe open; the timeout must stop the whole group,
    /// write the log line once and free the slot, whether the script exits or hangs.
    func testTimeoutStopsBackgroundChildren() throws {
        file("appLaunched-exits.sh", "#!/bin/sh\nsleep 30 &\necho $! > exits.pid\nexit 0\n")
        file("appLaunched-hangs.sh", "#!/bin/sh\ntrap '' TERM\nsleep 30 &\necho $! > hangs.pid\nsleep 30\n")
        let scripts = UserScripts(folder: dir, timeout: 0.5, killGrace: 0.5)
        let start = Date()
        scripts.fire(.appLaunched)
        func lines(_ name: String) -> Int {
            let text = (try? String(contentsOf: scripts.logURL, encoding: .utf8)) ?? ""
            return text.components(separatedBy: "\n").filter { $0.contains("\(name) (appLaunched)") }.count
        }
        while Date().timeIntervalSince(start) < 4, lines("appLaunched-exits.sh") + lines("appLaunched-hangs.sh") < 2 {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3, "done within timeout + grace")
        XCTAssertEqual(scripts.gate.running, 0)
        for name in ["exits", "hangs"] {
            let pid = try XCTUnwrap(Int32(String(contentsOf: dir.appendingPathComponent("\(name).pid"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)))
            let gone = Date().addingTimeInterval(2)
            while kill(pid, 0) == 0, Date() < gone { Thread.sleep(forTimeInterval: 0.05) }
            XCTAssertNotEqual(kill(pid, 0), 0, "\(name): background child stopped")
        }
        Thread.sleep(forTimeInterval: 1.5) // any late second completion would land here
        XCTAssertEqual(lines("appLaunched-exits.sh"), 1)
        XCTAssertEqual(lines("appLaunched-hangs.sh"), 1)
        XCTAssertEqual(scripts.gate.running, 0)
    }
}
