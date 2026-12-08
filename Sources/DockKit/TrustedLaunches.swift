import Foundation
import ConfigKit

/// App copies with arguments that this Mac made or approved. Kept in UserDefaults, not
/// config.json, so a shared or imported Dock can't mark its own launches as trusted.
public enum TrustedLaunches {
    static var defaults = UserDefaults.standard
    static let key = "trustedLaunches"

    static func fingerprint(_ action: DockAction) -> String {
        ([action.value] + (action.arguments ?? [])).joined(separator: "\u{0}")
    }
    public static func contains(_ action: DockAction) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(fingerprint(action))
    }
    public static func add(_ action: DockAction) {
        var all = defaults.stringArray(forKey: key) ?? []
        guard !all.contains(fingerprint(action)) else { return }
        all.append(fingerprint(action))
        defaults.set(Array(all.suffix(200)), forKey: key)
    }
}

/// Runnable files (scripts, executables) that arrived in a Dock through Settings Sync. Opening one
/// asks once; after Open it is trusted on this Mac. Files added on this Mac are never listed.
public enum SyncedFiles {
    static var defaults = UserDefaults.standard
    static let key = "untrustedSyncedFiles"

    public static func isRunnable(_ path: String) -> Bool {
        // Judge what the path opens, like actionNeedsConfirmation: resolve ~, "/." tails and symlinks.
        let target = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .standardizedFileURL.resolvingSymlinksInPath().path
        let ext = (target as NSString).pathExtension.lowercased()
        guard ext != "app" else { return false }   // apps open like any Dock app
        return DockmanURL.runnableExtensions.contains(ext) || DockmanURL.isExecutableFile(target)
    }

    /// One spelling per path ("x.pkg/" and "x.pkg" alike), the form `URL.path` gives callers such as SearchPanel.
    static func norm(_ p: String) -> String { URL(fileURLWithPath: p).path }

    /// Runnability is checked here, at open time: a synced path may not exist yet when it arrives.
    public static func needsConfirmation(_ path: String, isRunnable: (String) -> Bool = isRunnable) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains { norm($0) == norm(path) } && isRunnable(path)
    }

    /// Lists every file item in `incoming` that `local` did not already have. needsConfirmation checks runnability at open time.
    public static func markNew(incoming: [DockItem], local: [DockItem]) {
        func files(_ items: [DockItem]) -> Set<String> {
            Set(items.compactMap { if case .file(let p, _) = $0 { return norm(p) }; return nil })
        }
        let new = files(incoming).subtracting(files(local))
        guard !new.isEmpty else { return }
        let all = Set(defaults.stringArray(forKey: key) ?? []).union(new)
        defaults.set(Array(all), forKey: key)   // no cap: dropping an entry would silently trust that file
    }

    public static func trust(_ path: String) {
        defaults.set((defaults.stringArray(forKey: key) ?? []).filter { norm($0) != norm(path) }, forKey: key)
    }
}
