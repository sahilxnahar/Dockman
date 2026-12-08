import Foundation

/// Runs the user's own scripts when something happens (an app launches, displays change, …).
/// Security: only executable files the user put in ONE folder,
/// ~/Library/Application Support/xyz.waqas.dockman/Scripts/, are ever run. Nothing from
/// config files, links, the dockman:// scheme or synced settings can name a script.
/// Off by default; the switch lives in UserDefaults on this Mac only.
public final class UserScripts {
    public enum Event: String, CaseIterable, Sendable {
        case appLaunched, appQuit, appActivated, displaysChanged, spaceChanged, focusModeChanged, wake, sleep
    }

    /// What a script learns about the event, passed as DOCKMAN_* environment variables.
    public struct Context: Equatable, Sendable {
        public var appName: String?
        public var bundleID: String?
        public var appPath: String?
        public var pid: Int32?
        public var displays: Int?
        public var focusModes: [String]?
        public init(appName: String? = nil, bundleID: String? = nil, appPath: String? = nil, pid: Int32? = nil,
                    displays: Int? = nil, focusModes: [String]? = nil) {
            self.appName = appName; self.bundleID = bundleID; self.appPath = appPath; self.pid = pid
            self.displays = displays; self.focusModes = focusModes
        }
    }

    public static let shared = UserScripts(folder: defaultFolder)
    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("xyz.waqas.dockman/Scripts", isDirectory: true)
    }

    // MARK: Switch (UserDefaults, this Mac only)

    public static let defaultsKey = "userScriptsEnabled"
    /// Posted after `setEnabled`, so the event observers can be installed or removed.
    public static let changed = Notification.Name("xyz.waqas.dockman.userScriptsChanged")
    public static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: defaultsKey) }
    public static func setEnabled(_ on: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: defaultsKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    // MARK: Limits

    public static let maxRunning = 4
    public static let timeout: TimeInterval = 10
    public static let killGrace: TimeInterval = 2
    public static let outputCap = 64 * 1024
    public static let logCap = 512 * 1024
    public static let path = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

    public let folder: URL
    public var logURL: URL { folder.appendingPathComponent("dockman-scripts.log") }
    let gate = Gate(max: UserScripts.maxRunning)
    let timeout: TimeInterval
    let killGrace: TimeInterval
    private let queue = DispatchQueue(label: "xyz.waqas.dockman.userScripts")
    private let logQueue = DispatchQueue(label: "xyz.waqas.dockman.userScripts.log")

    public init(folder: URL, timeout: TimeInterval = UserScripts.timeout, killGrace: TimeInterval = UserScripts.killGrace) {
        self.folder = folder; self.timeout = timeout; self.killGrace = killGrace
    }

    // MARK: Pure parts

    /// The event a file runs for: its name starts with the event's name, followed by the end,
    /// "." , "-" or "_" (`appLaunched.sh`, `appLaunched-notify.py`). Hidden files never match.
    public static func event(forFileName name: String) -> Event? {
        guard !name.hasPrefix(".") else { return nil }
        return Event.allCases.first { e in
            guard name.hasPrefix(e.rawValue) else { return false }
            let rest = name.dropFirst(e.rawValue.count)
            return rest.isEmpty || [".", "-", "_"].contains(rest.first!)
        }
    }

    /// Why a file must not run, or nil when it may: a regular file (a symlink only when it
    /// resolves to one inside `folder`), owned by `uid`, not group/world-writable, owner-executable.
    public static func rejection(of file: URL, in folder: URL, uid: uid_t = getuid()) -> String? {
        var st = stat()
        guard lstat(file.path, &st) == 0 else { return "can't be read" }
        var target = file
        if st.st_mode & S_IFMT == S_IFLNK {
            target = file.resolvingSymlinksInPath()
            let root = folder.resolvingSymlinksInPath().path + "/"
            guard target.path.hasPrefix(root) else { return "is a link to outside the Scripts folder" }
            guard stat(target.path, &st) == 0 else { return "is a broken link" }
        }
        guard st.st_mode & S_IFMT == S_IFREG else { return "isn't a regular file" }
        guard st.st_uid == uid else { return "isn't owned by you" }
        guard st.st_mode & (S_IWGRP | S_IWOTH) == 0 else { return "can be changed by other users (chmod go-w)" }
        guard st.st_mode & S_IXUSR != 0 else { return "isn't executable (chmod u+x)" }
        return nil
    }

    /// The folder itself must be yours and not writable by others, or anyone could drop a script in.
    public static func folderRejection(_ folder: URL, uid: uid_t = getuid()) -> String? {
        var st = stat()
        guard lstat(folder.path, &st) == 0 else { return "doesn't exist" }
        guard st.st_mode & S_IFMT == S_IFDIR else { return "isn't a folder" }
        guard st.st_uid == uid else { return "isn't owned by you" }
        guard st.st_mode & (S_IWGRP | S_IWOTH) == 0 else { return "can be changed by other users" }
        return nil
    }

    /// A minimal environment: nothing of Dockman's own environment leaks to the script.
    public static func environment(for event: Event, _ c: Context, home: String = NSHomeDirectory(),
                                   user: String = NSUserName()) -> [String: String] {
        var env = ["PATH": path, "HOME": home, "USER": user, "DOCKMAN_EVENT": event.rawValue]
        env["DOCKMAN_APP_NAME"] = c.appName
        env["DOCKMAN_APP_BUNDLE_ID"] = c.bundleID
        env["DOCKMAN_APP_PATH"] = c.appPath
        env["DOCKMAN_APP_PID"] = c.pid.map(String.init)
        env["DOCKMAN_DISPLAYS"] = c.displays.map(String.init)
        env["DOCKMAN_FOCUS_MODES"] = c.focusModes.map { $0.joined(separator: ",") }
        return env
    }

    /// Appends to the log; when it would pass `cap`, the old log becomes `<name>.1` (one rotation).
    public static func appendLog(_ text: String, to url: URL, cap: Int = logCap) {
        let data = Data(text.utf8)
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > 0, size + data.count > cap {
            let old = url.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: data); try? handle.close()   // throwing API: a full disk must not crash Dockman
        } else {
            fm.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }

    /// At most `max` scripts at once; a script that finds it full is dropped, not queued.
    final class Gate {
        let max: Int
        private(set) var running = 0
        private let lock = NSLock()
        init(max: Int) { self.max = max }
        func tryAcquire() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard running < max else { return false }
            running += 1; return true
        }
        func release() { lock.lock(); running = Swift.max(0, running - 1); lock.unlock() }
    }

    // MARK: Folder

    public struct Found: Equatable, Sendable {
        public let name: String
        public let event: Event
        /// Why it is skipped, or nil when it runs.
        public let problem: String?
    }

    /// Every file in the folder that names an event, with whether it would run.
    public func scan() -> [Found] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let folderProblem = Self.folderRejection(folder)
        return names.sorted().compactMap { name in
            guard let event = Self.event(forFileName: name) else { return nil }
            let problem = folderProblem.map { "the Scripts folder \($0)" }
                ?? Self.rejection(of: folder.appendingPathComponent(name), in: folder)
            return Found(name: name, event: event, problem: problem)
        }
    }

    /// Creates the folder (private to you) with a README listing events and variables.
    public func ensureFolder() {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let readme = folder.appendingPathComponent("README.txt")
        guard !fm.fileExists(atPath: readme.path) else { return }
        fm.createFile(atPath: readme.path, contents: Data(Self.readme.utf8), attributes: [.posixPermissions: 0o600])
    }

    static let readme = """
    Dockman runs the executable files in this folder when something happens, if
    "Run my scripts on events" is on in Dockman Settings > General.

    A file runs for an event when its name starts with the event's name, then ".", "-",
    "_" or nothing: appLaunched.sh, appLaunched-notify.py, displaysChanged.zsh.

    Events: \(Event.allCases.map(\.rawValue).joined(separator: ", "))

    Environment: PATH, HOME, USER, DOCKMAN_EVENT, and when they apply DOCKMAN_APP_NAME,
    DOCKMAN_APP_BUNDLE_ID, DOCKMAN_APP_PATH, DOCKMAN_APP_PID (app events),
    DOCKMAN_DISPLAYS (number of displays), DOCKMAN_FOCUS_MODES (comma-separated).

    Rules: the file must be yours, executable (chmod u+x), not writable by others
    (chmod go-w), and a link only to a file inside this folder. No arguments, no input.
    A script is stopped after 10 seconds; at most 4 run at once and events beyond that
    are skipped. Output goes to dockman-scripts.log here.
    """

    // MARK: Running

    /// Runs every allowed script for `event`. Never blocks the caller.
    public func fire(_ event: Event, _ context: Context = Context()) {
        queue.async { [self] in
            for found in scan() where found.event == event {
                if let problem = found.problem { log("skip \(found.name): \(problem)"); continue }
                guard gate.tryAcquire() else { log("skip \(found.name) for \(event.rawValue): \(Self.maxRunning) scripts already running"); continue }
                run(folder.appendingPathComponent(found.name), event, context)
            }
        }
    }

    private func run(_ file: URL, _ event: Event, _ context: Context) {
        let p = Process()
        p.executableURL = file
        p.arguments = []
        p.environment = Self.environment(for: event, context)
        p.currentDirectoryURL = folder
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let output = Output()
        let reader = pipe.fileHandleForReading
        let run = RunState()
        let name = file.lastPathComponent
        let started = Date()
        // Logs and frees the slot, exactly once. Only on `queue`.
        let finish = { [self] in
            guard !run.finished else { return }
            run.finished = true
            run.lock.lock(); run.closed = true; reader.readabilityHandler = nil; try? reader.close(); run.lock.unlock()
            gate.release()
            let secs = String(format: "%.1f", Date().timeIntervalSince(started))
            let status = run.exited ? "exit \(p.terminationStatus)" : "killed"
            log("\(name) (\(event.rawValue)) \(status) in \(secs)s\(output.text)")
        }
        // Process makes the script a process-group leader (pgid == pid), so its children share the group.
        var pgid: pid_t = 0
        // Done when the script has exited, its output reached end-of-file and nothing of its group runs on.
        let check = {
            guard run.exited, run.eof, kill(-pgid, 0) != 0 else { return }
            finish()
        }
        reader.readabilityHandler = { [queue] h in
            run.lock.lock()
            let d = run.closed ? Data() : h.availableData
            run.lock.unlock()
            if d.isEmpty { h.readabilityHandler = nil; queue.async { run.eof = true; check() } } else { output.append(d) }
        }
        p.terminationHandler = { [queue] _ in queue.async { run.exited = true; check() } }
        do { try p.run() } catch {
            reader.readabilityHandler = nil
            gate.release()
            log("\(name) couldn't start: \(error.localizedDescription)")
            return
        }
        pgid = p.processIdentifier
        // A child (`sleep 600 &`) can outlive the script and hold the output open: stop the whole group.
        queue.asyncAfter(deadline: .now() + timeout) { [self] in
            guard !run.finished else { return }
            log("\(name) timed out after \(String(format: "%g", timeout))s, stopping")
            kill(-pgid, SIGTERM)
            queue.asyncAfter(deadline: .now() + killGrace) {
                guard !run.finished else { return }
                kill(-pgid, SIGKILL)
                finish()
            }
        }
    }

    /// One run's state. The flags are touched only on `queue`; `lock` keeps a late output
    /// callback from reading the pipe while `finish` closes it.
    private final class RunState {
        var exited = false, eof = false, finished = false, closed = false
        let lock = NSLock()
    }

    /// Captured stdout+stderr, kept to the first `outputCap` bytes (the rest is drained and dropped).
    final class Output {
        private var data = Data()
        private var dropped = false
        private let lock = NSLock()
        func append(_ d: Data) {
            lock.lock(); defer { lock.unlock() }
            let room = UserScripts.outputCap - data.count
            if d.count > room { dropped = true }
            if room > 0 { data.append(d.prefix(room)) }
        }
        var text: String {
            lock.lock(); defer { lock.unlock() }
            guard !data.isEmpty else { return "" }
            let s = String(decoding: data, as: UTF8.self)
            return "\n" + s + (s.hasSuffix("\n") ? "" : "\n") + (dropped ? "[output cut at 64 KB]\n" : "")
        }
    }

    public func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        logQueue.async { [folder, logURL] in
            guard FileManager.default.fileExists(atPath: folder.path) else { return }
            Self.appendLog(line, to: logURL)
        }
    }
}
