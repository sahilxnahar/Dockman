import AppKit
import ConfigKit
import DockKit

/// Dims every window except the front one: one click-through black panel per display, ordered
/// just below the front app's frontmost window. Dockman's Docks sit at the Dock window level and
/// menus higher still, so both stay above the haze. Watches windows only while it is on.
final class BackgroundDimmer: NSObject {
    static let shared = BackgroundDimmer()
    private var prefs = DimPrefs.load()
    private var overlays: [CGDirectDisplayID: NSPanel] = [:]
    private var targets: [CGDirectDisplayID: CGFloat] = [:]
    private var lastPlan: BackgroundDim.Plan?
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var prefsToken: NSObjectProtocol?
    private var asleep = false   // display asleep, screen locked or session switched away: no timer
    /// The front app's Accessibility main window, asked again only on activation or when the app's
    /// window list (ids, front to back) changes.
    private var mainCache: (pid: pid_t, windows: [CGWindowID], main: CGWindowID?)?

    func start() {
        if prefsToken == nil {
            prefsToken = NotificationCenter.default.addObserver(forName: DimPrefs.changed, object: nil, queue: .main) { [weak self] _ in
                self?.prefs = DimPrefs.load()
                self?.apply()
            }
            let ws = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
                _ = ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.setAsleep(true) }
            }
            for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
                _ = ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.setAsleep(false) }
            }
        }
        apply()
    }

    /// A checkable menu-bar item that turns dimming on or off.
    func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Dim Background Windows", action: #selector(toggle), keyEquivalent: "")
        item.target = self
        item.state = prefs.enabled ? .on : .off
        return item
    }

    @objc private func toggle() {
        var p = prefs
        p.enabled.toggle()
        p.save()
    }

    private func apply() {
        if prefs.enabled {
            startWatching()
            lastPlan = nil   // opacity or display choice may have changed
            refresh()
        } else {
            stopWatching()
            lastPlan = nil
            for id in overlays.keys { fade(id, to: 0) }
        }
    }

    private func startWatching() {
        if observers.isEmpty {
            let ws = NSWorkspace.shared.notificationCenter
            observers.append((ws, ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                 queue: .main) { [weak self] _ in self?.mainCache = nil; self?.refresh() }))
            observers.append((ws, ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil,
                                                 queue: .main) { [weak self] _ in self?.refresh() }))
            let nc = NotificationCenter.default
            observers.append((nc, nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                 object: nil, queue: .main) { [weak self] _ in self?.rebuild() }))
        }
        startTimer()
    }

    private func stopWatching() {
        stopTimer()
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        mainCache = nil
    }

    /// Catches window switches inside one app (⌘`) and new windows, which post no activation.
    private func startTimer() {
        guard timer == nil, !asleep else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func setAsleep(_ value: Bool) {
        asleep = value
        if value { stopTimer(); return }
        guard prefs.enabled else { return }
        mainCache = nil
        startTimer()
        refresh()
    }

    private func rebuild() {
        overlays.values.forEach { $0.orderOut(nil) }
        overlays = [:]
        targets = [:]
        lastPlan = nil
        refresh()
    }

    private func refresh() {
        guard prefs.enabled else { return }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let screens = Dictionary(NSScreen.screens.compactMap { s -> (CGDirectDisplayID, NSScreen)? in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return (n.uint32Value, s)
        }, uniquingKeysWith: { a, _ in a })
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let plan = BackgroundDim.plan(info: info, frontPID: frontPID, ownPID: getpid(),
                                      mainWindow: frontPID.flatMap { mainWindow(pid: $0, info: info) },
                                      displays: Dictionary(uniqueKeysWithValues: screens.keys.map { ($0, CGDisplayBounds($0)) }),
                                      dimOtherDisplays: prefs.dimOtherDisplays)
        guard let plan else {
            lastPlan = nil
            for id in overlays.keys { fade(id, to: 0) }
            return
        }
        let inPlace = plan == lastPlan && BackgroundDim.isInPlace(info: info, below: plan.below, ownPID: getpid())
        lastPlan = plan
        let alpha = CGFloat(BackgroundDim.effectiveOpacity(
            prefs.opacity, increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast))
        for (id, screen) in screens where plan.displays.contains(id) {
            let panel = overlay(for: id, frame: screen.frame)
            if !inPlace { panel.order(.below, relativeTo: Int(plan.below)) }
            fade(id, to: alpha)
        }
        for id in overlays.keys where !plan.displays.contains(id) { fade(id, to: 0) }
    }

    private func mainWindow(pid: pid_t, info: [[String: Any]]) -> CGWindowID? {
        guard pid != getpid() else { return nil }
        let windows = BackgroundDim.appWindows(in: info, pid: pid).map(\.id)
        if let c = mainCache, c.pid == pid, c.windows == windows { return c.main }
        let main = BackgroundDim.mainWindowID(pid: pid)
        mainCache = (pid, windows, main)
        return main
    }

    private func overlay(for id: CGDirectDisplayID, frame: NSRect) -> NSPanel {
        if let panel = overlays[id] {
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            return panel
        }
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .black
        panel.hasShadow = false
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = .normal   // must share the normal level to order relative to other apps' windows
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)   // pure decoration; VoiceOver should skip it
        panel.setFrame(frame, display: false)
        overlays[id] = panel
        return panel
    }

    private func fade(_ id: CGDirectDisplayID, to alpha: CGFloat) {
        guard let panel = overlays[id], targets[id] != alpha else { return }
        targets[id] = alpha
        let finish = { [weak self] in
            if alpha == 0, self?.targets[id] == 0 { panel.orderOut(nil) }
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = alpha
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = alpha
        }, completionHandler: finish)
    }
}
