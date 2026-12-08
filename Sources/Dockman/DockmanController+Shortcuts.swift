import AppKit
import ConfigKit
import DockKit

extension DockmanController {
    /// (Re)register shortcuts, only when something they depend on changed.
    func updateHotkeys() {
        LaunchStats.shared.start()   // idempotent; counts app activations for shortcut suggestions
        var wanted: [Int: UUID] = [:]
        for dock in config.docks { if let d = dock.behavior.hotkeyDigit, wanted[d] == nil { wanted[d] = dock.id } }
        // The switcher is only claimed once it can work, so other apps keep its keys until then.
        let switcher = AXIsProcessTrusted()
        let prefs = config.global.shortcuts
        guard wanted != registeredHotkeys || prefs != registeredShortcuts || switcher != switcherRegistered else { return }
        registeredHotkeys = wanted
        registeredShortcuts = prefs
        switcherRegistered = switcher
        guard !shortcutsPaused else { hotKeys.register([:]); ModifierTapMonitor.shared.update([:]) { _ in }; return }
        ModifierTapMonitor.shared.update(prefs.modifierTaps) { [weak self] in self?.runTapAction($0) }

        var named: [(name: ShortcutPrefs.Name, code: Int, modifiers: Int, action: () -> Void)] = []
        if let s = prefs.focus { named.append((.focus, s.keyCode, s.modifiers, { [weak self] in self?.focusNextDock() })) }
        if let s = prefs.search { named.append((.search, s.keyCode, s.modifiers, { [weak self] in self?.openSearch() })) }
        if let s = prefs.radialMenu {
            let hold = Self.modifierFlags(carbon: s.modifiers)
            named.append((.radialMenu, s.keyCode, s.modifiers, { [weak self] in self?.openRadialMenu(hold: hold) }))
        }
        if switcher, let s = prefs.switcher {
            named.append((.switcher, s.keyCode, s.modifiers, { MainActor.assumeIsolated { WindowSwitcher.shared.step(forward: true) } }))
            if s.modifiers & KeyShortcut.shift == 0 {   // the same keys plus Shift step back
                named.append((.switcher, s.keyCode, s.modifiers | KeyShortcut.shift,
                              { MainActor.assumeIsolated { WindowSwitcher.shared.step(forward: false) } }))
            }
        }
        var itemKeys: [(code: Int, modifiers: Int, action: () -> Void)] = []
        if prefs.openItems {
            for (n, code) in [18, 19, 20, 21, 23, 22, 26, 28, 25].enumerated() {   // kVK_ANSI_1…9
                itemKeys.append((code, ShortcutPrefs.openItemModifiers, { [weak self] in self?.openDockItem(n + 1) }))
            }
        }
        let appStart = named.count + itemKeys.count
        let appPaths = prefs.appShortcuts.keys.sorted()
        for path in appPaths {
            guard let s = prefs.appShortcuts[path] else { continue }
            itemKeys.append((s.keyCode, s.modifiers, { [weak self] in self?.toggleApp(at: path) }))
        }
        let refused = hotKeys.register(wanted.mapValues { id in { [weak self] in self?.toggleDock(id) } },
                                       custom: named.map { ($0.code, $0.modifiers, $0.action) } + itemKeys)
        refusedShortcuts = Set(refused.filter { $0 < named.count }.map { named[$0].name })
        refusedAppShortcuts = Set(refused.filter { $0 >= appStart }.map { appPaths[$0 - appStart] })

        let hold = Self.modifierFlags(carbon: prefs.switcher?.modifiers ?? KeyShortcut.option).subtracting(.shift)
        MainActor.assumeIsolated {
            WindowSwitcher.holdModifiers = hold
            WindowSwitcher.shared.onActiveChange = { [weak self] active in
                // Esc with the held modifiers cancels, only while the switcher is open.
                self?.hotKeys.setTransient(code: HotKeys.escapeKey, modifiers: Self.carbon(hold),
                                           action: active ? { MainActor.assumeIsolated { WindowSwitcher.shared.cancel() } } : nil)
            }
        }
    }

    /// ⌃⌘N: open icon N of the first showing Dock under the pointer.
    func openDockItem(_ n: Int) {
        // Prefer a Dock on the pointer's display, then any showing Dock.
        for strict in [true, false] {
            for dock in config.docks where dock.enabled {
                if controllers[dock.id]?.openItem(number: n, underPointerOnly: strict) == true { return }
            }
        }
        NSSound.beep()
    }

    /// An app shortcut: open or bring forward the app; if it is already frontmost, hide it.
    func toggleApp(at path: String) {
        let url = URL(fileURLWithPath: path)
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleURL?.standardizedFileURL == url.standardizedFileURL {
            front.hide(); return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    func setAppShortcut(_ path: String, _ shortcut: KeyShortcut?) {
        config.global.shortcuts.appShortcuts[path] = shortcut
        persistAndReconcile()
    }

    func setOpenItemShortcuts(_ on: Bool) {
        config.global.shortcuts.openItems = on
        persistAndReconcile()
    }

    /// Settings is recording a shortcut: let go of every shortcut until it's done.
    func setShortcutsPaused(_ paused: Bool) {
        guard paused != shortcutsPaused else { return }
        shortcutsPaused = paused
        registeredShortcuts = nil   // force a re-register
        updateHotkeys()
    }

    func setShortcut(_ name: ShortcutPrefs.Name, _ shortcut: KeyShortcut?) {
        config.global.shortcuts[name] = shortcut
        persistAndReconcile()   // saves, re-registers and refreshes Settings
    }

    static func modifierFlags(carbon m: Int) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m & KeyShortcut.control != 0 { f.insert(.control) }
        if m & KeyShortcut.option != 0 { f.insert(.option) }
        if m & KeyShortcut.shift != 0 { f.insert(.shift) }
        if m & KeyShortcut.command != 0 { f.insert(.command) }
        return f
    }

    static func carbon(_ f: NSEvent.ModifierFlags) -> Int {
        (f.contains(.control) ? KeyShortcut.control : 0) | (f.contains(.option) ? KeyShortcut.option : 0)
            | (f.contains(.shift) ? KeyShortcut.shift : 0) | (f.contains(.command) ? KeyShortcut.command : 0)
    }
}
