import AppKit

/// A window sitting minimised in the Dock.
public struct MinimizedWindow: Equatable {
    public let appPath: String
    public let title: String
    let element: AXUIElement

    public static func == (a: Self, b: Self) -> Bool {
        a.appPath == b.appPath && a.title == b.title && CFEqual(a.element, b.element)
    }
}

/// What the macOS Dock shows besides what is pinned: recently used apps and minimised
/// windows. Only a Dock that stands in for the macOS Dock shows them. Main thread only.
public enum MacDockExtras {
    /// Apps from the macOS Dock's "Show suggested and recent apps" section (app paths).
    public static var recentApps: [String] = []
    public static private(set) var minimized: [MinimizedWindow] = []
    private static var scanning = false

    /// At most this many recent apps, like the macOS Dock.
    public static let recentLimit = 3

    /// Recent apps to show: not pinned, not already showing as running, newest first.
    public static func recents(_ recent: [String], pinned: Set<String>, running: Set<String>) -> [String] {
        Array(recent.filter { !pinned.contains($0) && !running.contains($0) }.prefix(recentLimit))
    }

    /// Re-read minimised windows off the main thread (an app that hangs can stall an
    /// Accessibility call), then call `changed` on the main thread if the list changed.
    public static func refreshMinimized(changed: @escaping () -> Void) {
        guard !scanning, AXIsProcessTrusted() else { return }
        scanning = true
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        DispatchQueue.global(qos: .utility).async {
            let found = apps.flatMap { app -> [MinimizedWindow] in
                guard let path = app.bundleURL?.path else { return [] }
                return AppControl.windows(of: app, minimizedOnly: true)
                    .map { MinimizedWindow(appPath: path, title: $0.title, element: $0.element) }
            }
            DispatchQueue.main.async {
                scanning = false
                guard found != minimized else { return }
                minimized = found
                changed()
            }
        }
    }

    // MARK: Thumbnails

    /// Last picture of each window, keyed by app and window (not title: titles repeat or are
    /// empty). A minimised window can't be captured, so it is taken while still on screen.
    private static var thumbnails: [String: CGImage] = [:]
    /// Keys oldest first, for eviction.
    private static var thumbnailOrder: [String] = []
    static let thumbnailLimit = 60

    /// CFHash of an AX window is stable for the window's lifetime (CFEqual-consistent).
    static func thumbnailKey(_ appPath: String, _ window: AXUIElement) -> String { "\(appPath)\n\(CFHash(window))" }

    public static func remember(_ image: CGImage, appPath: String, window: AXUIElement) {
        let key = thumbnailKey(appPath, window)
        thumbnails[key] = image
        thumbnailOrder.removeAll { $0 == key }
        thumbnailOrder.append(key)
        // Evict oldest first, but never a minimised window's picture: it can't be taken again.
        let keep = Set(minimized.map { thumbnailKey($0.appPath, $0.element) })
        while thumbnails.count > thumbnailLimit,
              let i = thumbnailOrder.firstIndex(where: { $0 != key && !keep.contains($0) }) {
            thumbnails[thumbnailOrder.remove(at: i)] = nil
        }
    }

    /// How many window pictures are kept and roughly how much memory they hold (read-only, cheap).
    public static var thumbnailStats: PreviewCacheStats { PreviewCacheStats(images: Array(thumbnails.values)) }

    /// Drop the kept pictures, except minimised windows': those can't be taken again.
    public static func clearThumbnails() {
        let keep = Set(minimized.map { thumbnailKey($0.appPath, $0.element) })
        thumbnails = thumbnails.filter { keep.contains($0.key) }
        thumbnailOrder.removeAll { !keep.contains($0) }
    }

    /// The window as it last looked, with its app's icon in the corner, like the macOS Dock; nil if never seen.
    public static func icon(for window: MinimizedWindow) -> NSImage? {
        guard let shot = thumbnails[thumbnailKey(window.appPath, window.element)] else { return nil }
        let side: CGFloat = 128
        let fit = min(side / CGFloat(shot.width), side / CGFloat(shot.height))
        let size = NSSize(width: CGFloat(shot.width) * fit, height: CGFloat(shot.height) * fit)
        let badge = NSWorkspace.shared.icon(forFile: window.appPath)
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            NSImage(cgImage: shot, size: size).draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                                              width: size.width, height: size.height))
            badge.draw(in: NSRect(x: side * 0.58, y: 0, width: side * 0.42, height: side * 0.42))
            return true
        }
    }

    /// Picture an app's windows as it goes to the background, so one minimised later has a
    /// thumbnail. Only with Screen Recording and Accessibility already granted; never asks.
    public static func snapshot(_ app: NSRunningApplication) {
        guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(), let path = app.bundleURL?.path,
              app.activationPolicy == .regular else { return }
        Task.detached(priority: .utility) {
            let windows = WindowPreview.accessibilityWindows(of: app).filter { !$0.minimized }
            guard !windows.isEmpty else { return }
            let entries = await WindowPreview.capture(app: app, matching: windows)
            await MainActor.run {
                for entry in entries {
                    if let image = entry.image, let window = entry.window { remember(image, appPath: path, window: window) }
                }
            }
        }
    }

    /// Bring a minimised window back, in front, like clicking it in the macOS Dock.
    public static func restore(_ window: MinimizedWindow) {
        var pid: pid_t = 0
        AXUIElementGetPid(window.element, &pid)
        // A click always tries (the 1 s cap bounds a hung app), so a recovered app isn't ignored for the whole rest.
        AXUIElementSetMessagingTimeout(window.element, 1.0)
        let result = AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXBackoff.shared.record(pid, timedOut: result == .cannotComplete)
        guard result != .cannotComplete else { return }
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == window.appPath }?.activate()
        minimized.removeAll { $0 == window }
    }
}
