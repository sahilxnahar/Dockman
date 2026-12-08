import AppKit
import ConfigKit
import DockKit

/// Hides/restores the built-in macOS Dock via its documented `autohide` preference
/// (docs/05 R-17). The user's own settings are saved so restore is exact; quit, the quit
/// signal, the menu's "Bring Back the macOS Dock" and a launch-time check all restore it.
enum SystemDock {
    /// The system Dock's current autohide setting.
    static var autohide: Bool {
        UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false
    }

    /// The macOS Dock's side, icon size and magnification, so a mirror Dock can match it.
    static var layout: (edge: Appearance.Edge, iconSize: Double, magnification: Bool, magnificationScale: Double) {
        let d = UserDefaults(suiteName: "com.apple.dock")
        let edge: Appearance.Edge
        switch d?.string(forKey: "orientation") {
        case "left": edge = .left
        case "right": edge = .right
        default: edge = .bottom
        }
        // While hidden the Dock is shrunk, so read the size it had before.
        let live = looksHiddenByDockman ? saved : nil   // saved settings outlive a crash restore
        let tile = live?.tilesize ?? (looksHiddenByDockman ? recovered(priorAutohide: false).tilesize : nil)
            ?? (d?.object(forKey: "tilesize") as? Double) ?? 48
        let large = d?.object(forKey: "largesize") as? Double
        let magnify = live?.magnification ?? (looksHiddenByDockman ? recovered(priorAutohide: false).magnification : nil)
            ?? d?.bool(forKey: "magnification") ?? false
        let size = MacDockPrefs.size(tile: tile, large: large, magnification: magnify)
        return (edge, size.iconSize, size.magnifies, size.scale)
    }

    /// Hide the Dock: see `MacDockPrefs.hideArgs`. The user's own settings are saved the
    /// first time only, so hiding again (every launch in Replace mode) never saves our shrink.
    static func hide(priorAutohide: Bool) {
        flush()
        // Saved settings without the hide marker are left over from a crash the watcher
        // already undid: the Dock shows the user's own settings again, so save those afresh.
        if saved != nil, !looksHiddenByDockman { saved = nil }
        if saved == nil {
            let d = UserDefaults(suiteName: "com.apple.dock")
            if !looksHiddenByDockman {
                saved = MacDockPrefs.Saved(autohide: d?.bool(forKey: "autohide") ?? false,
                                           autohideDelay: d?.object(forKey: "autohide-delay") as? Double,
                                           tilesize: (d?.object(forKey: "tilesize") as? Double) ?? 48,
                                           magnification: d?.bool(forKey: "magnification") ?? false)
            } else {
                // Hidden by an older build that saved nothing: keep the size it never changed.
                saved = recovered(priorAutohide: priorAutohide)
            }
        }
        MacDockPrefs.hideArgs.forEach(defaultsWrite)
        restartDock()
        startCrashWatcher()
        installGuard()
    }

    /// A launchd job that brings the Dock back even after a log-out or restart without Dockman
    /// (the crash watcher dies with the session). It exists only while the Dock is hidden.
    private static var guardPath: String {
        NSHomeDirectory() + "/Library/LaunchAgents/\(MacDockPrefs.guardLabel).plist"
    }
    private static func installGuard() {
        guard let saved else { return }
        let plist = MacDockPrefs.guardPlist(restore: MacDockPrefs.restoreArgs(saved), plistPath: guardPath)
        let url = URL(fileURLWithPath: guardPath)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (plist as NSDictionary).write(to: url, atomically: true) else { return }
        let domain = "gui/\(getuid())"
        run("/bin/launchctl", ["bootout", "\(domain)/\(MacDockPrefs.guardLabel)"])   // reload with today's settings
        run("/bin/launchctl", ["bootstrap", domain, guardPath])
    }
    private static func removeGuard() {
        run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(MacDockPrefs.guardLabel)"])
        try? FileManager.default.removeItem(atPath: guardPath)
    }

    /// One watcher per hide: if Dockman dies without restoring, it puts the Dock back.
    /// Restoring stops it, so hiding again starts one with the settings saved then.
    private static var watcher: Process?
    private static func startCrashWatcher() {
        guard watcher?.isRunning != true, let saved else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", MacDockPrefs.watcherScript(pid: getpid(), restore: MacDockPrefs.restoreArgs(saved))]
        try? process.run()   // not waited on: it outlives Dockman by design
        watcher = process
    }

    /// Put the Dock back exactly as it was. `priorAutohide` is only a fallback for Docks
    /// hidden by older builds, which saved nothing but that.
    static func restore(priorAutohide: Bool) {
        flush()
        MacDockPrefs.restoreArgs(saved ?? recovered(priorAutohide: priorAutohide)).forEach(defaultsWrite)
        saved = nil
        watcher?.terminate()
        watcher = nil
        removeGuard()
        UserDefaults.standard.removeObject(forKey: priorSizeKey)
        UserDefaults.standard.removeObject(forKey: priorMagnifyKey)
        restartDock()
    }

    private static func recovered(priorAutohide: Bool) -> MacDockPrefs.Saved {
        let d = UserDefaults(suiteName: "com.apple.dock")
        return MacDockPrefs.recovered(liveTile: d?.object(forKey: "tilesize") as? Double,
                                      liveMagnify: d?.bool(forKey: "magnification") ?? false,
                                      legacyTile: legacyPriorSize, legacyMagnify: legacyPriorMagnify,
                                      autohide: priorAutohide)
    }

    /// The Dock still carries Dockman's hide marker (e.g. after a crash or force-quit).
    static var looksHiddenByDockman: Bool {
        flush()
        return (UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "autohide-delay") as? Double) == MacDockPrefs.hiddenDelay
    }

    /// The user's own Dock settings while Dockman has it hidden.
    static var saved: MacDockPrefs.Saved? {
        get {
            UserDefaults.standard.data(forKey: savedKey).flatMap { try? JSONDecoder().decode(MacDockPrefs.Saved.self, from: $0) }
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: savedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: savedKey)
            }
        }
    }

    private static let savedKey = "savedMacDock"
    // Written by the previous build; read once so a Dock it hid still comes back right.
    private static let priorSizeKey = "priorDockTilesize"
    private static let priorMagnifyKey = "priorDockMagnification"
    private static var legacyPriorSize: Double? { UserDefaults.standard.object(forKey: priorSizeKey) as? Double }
    private static var legacyPriorMagnify: Bool? { UserDefaults.standard.object(forKey: priorMagnifyKey) as? Bool }

    private static func defaultsWrite(_ args: [String]) {
        run("/usr/bin/defaults", args)
    }
    private static func restartDock() {
        run("/usr/bin/killall", ["Dock"])
    }
    // One serial queue keeps the writes in order before killall, off the main thread.
    private static let queue = DispatchQueue(label: "SystemDock.defaults")
    private static let flushAtExit: Void = { atexit { SystemDock.flush() } }()   // a restore at quit finishes before exit
    private static func run(_ path: String, _ args: [String]) {
        _ = flushAtExit
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            try? process.run()
            process.waitUntilExit()
        }
    }
    /// Wait for queued writes; only blocks while a hide/restore is still in flight.
    static func flush() { queue.sync {} }
}

/// Reads the macOS Dock's pinned apps/folders so a Dockman dock can mirror them, and
/// watches its preferences file so mirrors update the moment the macOS Dock changes.
final class SystemDockMirror {
    var onChange: (() -> Void)?
    private var source: DispatchSourceFileSystemObject?
    private var stopped = true
    private let plist = NSHomeDirectory() + "/Library/Preferences/com.apple.dock.plist"

    /// The macOS Dock's layout as Dockman items: apps, the running-apps zone, folders, Trash.
    static func items() -> [DockItem] {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        func paths(_ key: String) -> [(path: String, isApp: Bool, style: FolderStyle)] {
            let tiles = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
            return tiles.compactMap { tile in
                guard let data = tile["tile-data"] as? [String: Any],
                      let file = data["file-data"] as? [String: Any],
                      let s = file["_CFURLString"] as? String,
                      let url = URL(string: s) ?? URL(fileURLWithPath: s) as URL? else { return nil }
                let path = url.isFileURL ? url.path : s
                guard FileManager.default.fileExists(atPath: path) else { return nil }
                return (path, (tile["tile-type"] as? String) == "file-tile" && path.hasSuffix(".app"),
                        FolderStyle.macDock(showas: data["showas"] as? Int, arrangement: data["arrangement"] as? Int))
            }
        }
        // The same parser as the write-back, so both agree on which tiles are apps.
        let appTiles = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        var items: [DockItem] = appTiles.compactMap(MacDockPrefs.appPath(ofTile:))
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { .app(bundlePath: $0, label: nil) }
        items.append(.runningAppsZone)
        let others = paths("persistent-others")
        if !others.isEmpty { items.append(.separator) }
        for other in others {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: other.path, isDirectory: &isDir)
            items.append(isDir.boolValue ? .folder(path: other.path, label: nil, style: other.style) : .file(path: other.path, label: nil))
        }
        items.append(.widget(.trash))
        return items
    }

    /// Folders and files the user removed from the synced Dock (see `MacDockPrefs.merge`).
    static var removedPaths: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "mirrorRemovedPaths") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "mirrorRemovedPaths") }
    }

    /// The macOS Dock's pinned apps as Dockman last read or wrote them, to tell outside changes
    /// from Dockman's own (see `MacDockPrefs.externalChanges`). Kept across launches for profiles.
    static var lastKnownApps: [String]? {
        get { UserDefaults.standard.stringArray(forKey: "mirrorKnownApps") }
        set { UserDefaults.standard.set(newValue, forKey: "mirrorKnownApps") }
    }

    /// The macOS Dock's recent apps ("Show suggested and recent apps"; on unless turned off).
    static func recentApps() -> [String] {
        let domain = "com.apple.dock" as CFString
        guard (CFPreferencesCopyAppValue("show-recents" as CFString, domain) as? Bool) ?? true else { return [] }
        let tiles = CFPreferencesCopyAppValue("recent-apps" as CFString, domain) as? [[String: Any]] ?? []
        return tiles.compactMap(MacDockPrefs.appPath(ofTile:)).filter { FileManager.default.fileExists(atPath: $0) }
    }

    static func pinnedApps(_ items: [DockItem]) -> [String] { MacDockPrefs.pinnedApps(items) }

    /// The macOS Dock's folders and files as Dockman last read or wrote them, so a folder taken
    /// off the macOS Dock also leaves the synced Dock (see `MacDockPrefs.merge`).
    static var lastKnownOthers: [String]? {
        get { UserDefaults.standard.stringArray(forKey: "mirrorKnownOthers") }
        set { UserDefaults.standard.set(newValue, forKey: "mirrorKnownOthers") }
    }

    /// Write a mirror Dock's apps, folders and files back to the macOS Dock, so adding,
    /// removing or reordering them on the Dockman Dock survives the next sync. Existing
    /// tiles are reused as they are so the Dock keeps their metadata. Only what Dockman
    /// shows moves; every other tile stays (see `MacDockPrefs.writeBack`).
    static func writeLayout(apps: [String], others: [String]) {
        let domain = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(domain)
        let exists = { (path: String) in FileManager.default.fileExists(atPath: path) }
        // Never write over a list we couldn't read. An empty Dock reads as an empty list, which is fine.
        if let tiles = CFPreferencesCopyAppValue("persistent-apps" as CFString, domain) as? [[String: Any]] {
            let updated = MacDockPrefs.writeBack(tiles: tiles, apps: apps, exists: exists)
            CFPreferencesSetAppValue("persistent-apps" as CFString, updated as CFArray, domain)
        }
        if let tiles = CFPreferencesCopyAppValue("persistent-others" as CFString, domain) as? [[String: Any]] {
            let updated = MacDockPrefs.writeBackOthers(tiles: tiles, paths: others, exists: exists, isDirectory: { path in
                var dir: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
            })
            CFPreferencesSetAppValue("persistent-others" as CFString, updated as CFArray, domain)
        }
        CFPreferencesAppSynchronize(domain)
        // The Dock keeps its layout in memory and would write the old one back; restart it
        // so it loads ours. In Replace mode it is hidden, so nothing visible happens.
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["Dock"]
        try? killall.run()
    }

    func start() {
        stopped = false
        _ = Volumes.ejectable()   // runs once at launch: starts the volume watcher so the first Trash menu already lists drives
        attach(attempt: 0)
    }

    private func attach(attempt: Int) {
        guard source == nil, !stopped else { return }
        let fd = open(plist, O_EVTONLY)
        guard fd >= 0 else {
            // The plist may not be back yet after an atomic replace: retry at 1, 2, 4, 8 and 16 s.
            if attempt < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(1 << attempt)) { [weak self] in self?.attach(attempt: attempt + 1) }
            }
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend],
                                                            queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self else { return }
            // Preferences are saved by atomic replace: re-attach to the new file.
            if let src, src.data.contains(.rename) || src.data.contains(.delete) {
                self.source?.cancel(); self.source = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.attach(attempt: 0) }
            }
            self.onChange?()
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    func stop() { stopped = true; source?.cancel(); source = nil }
}
