import AppKit

/// A browser's windows and their tabs, read with AppleScript. Everything here except `Loader`
/// is pure so it can be tested with hand-built descriptors, without scripting a real browser.
enum BrowserTabs {
    enum Dialect: Equatable { case safari, chromium }

    struct Tab: Equatable {
        let title: String
        let url: String
    }

    struct Window: Equatable {
        /// The window's `id` as AppleScript source: a bare number, or a quoted string (Arc).
        let idLiteral: String
        /// The window's name, which is its front tab's title, as in the Accessibility title.
        let name: String
        let tabs: [Tab]
    }

    static func dialect(for bundleID: String?) -> Dialect? {
        switch bundleID {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview":
            return .safari
        case "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.brave.Browser",
             "com.microsoft.edgemac", "company.thebrowser.Browser", "org.chromium.Chromium":
            return .chromium
        default:
            return nil
        }
    }

    // MARK: Scripts

    /// Returns `{ids, names, tab titles per window, tab URLs per window}`; parse with `parse`.
    /// shortcut: Safari errors if a non-browser window (Settings) is open, so no tabs show then.
    static func listScript(bundleID: String, dialect: Dialect) -> String {
        let title = dialect == .safari ? "name" : "title"
        return guarded(bundleID, "get {id of windows, name of windows, \(title) of tabs of windows, URL of tabs of windows}")
    }

    /// Brings tab `tab` (1-based) to the front of its window.
    static func selectScript(bundleID: String, dialect: Dialect, windowID: String, tab: Int) -> String {
        let command = dialect == .safari
            ? "set current tab of window id \(windowID) to tab \(tab) of window id \(windowID)"
            : "set active tab index of window id \(windowID) to \(tab)"
        return guarded(bundleID, command)
    }

    /// `command` told to the browser only if it is still running: the script runs later on a queue, and
    /// `tell application` would relaunch a browser that quit meanwhile (`running` never launches it).
    private static func guarded(_ bundleID: String, _ command: String) -> String {
        """
        with timeout of 2 seconds
        if application id "\(bundleID)" is running then
        tell application id "\(bundleID)" to \(command)
        end if
        end timeout
        """
    }

    // MARK: Parsing

    static func parse(_ result: NSAppleEventDescriptor) -> [Window]? {
        let parts = items(result)
        guard result.descriptorType == typeAEList, parts.count == 4 else { return nil }
        let ids = items(parts[0]), names = items(parts[1]), titles = items(parts[2]), urls = items(parts[3])
        return ids.indices.map { i in
            let t = i < titles.count ? items(titles[i]) : []
            let u = i < urls.count ? items(urls[i]) : []
            let tabs = t.indices.map { Tab(title: text(t[$0]), url: $0 < u.count ? text(u[$0]) : "") }
            return Window(idLiteral: literal(ids[i]), name: i < names.count ? text(names[i]) : "", tabs: tabs)
        }
    }

    /// A list's items; anything else counts as a one-item list.
    static func items(_ d: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
        guard d.descriptorType == typeAEList else { return [d] }
        guard d.numberOfItems > 0 else { return [] }
        return (1...d.numberOfItems).compactMap { d.atIndex($0) }
    }

    /// `missing value` ('msng'), which Chrome gives for a loading tab's URL, reads as empty.
    static func text(_ d: NSAppleEventDescriptor) -> String {
        if d.descriptorType == typeType, d.typeCodeValue == 0x6D73_6E67 { return "" }
        return d.stringValue ?? ""
    }

    static func literal(_ d: NSAppleEventDescriptor) -> String {
        let s = text(d)
        if Int(s) != nil { return s }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: Matching

    /// For each preview window title (front to back), the index into `windows` whose tabs it lists.
    /// Titles first; then order, but only when both sides count the same windows; otherwise only the
    /// front window gets the front script window, and the rest show no tabs.
    static func match(titles: [String], windows: [Window]) -> [Int?] {
        var used = Set<Int>()
        var result = [Int?](repeating: nil, count: titles.count)
        for (i, title) in titles.enumerated() {
            // Longest matching name wins (exact beats prefix); ties go to the earlier window.
            let j = windows.indices
                .filter { j in let name = windows[j].name; return !used.contains(j) && !name.isEmpty && title.hasPrefix(name) }
                .max { (windows[$0].name.count, $1) < (windows[$1].name.count, $0) }
            if let j { result[i] = j; used.insert(j) }
        }
        if titles.count == windows.count {
            for i in titles.indices where result[i] == nil && !used.contains(i) { result[i] = i; used.insert(i) }
        } else if !titles.isEmpty, !windows.isEmpty, result[0] == nil, !used.contains(0) {
            result[0] = 0
        }
        return result
    }

    // MARK: Running

    static func outcome(errorCode: Int?, result: NSAppleEventDescriptor) -> Outcome {
        switch errorCode {
        case nil: return parse(result).map(Outcome.windows) ?? .failed
        case -1743: return .denied   // errAEEventNotPermitted
        default: return .failed
        }
    }

    enum Outcome {
        case windows([Window])
        /// The user turned Automation off for this browser (errAEEventNotPermitted, -1743).
        case denied
        case failed
    }

    /// Runs scripts on one serial queue, off the main thread, and keeps results per pid for a few seconds.
    @MainActor
    enum Loader {
        static let cacheLife: TimeInterval = 3
        static let answerCap: TimeInterval = 1.5
        private static let queue = DispatchQueue(label: "dockman.browser-tabs", qos: .userInitiated)
        private static var cache: [pid_t: (at: Date, outcome: Outcome)] = [:]
        private static var waiting: [pid_t: [(Outcome?) -> Void]] = [:]
        /// Bundle ids the user said no to; not asked again until Dockman restarts.
        private(set) static var denied: Set<String> = []

        /// Calls back on the main thread with the tabs, or nil when the browser takes longer than
        /// `answerCap` (a late answer is still cached for the next hover).
        static func load(app: NSRunningApplication, completion: @escaping (Outcome?) -> Void) {
            guard let bundleID = app.bundleIdentifier, let dialect = dialect(for: bundleID) else { completion(nil); return }
            if denied.contains(bundleID) { completion(.denied); return }
            let pid = app.processIdentifier
            if let hit = cache[pid], Date().timeIntervalSince(hit.at) < cacheLife { completion(hit.outcome); return }

            var answered = false
            let once: (Outcome?) -> Void = { outcome in
                guard !answered else { return }
                answered = true
                completion(outcome)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + answerCap) { once(nil) }
            if waiting[pid] != nil { waiting[pid]?.append(once); return }
            waiting[pid] = [once]

            let source = listScript(bundleID: bundleID, dialect: dialect)
            queue.async {
                // `tell application` launches a browser that has quit since the hover; never do that.
                let outcome: Outcome = app.isTerminated ? .failed : run(source)
                DispatchQueue.main.async {
                    if case .denied = outcome { denied.insert(bundleID) }
                    cache[pid] = (Date(), outcome)
                    waiting.removeValue(forKey: pid)?.forEach { $0(outcome) }
                }
            }
        }

        /// Selects the tab, then calls back on the main thread so the caller can raise the window.
        static func select(app: NSRunningApplication, window: Window, tab: Int, then: @escaping () -> Void) {
            guard let bundleID = app.bundleIdentifier, let dialect = dialect(for: bundleID), !app.isTerminated else { then(); return }
            cache[app.processIdentifier] = nil
            let source = selectScript(bundleID: bundleID, dialect: dialect, windowID: window.idLiteral, tab: tab)
            queue.async {
                if !app.isTerminated { _ = run(source) }
                DispatchQueue.main.async(execute: then)
            }
        }

        /// Runs on `queue` only.
        nonisolated private static func run(_ source: String) -> Outcome {
            var error: NSDictionary?
            guard let script = NSAppleScript(source: source) else { return .failed }
            let result = script.executeAndReturnError(&error)
            return outcome(errorCode: error?[NSAppleScript.errorNumber] as? Int, result: result)
        }
    }
}
