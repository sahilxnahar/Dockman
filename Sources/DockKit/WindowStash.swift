import AppKit
import ApplicationServices

/// Window frames and display bounds in Accessibility coordinates (origin top-left of the primary display).
enum AXFrame {
    static func get(_ window: AXUIElement) -> CGRect? {
        guard let p = raw(window, kAXPositionAttribute), let s = raw(window, kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &pos), AXValueGetValue(s, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    @discardableResult
    static func setOrigin(_ window: AXUIElement, _ origin: CGPoint) -> Bool {
        var o = origin
        guard let v = AXValueCreate(.cgPoint, &o) else { return false }
        return write(window, kAXPositionAttribute, v)
    }

    /// Size, move, size again: an app may clamp the size to the display the window is still on.
    static func set(_ window: AXUIElement, _ frame: CGRect) {
        var size = frame.size
        guard let s = AXValueCreate(.cgSize, &size), write(window, kAXSizeAttribute, s) else { return }
        setOrigin(window, frame.origin)
        write(window, kAXSizeAttribute, s)
    }

    /// Like `AppControl.value`: skips an app AXBackoff is resting, waits at most 1 s, records timeouts.
    @discardableResult
    private static func write(_ el: AXUIElement, _ attr: String, _ value: AXValue) -> Bool {
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        guard !AXBackoff.shared.isResting(pid) else { return false }
        AXUIElementSetMessagingTimeout(el, 1.0)
        let result = AXUIElementSetAttributeValue(el, attr as CFString, value)
        AXBackoff.shared.record(pid, timedOut: result == .cannotComplete)
        return result == .success
    }

    static func displays() -> [(id: CGDirectDisplayID, bounds: CGRect)] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { ($0, CGDisplayBounds($0)) }
    }

    /// The document window, not a palette or sheet that happens to have focus.
    static func frontWindow(of app: NSRunningApplication) -> AXUIElement? {
        let appEl = AppControl.element(for: app)
        let candidates = [kAXMainWindowAttribute, kAXFocusedWindowAttribute].compactMap {
            AppControl.value(appEl, $0).flatMap(AppControl.axElement)
        }
        return candidates.first { AppControl.value($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole }
            ?? AppControl.windows(of: app).first?.element
    }

    private static func raw(_ el: AXUIElement, _ attr: String) -> AXValue? {
        guard let v = AppControl.value(el, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        return (v as! AXValue)
    }
}

/// "Stash Window": slides an app's front window off the nearer left/right edge of its display so a
/// thin sliver stays visible; clicking the app's tile puts it back. Kept in memory only (main thread),
/// and everything is put back at quit so nothing is left off-screen.
/// shortcut: a Dockman crash forgets the stash (the slivers stay; drag them back), persist it if that bites.
public enum WindowStash {
    public static let sliver: CGFloat = 12
    private static var stashed: [pid_t: [(window: AXUIElement, origin: CGPoint)]] = [:]
    private static let quitObserver = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        app.map { WindowStash.stashed[$0.processIdentifier] = nil }
    }

    /// Where a stashed window goes back to: its old place while its title bar is still on a display,
    /// else (display unplugged) onto the display under its sliver, or the nearest one, clamped inside
    /// that display's visible frame. All rects in AX coordinates.
    static func restoredOrigin(original: CGRect, current: CGRect,
                               screens: [(frame: CGRect, visible: CGRect)]) -> CGPoint {
        let titleBar = CGRect(x: original.minX, y: original.minY, width: original.width, height: 20)
        if screens.contains(where: { let r = $0.frame.intersection(titleBar); return !r.isNull && r.width >= 40 }) {
            return original.origin
        }
        func score(_ d: CGRect) -> CGFloat {   // overlap wins (negative), else distance
            let r = d.intersection(current)
            if !r.isNull, r.width > 0, r.height > 0 { return -r.width * r.height }
            return hypot(max(d.minX - current.maxX, current.minX - d.maxX, 0), max(d.minY - current.maxY, current.minY - d.maxY, 0))
        }
        guard let d = screens.map(\.visible).min(by: { score($0) < score($1) }) else { return original.origin }
        return CGPoint(x: min(max(original.minX, d.minX), max(d.maxX - original.width, d.minX)),
                       y: min(max(original.minY, d.minY), max(d.maxY - original.height, d.minY)))
    }

    /// A Cocoa rect (origin bottom-left of the primary display) in AX coordinates (origin top-left).
    static func axRect(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    private static func axScreens() -> [(frame: CGRect, visible: CGRect)] {
        let h = NSScreen.screens.first?.frame.height ?? 0   // screens[0] is the primary display
        return NSScreen.screens.map { (axRect($0.frame, primaryHeight: h), axRect($0.visibleFrame, primaryHeight: h)) }
    }

    /// Puts one window back; false when it can't be read (closed) or the move failed.
    private static func restore(_ entry: (window: AXUIElement, origin: CGPoint),
                                screens: [(frame: CGRect, visible: CGRect)]) -> Bool {
        guard let now = AXFrame.get(entry.window) else { return false }
        return move(entry, now: now, screens: screens)
    }

    private static func move(_ entry: (window: AXUIElement, origin: CGPoint), now: CGRect,
                             screens: [(frame: CGRect, visible: CGRect)]) -> Bool {
        let origin = restoredOrigin(original: CGRect(origin: entry.origin, size: now.size), current: now, screens: screens)
        return AXFrame.setOrigin(entry.window, origin)
    }

    /// Where to move `window` so `sliver` points stay on `display`: the nearer side first, and only
    /// a side where the moved window would not land on another display. nil when neither side is free.
    static func stashedOrigin(window: CGRect, display: CGRect, others: [CGRect], sliver: CGFloat = sliver) -> CGPoint? {
        let left = CGPoint(x: display.minX + sliver - window.width, y: window.minY)
        let right = CGPoint(x: display.maxX - sliver, y: window.minY)
        let order = window.midX < display.midX ? [left, right] : [right, left]
        return order.first { origin in
            let moved = CGRect(origin: origin, size: window.size)
            return !others.contains { o in let r = o.intersection(moved); return !r.isNull && r.width > 0 && r.height > 0 }
        }
    }

    public static func isStashed(_ app: NSRunningApplication) -> Bool { !(stashed[app.processIdentifier] ?? []).isEmpty }

    /// Stash `app`'s front window; beeps when there is no window or no free edge.
    public static func stash(_ app: NSRunningApplication) {
        guard AXIsProcessTrusted(), let window = AXFrame.frontWindow(of: app), let frame = AXFrame.get(window) else {
            NSSound.beep(); return
        }
        let pid = app.processIdentifier
        if stashed[pid]?.contains(where: { CFEqual($0.window, window) }) == true { return }
        let all = AXFrame.displays().map(\.bounds)
        func overlap(_ d: CGRect) -> CGFloat { let r = d.intersection(frame); return r.isNull ? 0 : r.width * r.height }
        guard let display = all.max(by: { overlap($0) < overlap($1) }), overlap(display) > 0,
              let origin = stashedOrigin(window: frame, display: display, others: all.filter { $0 != display })
        else { NSSound.beep(); return }
        _ = quitObserver
        stashed[pid, default: []].append((window, frame.origin))
        if !AXFrame.setOrigin(window, origin), AXFrame.get(window)?.origin == frame.origin {
            stashed[pid]?.removeLast(); NSSound.beep()   // definitely didn't move; a timed-out move may still land, so keep that entry
        }
    }

    /// Put back every window stashed from `app` and bring the last one forward. false when nothing
    /// moved, so a tile click falls through to normal activation. A resting (hung) app keeps its entries
    /// for a later try, as do windows whose move timed out; other failures and unreadable windows are dropped.
    @discardableResult
    public static func unstash(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        guard !AXBackoff.shared.isResting(pid), let list = stashed.removeValue(forKey: pid), !list.isEmpty else { return false }
        let screens = axScreens()
        var last: AXUIElement?
        var failed: [(window: AXUIElement, origin: CGPoint)] = []
        for entry in list {
            guard let now = AXFrame.get(entry.window) else {   // resting after a timeout: retry later; else closed: forget it
                if AXBackoff.shared.isResting(pid) { failed.append(entry) }
                continue
            }
            if move(entry, now: now, screens: screens) { last = entry.window }
            else if AXBackoff.shared.isResting(pid) { failed.append(entry) }   // timed out (busy app): retry later; any other failure is dropped
        }
        if !failed.isEmpty { stashed[pid] = failed }   // the next click retries
        guard let last else { return false }
        AppControl.raise(last, in: app)
        return true
    }

    /// At quit: everything back on screen, without activating anything.
    public static func unstashAll() {
        let screens = axScreens()
        for list in stashed.values { for entry in list { _ = restore(entry, screens: screens) } }
        stashed.removeAll()
    }
}

extension DockContentView {
    /// The "Stash Window" / "Unstash Window" item of a running app's context menu.
    func addStashItem(to menu: NSMenu, app: NSRunningApplication) {
        let stashed = WindowStash.isStashed(app)
        let item = menu.addItem(withTitle: stashed ? "Unstash Window" : "Stash Window",
                                action: #selector(ctxToggleStash(_:)), keyEquivalent: "")
        item.representedObject = app
        item.target = self
    }

    @objc func ctxToggleStash(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        // Branch on the state the menu title was built from, so "Unstash" can never stash.
        if WindowStash.isStashed(app) { WindowStash.unstash(app) } else { WindowStash.stash(app) }
    }
}
