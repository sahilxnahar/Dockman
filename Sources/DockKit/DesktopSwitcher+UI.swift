import AppKit
import SpacesKit
import ConfigKit

// The Desktops widget on screen: its tile, hover text and menu, and the keystrokes it sends.
extension DesktopSwitcher {
    private static let service = SkyLightSpacesService()
    /// Windows per Space as of the last space change or menu open; read by the hover label.
    private static var tallies: [UInt64: Tally] = [:]
    private static var spaceObserver: NSObjectProtocol?
    /// Bumped per count request; a finished count older than the latest is dropped.
    private static var generation = 0

    /// Redraw tiles on every space change (no timers). Idempotent; also schedules one redraw so a
    /// tile drawn before its cell had a window picks up its own display.
    static func startWatching() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: DockWidgets.changed, object: WidgetKind.desktops) }
        guard spaceObserver == nil else { return }
        refreshTallies()
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            NotificationCenter.default.post(name: DockWidgets.changed, object: WidgetKind.desktops)
            refreshTallies()
        }
    }

    /// Count windows per Space off the main thread; only the newest request's result is kept.
    private static func refreshTallies() {
        generation += 1
        let request = generation, pids = regularPIDs()
        DispatchQueue.global(qos: .utility).async {
            let fresh = count(pids: pids)
            DispatchQueue.main.async { if request == generation { tallies = fresh } }
        }
    }

    private static func regularPIDs() -> Set<pid_t> {
        Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .map(\.processIdentifier))
    }

    private static func count(pids: Set<pid_t>) -> [UInt64: Tally] {
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return tally(countableWindows(info, regularPIDs: pids).map { ($0.owner, service.spaces(ofWindow: $0.id)) })
    }

    private static func display(for screen: NSScreen?) -> ManagedDisplay? {
        let uuid = (screen ?? NSScreen.main).flatMap(DockController.uuid(for:))
        return display(in: service.managedDisplaySpaces(), uuid: uuid)
    }

    // MARK: Tile and labels

    /// The current desktop's number on the Dock's display ("FS" on a full-screen app).
    static func tile(size: CGFloat, screen: NSScreen?) -> NSImage {
        let current = display(for: screen).map { rows($0, tallies: [:]) }?.first(where: \.isCurrent)
        let main = current.map { $0.desktopNumber.map(String.init) ?? "FS" } ?? "–"
        return DockWidgets.tileImage(size: size, top: "DESKTOP", main: main)
    }

    /// "Desktop 2, 3 windows" for hover and VoiceOver.
    static func label(screen: NSScreen?) -> String {
        guard let shown = display(for: screen),
              let current = rows(shown, tallies: tallies).first(where: \.isCurrent) else { return WidgetKind.desktops.displayName }
        return "\(current.title), \(windowsText(current.windows))"
    }

    // MARK: Menu

    /// Shows the cached counts at once (counting every window can stall on a busy system)
    /// and refreshes them in the background for the next look.
    static func clicked(from view: NSView) {
        refreshTallies()
        menu(for: view.window?.screen).popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.maxY), in: view)
    }

    static func menu(for screen: NSScreen?) -> NSMenu {
        let menu = NSMenu()
        let topology = service.managedDisplaySpaces()
        let uuid = (screen ?? NSScreen.main).flatMap(DockController.uuid(for:))
        guard let shown = display(in: topology, uuid: uuid), !shown.spaces.isEmpty else {
            menu.addItem(note("Desktops can't be read on this macOS version."))
            return menu
        }
        let list = rows(shown, tallies: tallies)
        let from = list.firstIndex(where: \.isCurrent) ?? -1
        let keys = hotkeys(from: symbolicHotkeys())
        let trusted = AXIsProcessTrusted()
        var unreachable = false
        for (i, row) in list.enumerated() {
            let item = NSMenuItem(title: "\(row.title) — \(windowsText(row.windows))", action: nil, keyEquivalent: "")
            item.state = row.isCurrent ? .on : .off
            // The menu was opened from the Dock on this display, so the pointer is there for arrow steps.
            if case .press(let key, let times) = plan(rows: list, from: from, to: i, hotkeys: keys,
                                                     arrowsOnly: arrowsOnly(topology)), trusted {
                item.action = #selector(MenuTarget.fire(_:))
                item.target = MenuTarget.shared
                item.representedObject = Press(key: key, times: times)
            } else if !row.isCurrent {
                unreachable = true
            }
            menu.addItem(item)
        }
        if !trusted {
            menu.addItem(.separator())
            menu.addItem(note("Switching needs Accessibility access for Dockman."))
        } else if unreachable {
            menu.addItem(.separator())
            menu.addItem(note("To switch, turn on “Switch to Desktop” or “Move left/right a space”"))
            menu.addItem(note("in System Settings › Keyboard › Keyboard Shortcuts › Mission Control."))
        }
        return menu
    }

    private static func note(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// The user's Mission Control shortcuts, read only. Shared with WindowToDesktop.
    static func symbolicHotkeys() -> [String: Any]? {
        UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
    }

    // MARK: Keystrokes

    private final class Press: NSObject {
        let key: Hotkey, times: Int
        init(key: Hotkey, times: Int) { self.key = key; self.times = times }
    }

    private final class MenuTarget: NSObject {
        static let shared = MenuTarget()
        @objc func fire(_ sender: NSMenuItem) {
            guard let press = sender.representedObject as? Press else { return }
            DesktopSwitcher.post(press.key, times: press.times)
        }
    }

    /// Post the shortcut as if typed. Steps are spaced so each space-slide starts before the next.
    static func post(_ key: Hotkey, times: Int) {
        for i in 0..<times {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 + Double(i) * 0.2) { press(key) }
        }
    }

    /// One key down + up with exactly the shortcut's modifiers.
    static func press(_ key: Hotkey) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key.keyCode, keyDown: down)
            event?.flags = CGEventFlags(rawValue: key.flags)
            event?.post(tap: .cghidEventTap)
        }
    }
}
