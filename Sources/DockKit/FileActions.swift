import AppKit

/// The File Actions tile: drop files on it for Share, Compress, Copy Path, Open With, Reveal, Trash.
public enum FileActions {
    private static var sharePicker: NSSharingServicePicker?

    /// A click with nothing dropped: say what the tile is for.
    public static func clicked(from view: NSView) {
        let menu = NSMenu()
        let hint = NSMenuItem(title: "Drop files here for Share, Compress, Copy Path…", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    public static func dropped(_ urls: [URL], on view: NSView) {
        guard !urls.isEmpty else { return }
        // Pop up after the drag session has finished, not inside performDragOperation.
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)   // so Share's Mail/AirDrop windows open in front
            menu(for: urls).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    static func menu(for urls: [URL]) -> NSMenu {
        let menu = NSMenu()
        let picker = NSSharingServicePicker(items: urls)
        sharePicker = picker   // keep the picker alive while its menu is open
        menu.addItem(picker.standardShareMenuItem)
        menu.addItem(.separator())
        menu.addItem(ActionItem("Compress", symbol: "doc.zipper") { compress(urls) })
        menu.addItem(ActionItem("Copy Path", symbol: "doc.on.doc") { copy(pathList(urls)) })
        menu.addItem(ActionItem("Copy as Pathname for Terminal", symbol: "terminal") { copy(terminalList(urls)) })
        menu.addItem(.separator())
        let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
        openWith.submenu = openWithMenu(urls)
        menu.addItem(openWith)
        menu.addItem(ActionItem("Reveal in Finder", symbol: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Move to Trash", symbol: "trash") { moveToTrash(urls) })
        return menu
    }

    // MARK: - Actions

    private static func openWithMenu(_ urls: [URL]) -> NSMenu {
        let menu = NSMenu()
        let ws = NSWorkspace.shared
        var apps = ws.urlsForApplications(toOpen: urls[0])
        if let def = ws.urlForApplication(toOpen: urls[0]) { apps = [def] + apps.filter { $0 != def } }
        for app in apps.prefix(12) {
            let item = ActionItem(FileManager.default.displayName(atPath: app.path)) {
                ws.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
            let icon = ws.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if apps.isEmpty {
            let none = NSMenuItem(title: "No Applications", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        return menu
    }

    private static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    private static func moveToTrash(_ urls: [URL]) {
        if urls.count > 5 {
            let alert = NSAlert()
            alert.messageText = "Move \(urls.count) items to the Trash?"
            alert.addButton(withTitle: "Move to Trash")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        DockSound.play(.remove)
        NSWorkspace.shared.recycle(urls) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    private static func compress(_ urls: [URL]) {
        let dest = zipURL(for: urls)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try zip(urls, to: dest) }
            DispatchQueue.main.async {
                switch result {
                case .success: NSWorkspace.shared.activateFileViewerSelecting([dest])
                case .failure(let error):
                    NSSound.beep()
                    let alert = NSAlert()
                    alert.messageText = "Couldn’t compress"
                    alert.informativeText = error.localizedDescription
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            }
        }
    }

    // MARK: - Pure helpers (tested)

    /// Finder-style archive name next to the first item: "Name.zip" / "Archive.zip", then "… 2.zip".
    static func zipURL(for urls: [URL],
                       exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let dir = urls[0].deletingLastPathComponent()
        let base = urls.count == 1 ? urls[0].lastPathComponent : "Archive"
        var n = 1
        while true {
            let url = dir.appendingPathComponent(n == 1 ? "\(base).zip" : "\(base) \(n).zip")
            if !exists(url.path) { return url }
            n += 1
        }
    }

    static func pathList(_ urls: [URL]) -> String { urls.map(\.path).joined(separator: "\n") }

    static func terminalList(_ urls: [URL]) -> String { urls.map { shellEscaped($0.path) }.joined(separator: " ") }

    /// Plain paths stay bare; anything else is single-quoted, with `'` written as `'\''`.
    static func shellEscaped(_ path: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+,:@%")
        if !path.isEmpty, path.unicodeScalars.allSatisfy(safe.contains) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Zips `urls` into `dest` with ditto (blocking; call off the main thread).
    static func zip(_ urls: [URL], to dest: URL) throws {
        let fm = FileManager.default
        var source = urls[0]
        var staging: URL?
        if urls.count > 1 {
            // ditto takes one source: stage clones of the items in a temp folder and zip its contents.
            // On the files' own volume, so copyItem clones instantly instead of filling the boot disk.
            // itemReplacementDirectory is a fresh, unique folder, removed again by the defer below.
            let dir = try (try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                       appropriateFor: urls[0], create: true))
                ?? { let d = fm.temporaryDirectory.appendingPathComponent("dockman-zip-\(UUID().uuidString)")
                     try fm.createDirectory(at: d, withIntermediateDirectories: true); return d }()
            staging = dir
            source = dir
        }
        defer { if let staging { try? fm.removeItem(at: staging) } }
        if let staging {
            var taken = Set<String>()
            for url in urls {
                let name = stagedName(url.lastPathComponent, taken: taken)
                taken.insert(name.lowercased())
                try fm.copyItem(at: url, to: staging.appendingPathComponent(name))
            }
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        // --keepParent keeps a lone folder's name; on a lone file it would embed the file's parent instead.
        let keepParent = staging == nil && (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        p.arguments = ["-c", "-k", "--sequesterRsrc"] + (keepParent ? ["--keepParent"] : []) + [source.path, dest.path]
        let err = Pipe()
        p.standardError = err
        try p.run()
        let message = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            try? fm.removeItem(at: dest)
            throw NSError(domain: "FileActions", code: Int(p.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: message.isEmpty ? "ditto exited with \(p.terminationStatus)" : message,
            ])
        }
    }
}

/// A menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func fire() { handler() }
}

extension FileActions {
    /// Two dropped files with one name ("README.md" from two folders): the second becomes "README 2.md".
    static func stagedName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name.lowercased()) else { return name }
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            if !taken.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }
}
