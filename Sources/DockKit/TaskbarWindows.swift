import AppKit
import ApplicationServices
import SpacesKit

/// The open windows of every regular app, for taskbar Docks. Read off the main thread (a hung
/// app can stall an Accessibility call up to AppControl's timeout); main thread otherwise.
public enum TaskbarWindows {
    public static private(set) var all: [TaskbarWindow] = []
    /// Called on the main thread when `all` changes; the host re-renders its Docks.
    public static var onChange: (() -> Void)?
    private static var scanning = false
    private static var again = false

    /// Coalesced: a request while a scan runs queues exactly one more scan after it.
    public static func refresh() {
        guard AXIsProcessTrusted() else { return }
        guard !scanning else { again = true; return }
        scanning = true
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid()
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        DispatchQueue.global(qos: .utility).async {
            var found = apps.flatMap { read($0, isFront: $0.processIdentifier == front, primaryHeight: primaryHeight) }
            let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let paths = Dictionary(apps.compactMap { app in app.bundleURL.map { (app.processIdentifier, $0.path) } },
                                   uniquingKeysWith: { a, _ in a })
            found += otherDesktopWindows(info, paths: paths, known: found, primaryHeight: primaryHeight,
                                         onADesktop: { !spaces.spaces(ofWindow: $0).isEmpty })
            DispatchQueue.main.async {
                scanning = false
                if found != all { all = found; onChange?() }
                if again { again = false; refresh() }
            }
        }
    }

    private static let spaces = SkyLightSpacesService()

    /// Window ids tagged with a high bit, kept apart from the CFHash keys of known windows (a clash would need a hash equal to this exact value).
    static func otherDesktopKey(_ id: CGWindowID) -> Int { Int(id) | (1 << 62) }
    static func windowID(fromKey key: Int) -> CGWindowID { CGWindowID(truncatingIfNeeded: key) }

    /// Windows on other desktops. Accessibility only sees the current desktop's, so these come from
    /// the window server: off-screen, titled (titles need Screen Recording; untitled ones are mostly
    /// helpers), on some desktop (closed windows an app keeps aren't), and not at the exact frame of
    /// one of the app's known windows (that is the same window, minimised or hidden, or an inactive
    /// tab of it). Titles alone don't count: two windows can share one ("zsh").
    static func otherDesktopWindows(_ info: [[String: Any]], paths: [pid_t: String], known: [TaskbarWindow],
                                    primaryHeight: CGFloat, onADesktop: (CGWindowID) -> Bool) -> [TaskbarWindow] {
        let frames = Set(known.map { "\($0.appPath)\n\(NSStringFromRect($0.frame))" })
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowIsOnscreen as String] as? Bool) != true,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, let path = paths[pid],
                  let title = w[kCGWindowName as String] as? String, !title.isEmpty,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width >= 120, rect.height >= 80,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value
            else { return nil }
            let frame = Taskbar.cocoaRect(axOrigin: rect.origin, size: rect.size, primaryHeight: primaryHeight)
            guard !frames.contains("\(path)\n\(NSStringFromRect(frame))"), onADesktop(id) else { return nil }
            return TaskbarWindow(appPath: path, title: title, frame: frame, minimized: false, focused: false,
                                 key: otherDesktopKey(id), otherDesktop: true)
        }
    }

    private static func read(_ app: NSRunningApplication, isFront: Bool, primaryHeight: CGFloat) -> [TaskbarWindow] {
        guard let path = app.bundleURL?.path else { return [] }
        let focused = isFront ? AppControl.value(AppControl.element(for: app), kAXFocusedWindowAttribute) : nil
        return WindowPreview.accessibilityWindows(of: app).compactMap { entry in
            guard let w = entry.window, let frame = frame(of: w, primaryHeight: primaryHeight) else { return nil }
            let isFocused = focused.map { CFEqual($0, w) } ?? false
            return TaskbarWindow(appPath: path, title: entry.title, frame: frame, minimized: entry.minimized,
                                 focused: isFocused && !entry.minimized, key: Int(bitPattern: UInt(CFHash(w))), element: w)
        }
    }

    private static func frame(of w: AXUIElement, primaryHeight: CGFloat) -> CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let p = AppControl.value(w, kAXPositionAttribute), let s = AppControl.value(w, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size)
        else { return nil }
        return Taskbar.cocoaRect(axOrigin: origin, size: size, primaryHeight: primaryHeight)
    }

    /// Carry out a chip click: raise or restore a window, or minimise the front one.
    static func perform(_ click: Taskbar.Click, on chip: Taskbar.Chip) {
        let index: Int
        switch click { case .raise(let i), .minimize(let i): index = i }
        guard chip.windows.indices.contains(index) else { return }
        guard let w = chip.windows[index].element else {
            // Another desktop: find that exact window's element and raise it, which makes macOS switch
            // to its desktop. If it can't be found, bringing the app forward is the next best thing.
            guard case .raise = click,
                  let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == chip.appPath })
            else { return }
            let id = windowID(fromKey: chip.windows[index].key)
            DispatchQueue.global(qos: .userInitiated).async {
                let found = RemoteWindows.element(pid: app.processIdentifier, windowID: id)
                DispatchQueue.main.async {
                    if let found { AppControl.raise(found, in: app) } else { app.activate() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { refresh() }
                }
            }
            return
        }
        switch click {
        case .raise:
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == chip.appPath })
            else { return }
            AppControl.raise(w, in: app)
        case .minimize:
            AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        }
        // Minimising posts no workspace notification; re-read once the window has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { refresh() }
    }
}
