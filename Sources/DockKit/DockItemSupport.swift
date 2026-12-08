import AppKit
import ConfigKit

/// A running application as Dockman cares about it (for indicators + the zone).
public struct RunningAppInfo: Equatable {
    public let bundleID: String?
    public let bundlePath: String?
    public let name: String
    public let isActive: Bool
    /// Hidden with ⌘H: drawn dimmed, as the macOS Dock does with `showhidden`.
    public let isHidden: Bool
    public init(bundleID: String?, bundlePath: String?, name: String, isActive: Bool, isHidden: Bool = false) {
        self.isHidden = isHidden
        self.bundleID = bundleID
        self.bundlePath = bundlePath
        self.name = name
        self.isActive = isActive
    }
}

/// Pure list operations on Dock items — unit-tested so the drag/drop and context
/// menu glue can stay thin (docs/03 §8).
public enum DockItemOps {
    public static func reorder(_ items: [DockItem], from: Int, to: Int) -> [DockItem] {
        guard items.indices.contains(from), to >= 0, to <= items.count, from != to else { return items }
        var copy = items
        let moved = copy.remove(at: from)
        let dest = to > from ? to - 1 : to
        copy.insert(moved, at: min(max(dest, 0), copy.count))
        return copy
    }

    public static func insert(_ items: [DockItem], _ newItems: [DockItem], at index: Int) -> [DockItem] {
        var copy = items
        copy.insert(contentsOf: newItems, at: min(max(index, 0), copy.count))
        return copy
    }

    public static func removeAt(_ items: [DockItem], _ index: Int) -> [DockItem] {
        guard items.indices.contains(index) else { return items }
        var copy = items
        copy.remove(at: index)
        return copy
    }

    /// Classify a dropped file URL into the right Dock item kind. `.app` bundles are
    /// apps; other directories become folder stacks; everything else is a file.
    public static func item(forDroppedPath path: String) -> DockItem {
        if path.hasSuffix(".app") {
            return .app(bundlePath: path, label: nil)
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return .folder(path: path, label: nil, style: FolderStyle(view: .automatic))
        }
        return .file(path: path, label: nil)
    }

    // MARK: App folders

    /// Every app the Dock already shows: pinned apps and the apps inside its folders.
    public static func pinnedAppPaths(_ items: [DockItem]) -> Set<String> {
        Set(items.flatMap { item -> [String] in
            switch item {
            case .app(let path, _): return [path]
            case .appGroup(_, let apps): return apps
            default: return []
            }
        })
    }

    /// No apps is nothing, one app is just that app, two or more make a folder.
    public static func group(name: String, apps: [String]) -> DockItem? {
        var seen = Set<String>()
        let unique = apps.filter { seen.insert($0).inserted }
        switch unique.count {
        case 0: return nil
        case 1: return .app(bundlePath: unique[0], label: nil)
        default: return .appGroup(name: name, apps: unique)
        }
    }

    /// The app at `from` dropped onto the app or folder at `onto`: a new folder takes the
    /// target's place, or the app joins the folder. Anything else changes nothing.
    public static func groupApp(_ items: [DockItem], from: Int, onto: Int, name: String = "Apps") -> [DockItem] {
        guard items.indices.contains(from), items.indices.contains(onto), from != onto,
              case .app(let app, _) = items[from] else { return items }
        var copy = items
        switch items[onto] {
        case .app(let target, _) where target != app:
            copy[onto] = .appGroup(name: name, apps: [target, app])
        case .appGroup(let folder, let apps) where !apps.contains(app):
            copy[onto] = .appGroup(name: folder, apps: apps + [app])
        default:
            return items
        }
        copy.remove(at: from)
        return copy
    }

    /// Add apps to the folder at `index`, skipping ones already in it.
    public static func addToGroup(_ items: [DockItem], at index: Int, apps new: [String]) -> [DockItem] {
        guard items.indices.contains(index), case .appGroup(let name, let apps) = items[index],
              let merged = group(name: name, apps: apps + new) else { return items }
        var copy = items
        copy[index] = merged
        return copy
    }

    /// Take `app` out of the folder at `index`; a folder left with one app turns back
    /// into that app in the same place.
    public static func removeFromGroup(_ items: [DockItem], at index: Int, app: String) -> [DockItem] {
        guard items.indices.contains(index), case .appGroup(let name, let apps) = items[index],
              apps.contains(app) else { return items }
        var copy = items
        if let rest = group(name: name, apps: apps.filter { $0 != app }) {
            copy[index] = rest
        } else {
            copy.remove(at: index)
        }
        return copy
    }

    /// Move `app` out of the folder at `index` onto the Dock, just after the folder (which
    /// turns back into its last app when only one is left).
    public static func moveOutOfGroup(_ items: [DockItem], at index: Int, app: String) -> [DockItem] {
        guard items.indices.contains(index), case .appGroup(_, let apps) = items[index], apps.contains(app) else { return items }
        var copy = removeFromGroup(items, at: index, app: app)   // a folder holds 2+ apps, so index survives
        copy.insert(.app(bundlePath: app, label: nil), at: index + 1)
        return copy
    }

    /// Take `apps` out of every folder, so an app dragged from a folder onto the Dock
    /// moves there instead of showing twice.
    /// `index` into `items` after `removingFromGroups`: folders emptied before it no longer count.
    public static func indexAfterRemovingFromGroups(_ items: [DockItem], apps: Set<String>, index: Int) -> Int {
        index - items.prefix(index).filter { item in
            if case .appGroup(_, let list) = item { return list.allSatisfy(apps.contains) } else { return false }
        }.count
    }

    public static func removingFromGroups(_ items: [DockItem], apps: Set<String>) -> [DockItem] {
        items.compactMap { item in
            guard case .appGroup(let name, let list) = item, list.contains(where: apps.contains) else { return item }
            return group(name: name, apps: list.filter { !apps.contains($0) })
        }
    }

    /// Rename the folder at `index`; blank names are ignored and long ones cut to 60 characters.
    public static func renameGroup(_ items: [DockItem], at index: Int, to name: String) -> [DockItem] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, items.indices.contains(index),
              case .appGroup(_, let apps) = items[index] else { return items }
        var copy = items
        copy[index] = .appGroup(name: String(trimmed.prefix(60)), apps: apps)
        return copy
    }

    /// Custom name for the pinned file or folder at `index`: blank goes back to the file's
    /// own name, long ones are cut to 60 characters. Other items are left alone.
    public static func relabel(_ items: [DockItem], at index: Int, to name: String) -> [DockItem] {
        guard items.indices.contains(index) else { return items }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed.isEmpty ? nil : String(trimmed.prefix(60))
        var copy = items
        switch items[index] {
        case .file(let path, _): copy[index] = .file(path: path, label: label)
        case .folder(let path, _, let style): copy[index] = .folder(path: path, label: label, style: style)
        default: return items
        }
        return copy
    }
}

// "Rename…" for pinned files and folders; saved through `onItemsChanged`, so it is undoable.
extension DockContentView {
    func renameMenuItem(for cell: DockItemCell) -> NSMenuItem? {
        guard !locked, let index = cell.modelIndex else { return nil }
        switch cell.item {
        case .file, .folder: break
        default: return nil
        }
        let item = NSMenuItem(title: "Rename…", action: #selector(ctxRenameItem(_:)), keyEquivalent: "")
        item.representedObject = index
        return item
    }

    @objc func ctxRenameItem(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, !locked, items.indices.contains(index),
              let path = items[index].path else { return }
        let alert = NSAlert()
        alert.messageText = "Rename in Dock"
        alert.informativeText = "Shown in the hover label and to VoiceOver. Leave empty to use the file's own name."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        input.stringValue = items[index].label ?? ""
        input.placeholderString = (path as NSString).lastPathComponent
        alert.accessoryView = input
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = input
        NSApp.activate(ignoringOtherApps: true)
        // The Dock may have changed while the dialog was up (sync, undo, profile switch): find the item again.
        guard alert.runModal() == .alertFirstButtonReturn,
              let now = items.firstIndex(where: { $0.path == path }) else { return }
        let new = DockItemOps.relabel(items, at: now, to: input.stringValue)
        if new != items { onItemsChanged?(new) }
    }
}

/// Which running apps the dynamic "running apps" zone should show.
public enum RunningZone {
    /// Running apps not already pinned in the Dock, stable-sorted by name.
    public static func apps(running: [RunningAppInfo], pinnedAppPaths: Set<String>) -> [RunningAppInfo] {
        running
            .filter { info in
                guard let path = info.bundlePath else { return true }
                return !pinnedAppPaths.contains(path)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Folder enumeration for folder stacks.
public enum FolderContents {
    /// What a stack sorts by, read once per entry.
    struct Info {
        let url: URL
        var name: String { url.lastPathComponent }
        let added, modified, created: Date?
        let kind: String
    }

    public static func entries(at path: String, limit: Int = 100, sort: FolderStyle.Sort = .name) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .addedToDirectoryDateKey, .contentModificationDateKey,
                                      .creationDateKey, .localizedTypeDescriptionKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }
        let infos = items.map { url -> Info in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return Info(url: url, added: v?.addedToDirectoryDate, modified: v?.contentModificationDate,
                        created: v?.creationDate, kind: v?.localizedTypeDescription ?? "")
        }
        return sorted(infos, by: sort).prefix(limit).map(\.url)
    }

    /// Like the macOS Dock: dates newest first, name and kind A–Z, ties broken by name.
    static func sorted(_ infos: [Info], by sort: FolderStyle.Sort) -> [Info] {
        func byName(_ a: Info, _ b: Info) -> Bool {
            a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        func newest(_ key: KeyPath<Info, Date?>) -> (Info, Info) -> Bool {
            { a, b in
                let x = a[keyPath: key] ?? .distantPast, y = b[keyPath: key] ?? .distantPast
                return x != y ? x > y : byName(a, b)
            }
        }
        switch sort {
        case .name: return infos.sorted(by: byName)
        case .dateAdded: return infos.sorted(by: newest(\.added))
        case .dateModified: return infos.sorted(by: newest(\.modified))
        case .dateCreated: return infos.sorted(by: newest(\.created))
        case .kind:
            return infos.sorted { a, b in
                let c = a.kind.localizedStandardCompare(b.kind)
                return c != .orderedSame ? c == .orderedAscending : byName(a, b)
            }
        }
    }
}

/// Shrinks icons when the pinned items alone would run off the display, like the macOS Dock.
public enum DockFit {
    /// The largest icon size, at most `iconSize`, at which `items` fit in `maxLength` over `rows` rows.
    /// The running-apps zone isn't counted: it already fills only the room left.
    public static func iconSize(items: [DockItem], iconSize: CGFloat, maxLength: CGFloat, rows: Int,
                                padding: CGFloat, vertical: Bool, minimum: CGFloat = 16) -> CGFloat {
        guard maxLength.isFinite else { return iconSize }
        var cells = 0, fixed: CGFloat = 0, parts = 0
        for item in items {
            switch item {
            case .runningAppsZone: continue
            case .separator: fixed += DockGapCell.separatorLength
            case .spacer(let points): fixed += CGFloat(points)
            default: cells += 1
            }
            parts += 1
        }
        guard cells > 0 else { return iconSize }
        let budget = (maxLength - (padding + 2) * 2) * CGFloat(max(rows, 1))
        let room = budget - fixed - DockContentView.gap * CGFloat(max(parts - 1, 0))
        let fit = room / CGFloat(cells) - (vertical ? DockItemCell.dotZone : 0)
        return max(min(iconSize, fit.rounded(.down)), minimum)
    }

    /// Length the items after the running-apps zone take, gaps included.
    static func tailLength(_ tail: [DockItem], cellLen: CGFloat) -> CGFloat {
        tail.reduce(0) { sum, item in
            let len: CGFloat
            switch item {
            case .separator: len = DockGapCell.separatorLength
            case .spacer(let points): len = CGFloat(points)
            case .runningAppsZone: return sum
            default: len = cellLen
            }
            return sum + DockContentView.gap + len
        }
    }
}
