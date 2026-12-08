import Foundation
import ConfigKit

/// The rules for hiding, restoring and writing back to the macOS Dock, kept free of side
/// effects so they can be tested. The Dockman app runs the commands and the reads/writes.
public enum MacDockPrefs {
    /// How the user's Dock was set up before Dockman hid it, so it comes back exactly.
    public struct Saved: Codable, Equatable, Sendable {
        public var autohide: Bool
        /// nil when the user never set one (it is deleted again on restore).
        public var autohideDelay: Double?
        public var tilesize: Double
        public var magnification: Bool

        public init(autohide: Bool, autohideDelay: Double?, tilesize: Double, magnification: Bool) {
            self.autohide = autohide
            self.autohideDelay = autohideDelay
            self.tilesize = tilesize
            self.magnification = magnification
        }
    }

    /// Dockman's marker: nobody sets a 1000-second reveal delay by hand, so seeing it with
    /// Replace mode off means Dockman died before it could put the Dock back.
    public static let hiddenDelay: Double = 1000

    /// `defaults` arguments that hide the Dock: auto-hide with a reveal delay that never
    /// runs out, and the smallest size so a rare peek stays behind Dockman's Dock.
    public static let hideArgs: [[String]] = [
        ["write", "com.apple.dock", "autohide", "-bool", "true"],
        ["write", "com.apple.dock", "autohide-delay", "-float", String(hiddenDelay)],
        ["write", "com.apple.dock", "tilesize", "-float", String(hiddenTilesize)],
        ["write", "com.apple.dock", "magnification", "-bool", "false"],
    ]

    /// The icon size `hideArgs` shrinks the Dock to; seeing it means Dockman shrank it.
    public static let hiddenTilesize: Double = 16

    /// What to restore when nothing was saved, e.g. a Dock hidden by an older build (which
    /// changed only auto-hide) or one Dockman shrank before it saved anything. The live size
    /// is the user's own unless it is Dockman's shrink; then the older build's note, else 48.
    public static func recovered(liveTile: Double?, liveMagnify: Bool, legacyTile: Double?,
                                 legacyMagnify: Bool?, autohide: Bool) -> Saved {
        let shrunk = liveTile == hiddenTilesize
        return Saved(autohide: autohide, autohideDelay: nil,
                     tilesize: shrunk ? (legacyTile ?? 48) : (liveTile ?? legacyTile ?? 48),
                     magnification: shrunk ? (legacyMagnify ?? false) : liveMagnify)
    }

    /// `defaults` arguments that put the Dock back as it was.
    /// A shell script that waits for Dockman (`pid`) to end, then, if it died without putting the
    /// Dock back (the hide marker is still set and no other Dockman runs), runs `restore`.
    /// A crash or force-quit can't restore anything itself; this brings the Dock back at once.
    public static func watcherScript(pid: Int32, restore: [[String]]) -> String {
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let writes = restore.map { "/usr/bin/defaults " + $0.map(quote).joined(separator: " ") }
        return (["while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 2; done"] + restoreIfOrphaned(writes, onDone: []))
            .joined(separator: "\n")
    }

    /// The steps both safety nets share: stop unless the hide marker is still set and no Dockman
    /// runs, else put the Dock back and run `onDone`.
    private static func restoreIfOrphaned(_ writes: [String], onDone: [String]) -> [String] {
        ["[ \"$(/usr/bin/defaults read com.apple.dock autohide-delay 2>/dev/null)\" = \"\(Int(hiddenDelay))\" ] || { \((onDone + ["exit 0"]).joined(separator: "; ")); }",
         // Any dockman by process name (other path, translocated, extra args) counts, except a --selftest run.
         "for p in $(/usr/bin/pgrep -x dockman); do /bin/ps -o args= -p $p | /usr/bin/grep -q -- --selftest || exit 0; done"]
            + writes + ["/usr/bin/killall Dock"] + onDone
    }

    /// The launchd job that outlives a log-out or restart: while Dockman has the Dock hidden it runs
    /// every 30 s and, once Dockman is gone, puts the Dock back, then deletes and unloads itself.
    public static let guardLabel = "xyz.waqas.dockman.dockguard"
    public static func guardPlist(restore: [[String]], plistPath: String) -> [String: Any] {
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let writes = restore.map { "/usr/bin/defaults " + $0.map(quote).joined(separator: " ") }
        let cleanup = ["/bin/rm -f \(quote(plistPath))", "/bin/launchctl bootout gui/$(/usr/bin/id -u)/\(guardLabel)"]
        return ["Label": guardLabel, "StartInterval": 30, "RunAtLoad": false,
                "ProgramArguments": ["/bin/sh", "-c", restoreIfOrphaned(writes, onDone: cleanup).joined(separator: "\n")]]
    }

    public static func restoreArgs(_ saved: Saved) -> [[String]] {
        var args: [[String]] = [
            ["write", "com.apple.dock", "autohide", "-bool", saved.autohide ? "true" : "false"],
            ["write", "com.apple.dock", "tilesize", "-float", String(saved.tilesize)],
            ["write", "com.apple.dock", "magnification", "-bool", saved.magnification ? "true" : "false"],
        ]
        if let delay = saved.autohideDelay, delay != hiddenDelay {
            args.append(["write", "com.apple.dock", "autohide-delay", "-float", String(delay)])
        } else {
            args.append(["delete", "com.apple.dock", "autohide-delay"])
        }
        return args
    }

    /// Put `new` into the slots of `old` (the elements `isSlot` picks), in order, leaving
    /// every other element exactly where it was. Extra new elements follow the last slot;
    /// if there are fewer, the leftover slots go. Nothing that isn't a slot is ever dropped.
    public static func splice<T>(_ old: [T], isSlot: (T) -> Bool, with new: [T]) -> [T] {
        var out: [T] = []
        var used = 0
        var afterLastSlot: Int?
        for element in old {
            guard isSlot(element) else { out.append(element); continue }
            if used < new.count { out.append(new[used]); afterLastSlot = out.count }
            used += 1
        }
        if used < new.count { out.insert(contentsOf: new[used...], at: afterLastSlot ?? out.count) }
        return out
    }

    /// The macOS Dock's icon size and magnification in Dockman's terms. Magnified icons
    /// reach `largesize` points (128 when never set), so the scale is `large / tile`; when
    /// that isn't bigger than the icons the real Dock doesn't magnify at all.
    public static func size(tile: Double, large: Double?, magnification: Bool)
        -> (iconSize: Double, magnifies: Bool, scale: Double) {
        let icon = min(max(tile, 16), 128)
        let large = min(max(large ?? 128, 16), 128)
        let magnifies = magnification && large > icon
        // Dockman's scale is capped at 3×; at the smallest icons the real Dock can reach 8×.
        return (icon, magnifies, magnifies ? min(large / icon, 3) : 1.5)
    }

    // MARK: - persistent-apps tiles

    /// The app a Dock tile points to, if it is an app file tile.
    public static func appPath(ofTile tile: [String: Any]) -> String? {
        guard (tile["tile-type"] as? String) == "file-tile",
              let data = tile["tile-data"] as? [String: Any],
              let file = data["file-data"] as? [String: Any],
              let s = file["_CFURLString"] as? String else { return nil }
        // Tiles added with `defaults write` often hold a plain path rather than a file:// URL.
        let url = URL(string: s).flatMap { $0.scheme == nil ? nil : $0 } ?? URL(fileURLWithPath: s)
        guard url.isFileURL else { return nil }
        let path = url.standardizedFileURL.path
        return path.hasSuffix(".app") ? path : nil
    }

    /// The new `persistent-apps` value after the synced Dock's apps changed to `apps`.
    /// Only tiles Dockman shows (apps that exist) are rearranged; spacers, apps on an
    /// unplugged drive and anything else stay put. Existing tiles keep their metadata.
    public static func writeBack(tiles: [[String: Any]], apps: [String],
                                 exists: (String) -> Bool) -> [[String: Any]] {
        var byPath: [String: [String: Any]] = [:]
        for tile in tiles { if let path = appPath(ofTile: tile) { byPath[path] = byPath[path] ?? tile } }
        let newTiles: [[String: Any]] = apps.map { app in
            let path = URL(fileURLWithPath: app).standardizedFileURL.path
            if let tile = byPath[path] { return tile }
            let name = (path as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            return ["tile-type": "file-tile",
                    "tile-data": ["file-label": name,
                                  "file-data": ["_CFURLString": URL(fileURLWithPath: path).absoluteString,
                                                "_CFURLStringType": 15]]]
        }
        return splice(tiles, isSlot: { appPath(ofTile: $0).map(exists) ?? false }, with: newTiles)
    }

    // MARK: - persistent-others tiles

    /// The folder or file a `persistent-others` tile points to.
    public static func otherPath(ofTile tile: [String: Any]) -> String? {
        guard let data = tile["tile-data"] as? [String: Any],
              let file = data["file-data"] as? [String: Any],
              let s = file["_CFURLString"] as? String else { return nil }
        let url = URL(string: s).flatMap { $0.scheme == nil ? nil : $0 } ?? URL(fileURLWithPath: s)
        return url.isFileURL ? url.standardizedFileURL.path : nil
    }

    /// The new `persistent-others` value after the synced Dock's folders and files changed to
    /// `paths`, the same way as `writeBack`: tiles Dockman doesn't show (missing folders) stay put.
    public static func writeBackOthers(tiles: [[String: Any]], paths: [String],
                                       exists: (String) -> Bool, isDirectory: (String) -> Bool) -> [[String: Any]] {
        var byPath: [String: [String: Any]] = [:]
        for tile in tiles { if let path = otherPath(ofTile: tile) { byPath[path] = byPath[path] ?? tile } }
        let newTiles: [[String: Any]] = paths.map { raw in
            let path = URL(fileURLWithPath: raw).standardizedFileURL.path
            if let tile = byPath[path] { return tile }
            let dir = isDirectory(path)
            // A new folder opens like the macOS Dock's default: automatic view, sorted by name.
            var data: [String: Any] = ["file-label": (path as NSString).lastPathComponent,
                                       "file-type": dir ? 2 : 32,
                                       "file-data": ["_CFURLString": URL(fileURLWithPath: path).absoluteString,
                                                     "_CFURLStringType": 15]]
            if dir { data["showas"] = 0; data["arrangement"] = 1; data["displayas"] = 1 }
            return ["tile-type": dir ? "directory-tile" : "file-tile", "tile-data": data]
        }
        return splice(tiles, isSlot: { otherPath(ofTile: $0).map(exists) ?? false }, with: newTiles)
    }

    /// The folders and files of a Dock's items, in order (what `persistent-others` holds).
    public static func otherPaths(_ items: [DockItem]) -> [String] {
        var seen = Set<String>()
        return items.compactMap(filePath).filter { seen.insert($0).inserted }
    }

    // MARK: - Synced Dock items

    /// Fold a fresh read of the macOS Dock into a synced Dock without losing what the user
    /// added there: apps follow the macOS Dock, new macOS Dock folders and files are added
    /// before the Trash, and folders, files and widgets added in Dockman stay.
    /// `vanished`: folders and files taken off the macOS Dock since the last sync; they leave too.
    /// `removed`: folders and files the user took off the synced Dock. Folders are not written
    /// back to the macOS Dock, so without this they would reappear at the next sync.
    /// The folder or file path of an item (not apps).
    /// The pinned apps of a Dock's items, in order (what `persistent-apps` holds). App folders
    /// are Dockman-only, so their apps stay in the macOS Dock where the folder sits.
    public static func pinnedApps(_ items: [DockItem]) -> [String] {
        var seen = Set<String>()
        return items.flatMap { item -> [String] in
            switch item {
            case .app(let path, _): return [path]
            case .appGroup(_, let apps): return apps
            default: return []
            }
        }.filter { seen.insert($0).inserted }
    }

    /// Apps pinned and unpinned in the macOS Dock since `known` (what Dockman last read or wrote there).
    public static func externalChanges(known: [String], fresh: [String]) -> (added: [String], removed: Set<String>) {
        let before = Set(known), after = Set(fresh)
        return (fresh.filter { !before.contains($0) }, before.subtracting(after))
    }

    /// A saved synced Dock (undo history, a profile) brought up to date with app changes made
    /// outside Dockman, so restoring it never unpins an app pinned since, or brings back one unpinned.
    public static func applyExternal(_ items: [DockItem], added: [String], removed: Set<String>) -> [DockItem] {
        var out = DockItemOps.removingFromGroups(items, apps: removed)
            .filter { !($0.appPath.map(removed.contains) ?? false) }
        let have = DockItemOps.pinnedAppPaths(out)
        let new = added.filter { !have.contains($0) }.map { DockItem.app(bundlePath: $0, label: nil) }
        let after = out.lastIndex { $0.appPath != nil }.map { $0 + 1 } ?? 0
        out.insert(contentsOf: new, at: after)
        return out
    }

    public static func filePath(_ item: DockItem) -> String? {
        switch item {
        case .folder(let path, _, _), .file(let path, _): return path
        default: return nil
        }
    }

    /// Update the "user removed these" set after an edit: add what left, drop what came back.
    public static func removedPaths(_ removed: Set<String>, old: [DockItem], new: [DockItem]) -> Set<String> {
        let before = Set(old.compactMap(filePath)), after = Set(new.compactMap(filePath))
        return removed.union(before.subtracting(after)).subtracting(after)
    }

    public static func merge(_ current: [DockItem], fresh: [DockItem], removed: Set<String> = [],
                             vanished: Set<String> = []) -> [DockItem] {
        guard !current.isEmpty else { return fresh.filter { filePath($0).map { !removed.contains($0) } ?? true } }
        let current = current.filter { filePath($0).map { !vanished.contains($0) } ?? true }
        func isApp(_ item: DockItem) -> Bool { if case .app = item { return true } else { return false } }
        // An app moved into a Dockman app folder stays there, not back on the bar as well.
        let grouped = Set(current.flatMap { item -> [String] in
            if case .appGroup(_, let apps) = item { return apps } else { return [] }
        })
        var out = splice(current, isSlot: isApp,
                         with: fresh.filter { isApp($0) && !grouped.contains($0.appPath ?? "") })
        let present = Set(out.compactMap(filePath))
        let added = fresh.filter { filePath($0).map { !present.contains($0) && !removed.contains($0) } ?? false }
        let trash = out.firstIndex(of: .widget(.trash)) ?? out.count
        out.insert(contentsOf: added, at: trash)
        return out
    }
}
