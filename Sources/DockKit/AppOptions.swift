import AppKit

/// Another app's login item. macOS has no public API for other apps' login items, so this goes
/// through System Events, as the macOS Dock's "Open at Login" effectively does. It asks for
/// Automation permission the first time.
public enum LoginItems {
    /// Login-item paths as last read; refreshed in the background each time a menu opens.
    public private(set) static var cached: Set<String> = []

    private static var refreshing = false   // main thread only
    private static var generation = 0       // bumped by set(); main thread only

    /// Call on the main thread. Skipped while one is in flight, so a hung System Events can't pile up osascripts.
    public static func refresh() {
        guard !refreshing else { return }
        refreshing = true
        let started = generation
        DispatchQueue.global(qos: .utility).async {
            let script = """
            tell application "System Events" to set ps to path of every login item
            set AppleScript's text item delimiters to linefeed
            return ps as text
            """
            let out = osascript(script, timeout: 60)   // may wait on the first Automation prompt
            DispatchQueue.main.async {
                refreshing = false
                // A set() happened meanwhile and its own refresh was skipped: read again (runs again only after another set()).
                if started != generation { return refresh() }
                guard let out else { return }
                cached = Set(out.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
                    .map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 })
            }
        }
    }

    public static func set(_ path: String, on: Bool) {
        generation += 1
        if on { cached.insert(path) } else { cached.remove(path) }
        let p = quoted(path)
        let script = on
            ? "tell application \"System Events\" to make login item at end with properties {path:\(p), hidden:false}"
            : "tell application \"System Events\" to delete (every login item whose path is \(p))"
        // 60 s: the first run waits on the Automation consent prompt, which the user may take a while to answer.
        DispatchQueue.global(qos: .userInitiated).async {
            _ = osascript(script, timeout: 60)
            DispatchQueue.main.async { generation += 1; refresh() }   // a read started before the write landed re-runs
        }
    }

    /// An AppleScript string literal.
    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func osascript(_ script: String, timeout: Double = 5) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // An unanswered Automation prompt or a hung System Events must not hold this thread forever.
        let kill = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        kill.cancel()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

/// App Exposé for one app ("Show All Windows"), through the Dock's private notification call.
public enum AppExpose {
    private typealias SendFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    private static let send: SendFn? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification")
        .map { unsafeBitCast($0, to: SendFn.self) }

    public static var isAvailable: Bool { send != nil }

    /// Bring `app` forward, then show its windows the way the macOS Dock's menu item does.
    public static func show(_ app: NSRunningApplication) {
        guard let send else { return }
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { send("com.apple.expose.front.awake" as CFString, nil) }
    }
}

extension DockContentView {
    /// The macOS Dock's "Options" submenu: Open at Login, Show in Finder lives above it.
    func addOptions(to menu: NSMenu, appPath: String) {
        // Recent documents first, as the macOS Dock lists them.
        let recents = RecentDocuments.list(appPath: appPath)
        for (i, url) in recents.enumerated() {
            let item = NSMenuItem(title: FileManager.default.displayName(atPath: url.path),
                                  action: #selector(ctxOpenRecent(_:)), keyEquivalent: "")
            item.representedObject = [url, URL(fileURLWithPath: appPath)]
            item.image = NSWorkspace.shared.icon(forFile: url.path)
            item.image?.size = NSSize(width: 16, height: 16)
            item.target = self
            menu.insertItem(item, at: i)
        }
        if !recents.isEmpty { menu.insertItem(.separator(), at: recents.count) }
        let options = NSMenu()
        let login = options.addItem(withTitle: "Open at Login", action: #selector(ctxToggleLogin(_:)), keyEquivalent: "")
        login.representedObject = appPath
        login.state = LoginItems.cached.contains(appPath) ? .on : .off
        login.target = self
        menu.addItem(withTitle: "Options", action: nil, keyEquivalent: "").submenu = options
        LoginItems.refresh()

        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == appPath }) else { return }
        let snap = NSMenu()
        snap.autoenablesItems = false
        let trusted = AXIsProcessTrusted()
        for (i, target) in WindowSnap.Target.allCases.enumerated() {
            if target == .nextDisplay {
                guard NSScreen.screens.count > 1 else { continue }
                snap.addItem(.separator())
            }
            let item = snap.addItem(withTitle: target.title, action: #selector(ctxSnapWindow(_:)), keyEquivalent: "")
            item.tag = i
            item.representedObject = app
            item.target = self
            item.isEnabled = trusted
        }
        menu.addItem(withTitle: "Move & Resize Window", action: nil, keyEquivalent: "").submenu = snap
        addStashItem(to: menu, app: app)
    }

    @objc func ctxToggleLogin(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        LoginItems.set(path, on: sender.state != .on)
    }

    @objc func ctxOpenRecent(_ sender: NSMenuItem) {
        guard let urls = sender.representedObject as? [URL], urls.count == 2 else { return }
        NSWorkspace.shared.open([urls[0]], withApplicationAt: urls[1], configuration: NSWorkspace.OpenConfiguration())
    }

    @objc func ctxShowAllWindows(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        AppExpose.show(app)
    }

    @objc func ctxSnapWindow(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication,
              WindowSnap.Target.allCases.indices.contains(sender.tag) else { return }
        WindowSnap.apply(WindowSnap.Target.allCases[sender.tag], to: app)
    }
}

/// Drives the macOS Dock lets you eject: drop one on the Trash, or pick it from the Trash's menu.
public enum Volumes {
    public typealias Volume = (url: URL, name: String, icon: NSImage)
    private static var cached: [Volume] = []   // main thread only
    private static var observers: [NSObjectProtocol] = []
    private static let queue = DispatchQueue(label: "dockman.volumes", qos: .utility)   // serial: results land in order

    /// Mounted volumes that can be ejected or are removable, as last scanned. Call on the main thread;
    /// the first call starts watching mounts and returns [] until the first scan lands.
    public static func ejectable() -> [Volume] {
        if observers.isEmpty {
            let nc = NSWorkspace.shared.notificationCenter
            observers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                         NSWorkspace.didRenameVolumeNotification].map {
                nc.addObserver(forName: $0, object: nil, queue: .main) { _ in refresh() }
            }
            refresh()
        }
        return cached
    }

    /// Rescan off the main thread: a stalled network mount can block volume reads for seconds.
    private static func refresh() {
        queue.async {
            let list = scan()
            DispatchQueue.main.async { cached = list }
        }
    }

    /// Mounted volumes that can be ejected or are removable, root volume excluded. Blocking.
    /// Name and icon are read here too: on a stalled mount they block as long as the scan does.
    static func scan() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsRootFileSystemKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [])
            .filter { url in
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsRootFileSystem != true else { return false }
                return v.volumeIsEjectable == true || v.volumeIsRemovable == true
            }
            .map { url in
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 16, height: 16)
                return (url, FileManager.default.displayName(atPath: url.path), icon)
            }
    }

    /// True for the top folder of a mounted volume (other than the startup disk).
    public static func isVolumeRoot(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isVolumeKey, .volumeIsRootFileSystemKey])
        return v?.isVolume == true && v?.volumeIsRootFileSystem != true
    }

    public static func eject(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }
            catch { DispatchQueue.main.async { NSAlert(error: error).runModal() } }
        }
    }
}

extension DockContentView {
    /// The Trash's "Eject" submenu, one entry per ejectable drive.
    func addEjectMenu(to menu: NSMenu) {
        let volumes = Volumes.ejectable()
        guard !volumes.isEmpty else { return }
        let sub = NSMenu()
        for v in volumes {   // cached name and icon only: reading them here could stall on a hung mount
            let item = sub.addItem(withTitle: v.name, action: #selector(ctxEject(_:)), keyEquivalent: "")
            item.representedObject = v.url
            item.image = v.icon
            item.target = self
        }
        menu.addItem(withTitle: "Eject", action: nil, keyEquivalent: "").submenu = sub
    }

    @objc func ctxEject(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        Volumes.eject(url)
    }
}
