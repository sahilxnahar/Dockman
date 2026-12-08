import AppKit
import ConfigKit

/// The look of an app folder's Dock icon.
public enum AppGroupIcon {
    /// A rounded tile with up to four of its apps' icons in a 2×2 grid, like an iOS folder.
    static func tile(apps: [String], size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let inset = rect.insetBy(dx: size * 0.06, dy: size * 0.06)
            let slab = NSBezierPath(roundedRect: inset, xRadius: size * 0.22, yRadius: size * 0.22)
            NSColor.gray.withAlphaComponent(0.35).setFill()
            slab.fill()
            NSColor.white.withAlphaComponent(0.25).setStroke()
            slab.stroke()
            let pad = inset.width * 0.1, gap = inset.width * 0.06
            let mini = (inset.width - pad * 2 - gap) / 2
            for (i, app) in apps.prefix(4).enumerated() {
                let x = inset.minX + pad + CGFloat(i % 2) * (mini + gap)
                let y = inset.minY + pad + CGFloat(i / 2) * (mini + gap)
                NSWorkspace.shared.icon(forFile: app).draw(in: NSRect(x: x, y: y, width: mini, height: mini))
            }
            return true
        }
    }

    /// Several unread counts as one badge: the numeric ones added up. Others ("•", "!")
    /// can't be summed, so they are left out; nil when nothing is left.
    public static func badgeTotal(_ texts: [String]) -> String? {
        let total = texts.compactMap { Int($0) }.reduce(0, +)
        return total > 0 ? String(total) : nil
    }

    static func name(_ app: String) -> String {
        FileManager.default.displayName(atPath: app).replacingOccurrences(of: ".app", with: "")
    }

    /// Running mark if any app in the folder runs, summed badge, and VoiceOver text.
    static func configure(_ cell: DockItemCell, apps: [String], running: Set<String>, prefs: [String: AppPrefs]) {
        cell.isRunning = apps.contains(where: running.contains)
        cell.badgeText = badgeTotal(apps.compactMap { app in
            (prefs[app]?.showBadge ?? true) ? DockBadges.current[URL(fileURLWithPath: app).standardizedFileURL.path] : nil
        })
        cell.setAccessibilityRoleDescription("app folder")
        cell.setAccessibilityHelp("Contains " + apps.map(name).joined(separator: ", "))
    }
}

// App folders on the Dock: the popover, the context menu, and grouping by drag.
extension DockContentView {
    /// How long a dragged app must rest on another app or folder before dropping groups them.
    static let groupHoldDelay: TimeInterval = 0.6
    /// The cell the drag is resting on and since when.
    static var groupHover: (cell: ObjectIdentifier, since: Date)?

    func showAppGroup(apps: [String], from cell: DockItemCell) {
        let stack = FolderStackView(urls: apps.map { URL(fileURLWithPath: $0) }, style: .grid, emptyText: "No apps")
        stack.dragOperations = [.copy, .link]
        stack.onOpen = { [weak self] url in
            self?.folderPopover?.performClose(nil)
            self?.onActivateItem?(.app(bundlePath: url.path, label: nil))
        }
        stack.onDraggedOut = { [weak self] _ in self?.folderPopover?.performClose(nil) }
        stack.setAccessibilityLabel("\(cell.displayName ?? "App folder") apps")
        showPopover(stack, from: cell)
    }

    // MARK: Context menu

    func addGroupSection(to menu: NSMenu, apps: [String], index: Int) {
        menu.addItem(.separator())
        add(menu, "Open All", #selector(ctxOpenAll(_:)), apps)
        // Holding Option turns Quit All into Force Quit All, like the system Dock's Quit.
        let force = NSEvent.modifierFlags.contains(.option)
        add(menu, force ? "Force Quit All" : "Quit All", #selector(ctxQuitAll(_:)), (apps, force))
        add(menu, "Rename Folder…", #selector(ctxRenameGroup(_:)), index)
        menu.addItem(.separator())
        for app in apps {
            let item = add(menu, "Move \(AppGroupIcon.name(app)) Out of Folder", #selector(ctxRemoveFromGroup(_:)), (index, items[index], app))
            item.setAccessibilityHelp("Puts the app back on the Dock, next to this folder")
        }
    }

    /// "Add to App Folder" on a pinned app: existing folders, or a new one with another app.
    func addToFolderMenu(to menu: NSMenu, index: Int) {
        let sub = NSMenu()
        for (i, item) in items.enumerated() {
            if case .appGroup(let name, _) = item { add(sub, name, #selector(ctxGroupWith(_:)), (index, items[index], i, item)) }
        }
        if !sub.items.isEmpty { sub.addItem(.separator()) }
        for (i, item) in items.enumerated() where i != index {
            if case .app(let path, _) = item, path != items[index].appPath {
                add(sub, "New Folder with \(AppGroupIcon.name(path))", #selector(ctxGroupWith(_:)), (index, items[index], i, item))
            }
        }
        guard !sub.items.isEmpty else { return }
        menu.addItem(withTitle: "Add to App Folder", action: nil, keyEquivalent: "").submenu = sub
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ object: Any) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.representedObject = object
        item.target = self
        return item
    }

    @objc func ctxOpenAll(_ sender: NSMenuItem) {
        guard let apps = sender.representedObject as? [String] else { return }
        for app in apps { onActivateItem?(.app(bundlePath: app, label: nil)) }
    }
    @objc func ctxQuitAll(_ sender: NSMenuItem) {
        guard let (apps, force) = sender.representedObject as? ([String], Bool) else { return }
        for app in NSWorkspace.shared.runningApplications where apps.contains(app.bundleURL?.path ?? "") {
            _ = force ? app.forceTerminate() : app.terminate()
        }
    }
    @objc func ctxRenameGroup(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, items.indices.contains(index) else { return }
        let original = items[index]
        let alert = NSAlert()
        alert.messageText = "Rename App Folder"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        input.stringValue = items[index].label ?? ""
        input.setAccessibilityLabel("Folder name")
        alert.accessoryView = input
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = input
        NSApp.activate(ignoringOtherApps: true)
        // The Dock may have changed while the dialog was up: rename the same folder, wherever it is now.
        guard alert.runModal() == .alertFirstButtonReturn, let now = items.firstIndex(of: original) else { return }
        onItemsChanged?(DockItemOps.renameGroup(items, at: now, to: input.stringValue))
    }
    @objc func ctxRemoveFromGroup(_ sender: NSMenuItem) {
        // Re-find the folder: a sync may have reshaped the Dock while the menu was open.
        guard let (was, group, app) = sender.representedObject as? (Int, DockItem, String),
              let index = liveIndex(of: group, was: was) else { return }
        DockSound.play(.drop)
        onItemsChanged?(DockItemOps.moveOutOfGroup(items, at: index, app: app))
    }
    @objc func ctxGroupWith(_ sender: NSMenuItem) {
        guard let (fromWas, fromItem, ontoWas, ontoItem) = sender.representedObject as? (Int, DockItem, Int, DockItem),
              let from = liveIndex(of: fromItem, was: fromWas), let onto = liveIndex(of: ontoItem, was: ontoWas) else { return }
        onItemsChanged?(DockItemOps.groupApp(items, from: from, onto: onto))
    }

    // MARK: Drag to group

    /// The app or folder under `point` that the app being dragged from `from` could join.
    /// Only the middle of the icon counts, so dropping near its edge still reorders.
    private func groupTarget(at point: NSPoint, from: Int) -> DockItemCell? {
        guard items.indices.contains(from), case .app = items[from] else { return nil }
        return allCells.lazy.compactMap { $0 as? DockItemCell }.first { cell in
            guard let i = cell.modelIndex, i != from else { return false }
            switch cell.item {
            case .app, .appGroup:
                let r = cell.convert(cell.bounds, to: self)
                return r.insetBy(dx: r.width * 0.2, dy: r.height * 0.2).contains(point)
            default: return false
            }
        }
    }

    /// True once an internal drag has rested on a groupable icon for the hold delay;
    /// the icon lights up then, so the user sees the drop will group.
    func groupHoldArmed(at point: NSPoint, from: Int) -> Bool {
        guard let cell = groupTarget(at: point, from: from) else { Self.groupHover = nil; return false }
        let id = ObjectIdentifier(cell)
        if Self.groupHover?.cell != id { Self.groupHover = (id, Date()) }
        let armed = Date().timeIntervalSince(Self.groupHover?.since ?? Date()) >= Self.groupHoldDelay
        cell.setDropHighlight(armed)
        return armed
    }

    /// Drop of an internal drag: groups it if the hold armed, otherwise leaves it to reorder.
    func performGroupDrop(at point: NSPoint, from: Int) -> Bool {
        defer { Self.groupHover = nil }
        guard groupHoldArmed(at: point, from: from), let onto = groupTarget(at: point, from: from)?.modelIndex else { return false }
        DockSound.play(.drop)
        onItemsChanged?(DockItemOps.groupApp(items, from: from, onto: onto))
        return true
    }

    /// Files dropped from outside: apps onto a folder join it; otherwise they are inserted,
    /// and an app dragged out of a folder's popover moves out of that folder.
    func itemsAfterDropping(_ urls: [URL], at point: NSPoint, index: Int) -> [DockItem] {
        let apps = urls.map(\.path).filter { $0.hasSuffix(".app") }
        if apps.count == urls.count, let folder = dropTarget(at: point), let i = folder.modelIndex,
           case .appGroup = folder.item {
            return DockItemOps.addToGroup(items, at: i, apps: apps)
        }
        let moved = Set(apps)
        let base = DockItemOps.removingFromGroups(items, apps: moved)
        let at = DockItemOps.indexAfterRemovingFromGroups(items, apps: moved, index: index)
        return DockItemOps.insert(base, urls.map { DockItemOps.item(forDroppedPath: $0.path) }, at: at)
    }
}
