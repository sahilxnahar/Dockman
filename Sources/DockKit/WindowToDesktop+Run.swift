import AppKit
import ApplicationServices
import SpacesKit

/// Menu and the press-and-switch sequence. Runs only from an explicit menu pick.
@MainActor
extension WindowToDesktop {
    private static let spaces = SkyLightSpacesService()
    /// Gap between space switches: long enough for the slide animation to settle.
    static let stepDelay: TimeInterval = 0.45
    /// A carry still running this long after the press is ended (button up, cursor freed).
    static let hardTimeout: TimeInterval = 4

    private typealias GetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    /// Private HIServices call (also used by RemoteWindows); nil if a macOS update removes it.
    private static let getWindow = dlsym(dlopen(nil, RTLD_NOW), "_AXUIElementGetWindow")
        .map { unsafeBitCast($0, to: GetWindowFn.self) }

    // Carry state, all touched on the main thread only.
    private static var carrying = false
    /// Bumped by every new move and by cancelCarry, so steps scheduled for an old carry do nothing.
    private static var carryID = 0
    private static var buttonDownAt: CGPoint?
    private static var cursorHome: CGPoint?
    private static var cursorDetached = false

    /// Where a window lives: its own desktop and the display holding it.
    private struct Place {
        let topology: SpacesTopology
        let display: ManagedDisplay
        let space: UInt64
        let windowID: CGWindowID?
    }

    /// "Move Window to Desktop ▸ Desktop 1…N" for `window`, or the app's front window when nil.
    /// Disabled with a note when Accessibility is off; nil when the app has no usable window.
    static func menuItem(app: NSRunningApplication, window: AXUIElement? = nil) -> NSMenuItem? {
        let item = NSMenuItem(title: "Move Window to Desktop", action: nil, keyEquivalent: "")
        guard AXIsProcessTrusted() else {
            item.title = "Move Window to Desktop (needs Accessibility)"
            item.toolTip = "Allow Dockman in System Settings › Privacy & Security › Accessibility."
            item.isEnabled = false
            return item
        }
        guard let window = window ?? frontWindow(of: app), let place = place(of: window),
              place.display.spaces.first(where: { $0.id == place.space })?.type == .user   // full-screen windows can't be dragged
        else { return nil }
        let desktops = place.display.spaces.filter { $0.type == .user }
        guard desktops.count > 1 else { return nil }
        let submenu = NSMenu()
        for (i, space) in desktops.enumerated() {
            let entry = NSMenuItem(title: "Desktop \(i + 1)", action: nil, keyEquivalent: "")
            if space.id == place.space {
                entry.state = .on
                entry.isEnabled = false
            } else {
                let target = ClosureTarget { MainActor.assumeIsolated { move(window: window, app: app, toSpace: space.id) } }
                entry.target = target
                entry.action = #selector(ClosureTarget.fire)
                objc_setAssociatedObject(entry, &ClosureTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
            }
            submenu.addItem(entry)
        }
        item.submenu = submenu
        return item
    }

    /// Raise the window, show its own desktop, then hold its title bar while switching desktops.
    static func move(window: AXUIElement, app: NSRunningApplication, toSpace spaceID: UInt64) {
        guard AXIsProcessTrusted() else { return }
        guard !carrying else { return NSSound.beep() }   // one carry at a time
        carrying = true
        carryID += 1
        let id = carryID
        WindowPreview.shared.dismiss()
        AppControl.raise(window, in: app)
        after(0.35, id) { showOwnDesktop(window, app: app, then: spaceID, id: id) }
    }

    /// If the window's desktop isn't the one showing, switch there first so the press lands on it.
    private static func showOwnDesktop(_ window: AXUIElement, app: NSRunningApplication, then spaceID: UInt64, id: Int) {
        guard let place = place(of: window) else { return fail() }
        if place.display.currentSpace?.id == place.space { return start(window, to: spaceID, id: id) }
        switch switchPlan(place, to: place.space) {
        case .press(let key, let times):
            // Assumes arrow steps act on the display of the just-raised, active window.
            DesktopSwitcher.post(key, times: times)
            after(0.05 + Double(times) * 0.2 + 0.6, id) {
                AppControl.raise(window, in: app)
                after(0.35, id) { start(window, to: spaceID, id: id) }
            }
        case .unavailable:
            cancelCarry()
            explainShortcutsOff()
        case .stay:
            start(window, to: spaceID, id: id)
        }
    }

    /// Waits up to 0.5 s for the user to let go of ⌘⌥⌃⇧ (they would turn the press into
    /// something else), then carries; beeps and gives up if they stay down.
    private static func start(_ window: AXUIElement, to spaceID: UInt64, id: Int, tries: Int = 10) {
        if !DesktopSwitcher.modifiersHeld(CGEventSource.flagsState(.combinedSessionState)) {
            return carry(window, to: spaceID, id: id)
        }
        guard tries > 0 else { return fail() }
        after(0.05, id) { start(window, to: spaceID, id: id, tries: tries - 1) }
    }

    private static func carry(_ window: AXUIElement, to spaceID: UInt64, id: Int) {
        guard let place = place(of: window), let frame = frame(of: window),
              place.display.currentSpace?.id == place.space,      // the window's own desktop is showing
              place.display.currentSpace?.type == .user,
              place.display.spaces.contains(where: { $0.id == spaceID })
        else { return fail() }
        let key: DesktopSwitcher.Hotkey, times: Int
        switch switchPlan(place, to: spaceID) {
        case .stay: return cancelCarry()
        case .unavailable: cancelCarry(); return explainShortcutsOff()
        case .press(let k, let n): (key, times) = (k, n)
        }

        let grab = grabPoint(window: frame, title: titleFrame(of: window))
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        guard isOnScreen(grab, screens: NSScreen.screens.map(\.frame), primaryHeight: primaryHeight),
              element(at: grab, isIn: window, windowID: place.windowID)
        else { return fail() }

        cursorHome = CGEvent(source: nil)?.location
        CGAssociateMouseAndMouseCursorPosition(0)   // the user's own mouse moves must not drag the window
        cursorDetached = true
        mouse(.leftMouseDown, at: grab)
        buttonDownAt = grab
        // A one-point drag makes the window server treat the window as picked up.
        let held = CGPoint(x: grab.x + 1, y: grab.y)
        after(0.08, id) { mouse(.leftMouseDragged, at: held); buttonDownAt = held }
        for i in 0..<times {
            after(0.2 + Double(i) * stepDelay, id) { DesktopSwitcher.press(key) }
        }
        let end = 0.2 + Double(times) * stepDelay + 0.25
        after(end, id) { cancelCarry() }   // normal finish: let go and put the cursor back
        after(max(hardTimeout, end + 0.5), id) { cancelCarry() }
    }

    // MARK: Ending a carry

    /// Ends any carry: releases the button where it is held, gives the cursor back to the mouse
    /// and returns it to where it was. Safe to call any time, including from applicationWillTerminate.
    public static func cancelCarry() {
        carryID += 1
        if let p = buttonDownAt { mouse(.leftMouseUp, at: p); buttonDownAt = nil }
        if cursorDetached { CGAssociateMouseAndMouseCursorPosition(1); cursorDetached = false }
        if let home = cursorHome { CGWarpMouseCursorPosition(home); cursorHome = nil }
        carrying = false
    }

    private static func fail() {
        NSSound.beep()
        cancelCarry()
    }

    // MARK: Events

    /// Runs `work` after `delay` unless carry `id` was ended or replaced meanwhile.
    private static func after(_ delay: TimeInterval, _ id: Int, _ work: @escaping @Sendable @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated { if carrying && carryID == id { work() } }
        }
    }

    private static func mouse(_ type: CGEventType, at point: CGPoint) {
        let event = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type,
                            mouseCursorPosition: point, mouseButton: .left)
        event?.flags = []   // never inherit a held modifier (⌘-drag, ⌥-click mean other things)
        event?.post(tap: .cghidEventTap)
    }

    private static func switchPlan(_ place: Place, to target: UInt64) -> DesktopSwitcher.Plan {
        let rows = DesktopSwitcher.rows(place.display, tallies: [:])
        guard let to = rows.firstIndex(where: { $0.spaceID == target }) else { return .unavailable }
        return DesktopSwitcher.plan(rows: rows, from: rows.firstIndex(where: \.isCurrent) ?? -1, to: to,
                                    hotkeys: DesktopSwitcher.hotkeys(from: DesktopSwitcher.symbolicHotkeys()),
                                    arrowsOnly: DesktopSwitcher.arrowsOnly(place.topology))
    }

    private static func explainShortcutsOff() {
        let alert = NSAlert()
        alert.messageText = "Desktop shortcuts are off"
        alert.informativeText = "Moving a window needs Mission Control's “Move left a space” and “Move right a space” "
            + "shortcuts (or “Switch to Desktop N”). Turn them on in System Settings › Keyboard › Keyboard Shortcuts › Mission Control."
        alert.runModal()
    }

    // MARK: Accessibility and Spaces reads

    /// The window's own desktop (by window id), else the current desktop of the display it is on
    /// (when the id can't be read, or the window is on every desktop).
    private static func place(of window: AXUIElement) -> Place? {
        let topology = spaces.managedDisplaySpaces()
        let wid = windowID(of: window)
        if let wid {
            let own = spaces.spaces(ofWindow: wid)
            if own.count == 1, let space = own.first, let display = display(holding: space, in: topology) {
                return Place(topology: topology, display: display, space: space, windowID: wid)
            }
        }
        guard let frame = frame(of: window),
              let display = DesktopSwitcher.display(in: topology, uuid: displayUUID(for: frame)),
              let current = display.currentSpace?.id else { return nil }
        return Place(topology: topology, display: display, space: current, windowID: wid)
    }

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var wid: CGWindowID = 0
        guard let getWindow, getWindow(element, &wid) == .success, wid != 0 else { return nil }
        return wid
    }

    /// Whether the element under `point` is `window` or inside it, so the press can't land on
    /// another window, a sheet from another app or the desktop.
    private static func element(at point: CGPoint, isIn window: AXUIElement, windowID wid: CGWindowID?) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.5)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return false }
        func same(_ e: AXUIElement) -> Bool {
            CFEqual(e, window) || (wid != nil && windowID(of: e) == wid
                && (AppControl.value(e, kAXRoleAttribute) as? String) == kAXWindowRole as String)
        }
        for _ in 0..<32 {
            if same(element) { return true }
            if let w = AppControl.value(element, kAXWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() {
                return same(w as! AXUIElement)
            }
            guard let parent = AppControl.value(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID()
            else { return false }
            element = parent as! AXUIElement
        }
        return false
    }

    private static func frontWindow(of app: NSRunningApplication) -> AXUIElement? {
        let appElement = AppControl.element(for: app)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let v = AppControl.value(appElement, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() {
                let w = v as! AXUIElement
                if (AppControl.value(w, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole as String { return w }
            }
        }
        return AppControl.windows(of: app).first?.element
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let p = AppControl.value(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = AppControl.value(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return size.width > 0 && size.height > 0 ? CGRect(origin: origin, size: size) : nil
    }

    private static func titleFrame(of window: AXUIElement) -> CGRect? {
        guard let t = AppControl.value(window, kAXTitleUIElementAttribute), CFGetTypeID(t) == AXUIElementGetTypeID()
        else { return nil }
        return frame(of: t as! AXUIElement)
    }

    /// SkyLight's UUID for the screen holding the window's centre.
    private static func displayUUID(for axFrame: CGRect) -> String? {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let rect = appKitRect(axFrame, primaryHeight: primaryHeight)
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        return screen.flatMap(DockController.uuid(for:))
    }
}
