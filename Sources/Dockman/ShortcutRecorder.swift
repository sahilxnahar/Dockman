import AppKit
import Carbon.HIToolbox
import ConfigKit
import SwiftUI

/// Click, then press the new shortcut. Esc cancels, Delete turns the shortcut off. While it
/// records, Dockman lets go of its shortcuts so pressing the old one doesn't fire it.
struct ShortcutRecorder: View {
    /// A named shortcut, or the "open app" shortcut of the app at a bundle path.
    enum Target: Hashable { case named(ShortcutPrefs.Name), app(String) }
    let target: Target
    @ObservedObject var controller: DockmanController
    @State private var recording = false
    @State private var monitor: Any?
    @State private var problem: String?

    init(name: ShortcutPrefs.Name, controller: DockmanController) { self.init(target: .named(name), controller: controller) }
    init(appPath: String, controller: DockmanController) { self.init(target: .app(appPath), controller: controller) }
    init(target: Target, controller: DockmanController) {
        self.target = target
        _controller = ObservedObject(wrappedValue: controller)
    }

    private var prefs: ShortcutPrefs { controller.config.global.shortcuts }
    private var current: KeyShortcut? {
        switch target { case .named(let n): prefs[n]; case .app(let p): prefs.appShortcuts[p] }
    }
    private var title: String {
        switch target { case .named(let n): n.title; case .app(let p): ShortcutPrefs.appName(p) }
    }

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 6) {
                    Button(recording ? "Type shortcut…" : (current?.display ?? "Off")) { recording ? stop() : start() }
                        .frame(minWidth: 110)
                        .accessibilityLabel("\(title) shortcut: \(current?.display ?? "off")")
                        .accessibilityHint("Press to record a new shortcut")
                    if case .app = target {
                        Button("Remove") { set(nil) }
                    } else if current != defaultShortcut {
                        Button("Reset") { set(defaultShortcut) }
                    }
                }
                if let note = problem ?? refusedNote {
                    Text(note).font(.caption).foregroundStyle(.red)
                }
            }
        } label: {
            if case .app(let path) = target { AppLabel(path: path) } else { Text(title) }
        }
        .onDisappear(perform: stop)
        // Closing the window may not fire onDisappear; stop so the key monitor and paused hotkeys don't linger.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if recording, (note.object as? NSWindow)?.identifier == SettingsWindowController.identifier { stop() }
        }
    }

    private var defaultShortcut: KeyShortcut? {
        if case .named(let n) = target { ShortcutPrefs()[n] } else { nil }
    }
    private var refusedNote: String? {
        switch target {
        case .named(let n): controller.refusedShortcuts.contains(n) ? "Another app is using this shortcut." : nil
        case .app(let p): controller.refusedAppShortcuts.contains(p) ? "Taken by another app or by ⌃⌘1–9 \"Open Dock item\"." : nil
        }
    }

    private func set(_ shortcut: KeyShortcut?) {
        switch target {
        case .named(let n): controller.setShortcut(n, shortcut)
        case .app(let p): controller.setAppShortcut(p, shortcut)
        }
    }

    private func conflict(_ shortcut: KeyShortcut) -> String? {
        switch target {
        case .named(let n): prefs.conflict(shortcut, for: n)
        case .app(let p): prefs.conflict(shortcut, forApp: p)
        }
    }

    private func start() {
        problem = nil
        recording = true
        controller.setShortcutsPaused(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil   // swallow the keystroke
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        controller.setShortcutsPaused(false)
    }

    private func handle(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let code = Int(event.keyCode)
        if mods.isEmpty && code == kVK_Escape { stop(); return }
        if mods.isEmpty && (code == kVK_Delete || code == kVK_ForwardDelete) {
            set(nil); stop(); return
        }
        let shortcut = KeyShortcut(keyCode: code, modifiers: DockmanController.carbon(mods),
                                   key: Self.keyName(code: code, characters: event.charactersIgnoringModifiers))
        if let reason = Self.rejection(shortcut, isFunctionKey: Self.functionKeys[code] != nil) {
            problem = reason; NSSound.beep(); return
        }
        if let clash = conflict(shortcut) {
            problem = "\(shortcut.display) is already used for \(clash)."; NSSound.beep(); return
        }
        problem = nil
        set(shortcut)
        stop()
    }

    /// Why `shortcut` can't be used, or nil. Plain keys and Shift-only combos would fire while typing.
    static func rejection(_ shortcut: KeyShortcut, isFunctionKey: Bool) -> String? {
        let strong = KeyShortcut.control | KeyShortcut.option | KeyShortcut.command
        return isFunctionKey || shortcut.modifiers & strong != 0 ? nil : "Use ⌃, ⌥ or ⌘ with the key, or a function key."
    }

    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
    private static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Tab: "Tab", kVK_Return: "↩", kVK_Escape: "Esc", kVK_Delete: "⌫",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
    ]

    static func keyName(code: Int, characters: String?) -> String {
        if let name = named[code] ?? functionKeys[code] { return name }
        let c = (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return c.isEmpty ? "Key \(code)" : c
    }
}

/// An app's icon and name, for app shortcut rows.
struct AppLabel: View {
    let path: String
    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
                .accessibilityHidden(true)
            Text(ShortcutPrefs.appName(path))
        }
    }
}
