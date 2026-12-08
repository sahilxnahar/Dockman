import ConfigKit
import AppKit

/// Parser for the `dockman://` scripting scheme (docs/01 §4.6).
/// Examples:
///   dockman://toggle?dock=Dev
///   dockman://pin?dock=Dev
///   dockman://show?dock=Dev   dockman://hide?dock=Dev
///   dockman://settings   dockman://settings?dock=Dev
///   dockman://open?dock=Dev&item=3   (the third icon, counting from 1)
///   dockman://search
public enum DockmanURL {
    public enum Command: Equatable {
        case toggle(dock: String)
        case pin(dock: String)
        case show(dock: String)
        case hide(dock: String)
        case settings(dock: String?)
        case open(dock: String, item: Int)
        case search

        public var dock: String? {
            switch self {
            case .toggle(let d), .pin(let d), .show(let d), .hide(let d): return d
            case .settings(let d): return d
            case .open(let d, _): return d
            case .search: return nil
            }
        }

        /// Wording for the permission prompt, e.g. "hide".
        public var verb: String {
            switch self {
            case .toggle: return "show or hide"
            case .pin: return "pin to this desktop"
            case .show: return "show"
            case .hide: return "hide"
            case .settings: return "open Settings for"
            case .open(_, let n): return "open item \(n) of"
            case .search: return "open Search"
            }
        }
    }

    /// Whether a link from another app or a web page should ask first: anything that
    /// changes a Dock does; opening Settings changes nothing.
    public static func externalNeedsConfirmation(_ command: Command) -> Bool {
        switch command {
        case .settings, .search: return false
        default: return true
        }
    }

    /// Whether a link from outside Dockman may run at all. In Replace mode the mirror Dock is
    /// the user's only Dock, so an outside link may show it but never hide, toggle or pin it.
    public static func allowsExternal(_ command: Command, targetMirrorsSystemDock: Bool, replaceMode: Bool) -> Bool {
        guard replaceMode, targetMirrorsSystemDock else { return true }
        switch command {
        case .show, .settings, .open, .search: return true
        case .toggle, .pin, .hide: return false
        }
    }

    // Extensions that run code or redirect elsewhere when opened, even without the exec bit.
    static let runnableExtensions: Set<String> = [
        "app", "command", "tool", "sh", "zsh", "bash", "csh", "ksh", "py", "rb", "pl", "php", "js",
        "jar", "scpt", "scptd", "applescript", "workflow", "action", "terminal", "pkg", "mpkg",
        "dmg", "shortcut", "webloc", "inetloc", "fileloc", "url", "prefpane", "saver", "plugin",
    ]

    /// Whether clicking an action item must confirm first (imported Docks can hold any link).
    /// http(s) and dockman:// open freely; a local file asks when it can run code; any other
    /// scheme (ssh:, x-apple.systempreferences:, a custom app scheme…) always asks.
    public static func actionNeedsConfirmation(_ action: DockAction,
                                               isExecutable: (String) -> Bool = isExecutableFile) -> Bool {
        if action.kind == .launchApp {
            // Arguments can make an app run anything (e.g. a browser's launcher flags); an imported
            // Dock must not run them on one click. Copies made or approved on this Mac are trusted.
            return !(action.arguments ?? []).isEmpty && !TrustedLaunches.contains(action)
        }
        guard action.kind == .openURL else { return false }   // .command only runs dockman:// internally
        let value = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value) else { return true }
        switch url.scheme?.lowercased() {
        case "http", "https", "dockman":
            return false
        case "file", nil, "":
            let raw = url.scheme == nil ? value : url.path
            // Resolve "~", "/." tails and symlinks so a disguised path is judged by what it opens.
            let path = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
                .standardizedFileURL.resolvingSymlinksInPath().path
            let ext = (path as NSString).pathExtension.lowercased()
            return runnableExtensions.contains(ext) || isExecutable(path)
        default:
            return true
        }
    }

    /// What the confirmation shows for an action: a launch shows the app and every argument.
    public static func describe(_ action: DockAction) -> String {
        guard action.kind == .launchApp else { return action.value }
        return ([action.value] + (action.arguments ?? [])).joined(separator: " ")
    }

    public static func isExecutableFile(_ path: String) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) else { return false }
        // Packages (apps, workflows…) open as programs even without a known extension.
        if isDir.boolValue { return NSWorkspace.shared.isFilePackage(atPath: expanded) }
        return FileManager.default.isExecutableFile(atPath: expanded)
    }

    public static func parse(_ url: URL) -> Command? {
        guard url.scheme == "dockman",
              let host = url.host?.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let dock = components.queryItems?.first(where: { $0.name == "dock" })?.value
        if host == "settings" { return .settings(dock: dock?.isEmpty == false ? dock : nil) }
        if host == "search" { return .search }
        guard let dock, !dock.isEmpty else { return nil }
        switch host {
        case "toggle": return .toggle(dock: dock)
        case "pin":    return .pin(dock: dock)
        case "show":   return .show(dock: dock)
        case "hide":   return .hide(dock: dock)
        case "open":
            guard let n = components.queryItems?.first(where: { $0.name == "item" })?.value.flatMap(Int.init),
                  (1...99).contains(n) else { return nil }
            return .open(dock: dock, item: n)
        default:       return nil
        }
    }
}
