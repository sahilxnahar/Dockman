import AppKit
import ConfigKit
import DockKit

/// Watches modifier keys system-wide for the double taps in `ShortcutPrefs.modifierTaps`.
/// Global key monitors need Accessibility, which Dockman already asks for.
final class ModifierTapMonitor {
    static let shared = ModifierTapMonitor()
    private var detector = ModifierTapDetector()
    private var monitors: [Any] = []
    private var taps: [ModifierTap: TapAction] = [:]
    private var perform: ((TapAction) -> Void)?
    private var trusted = AXIsProcessTrusted()
    private var activationObserver: NSObjectProtocol?
    /// Set while a double tap itself toggles Docks, so `forget` leaves its list alone.
    var applying = false
    /// Docks the last "Show/hide all Docks" tap hid, so the next tap brings back just those.
    /// Saved, so a quit while they're hidden can't leave the user with no Dock (see restoreTapHiddenDocks).
    var hiddenDocks: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: "tapHiddenDocks") ?? []).compactMap(UUID.init)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: "tapHiddenDocks") }
    }

    /// Watch for `taps`; an empty map removes every monitor.
    func update(_ taps: [ModifierTap: TapAction], perform: @escaping (TapAction) -> Void) {
        self.taps = taps
        self.perform = perform
        detector = ModifierTapDetector()
        // Monitors added before Accessibility was granted may stay deaf: re-add them when it changes.
        let nowTrusted = AXIsProcessTrusted()
        if nowTrusted != trusted { trusted = nowTrusted; stop() }
        if taps.isEmpty { stop() } else if monitors.isEmpty { start() }
    }

    /// A shortcut the key monitors never see (⌘Tab, Dockman's own hot keys) ends any tap in progress.
    func interrupt() { detector.interrupt() }

    func forget(_ id: UUID) {
        guard !applying, hiddenDocks.contains(id) else { return }
        hiddenDocks.remove(id)
    }

    private func start() {
        let flags: (NSEvent) -> Void = { [weak self] e in
            guard let self, let key = self.detector.flagsChanged(keyCode: Int(e.keyCode), flags: e.modifierFlags.rawValue,
                                                                 at: e.timestamp),
                  let action = self.taps[key] else { return }
            self.perform?(action)
        }
        let interrupt: (NSEvent) -> Void = { [weak self] _ in self?.detector.interrupt() }
        let others: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags),
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { flags($0); return $0 },
            NSEvent.addGlobalMonitorForEvents(matching: others, handler: interrupt),
            NSEvent.addLocalMonitorForEvents(matching: others) { interrupt($0); return $0 },
        ].compactMap { $0 }
        // ⌘Tab is consumed by the system Dock; the app switch it causes is what we can see.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.detector.interrupt() }
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let o = activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        activationObserver = nil
    }
}

extension DockmanController {
    func runTapAction(_ action: TapAction) {
        switch action {
        case .toggleDocks: toggleAllDocks()
        case .search: openSearch()
        case .appsGrid: LaunchGrid.shared.toggle()
        case .radialMenu: openRadialMenu(hold: [])
        }
    }

    /// Hide every showing Dock, or bring back the ones the last call hid (as ⌃⌥digit does per Dock).
    func toggleAllDocks() {
        let tap = ModifierTapMonitor.shared
        tap.applying = true
        defer { tap.applying = false }
        let back = config.docks.filter { tap.hiddenDocks.contains($0.id) && !$0.enabled }.map(\.id)
        tap.hiddenDocks = []
        if !back.isEmpty { back.forEach(toggleDock); return }
        let shown = config.docks.filter(\.enabled).map(\.id)
        tap.hiddenDocks = Set(shown)
        shown.forEach(toggleDock)
    }

    /// Launch: Docks a double tap hid in the last session come back, as the tap only hides them for now.
    func restoreTapHiddenDocks() {
        let tap = ModifierTapMonitor.shared
        tap.applying = true
        defer { tap.applying = false }
        let back = config.docks.filter { tap.hiddenDocks.contains($0.id) && !$0.enabled }.map(\.id)
        tap.hiddenDocks = []
        back.forEach(toggleDock)
    }

    /// The first 8 apps of the Dock under the pointer (else the first enabled Dock) around the pointer.
    func openRadialMenu(hold: NSEvent.ModifierFlags) {
        if RadialMenu.shared.isOpen { RadialMenu.shared.close(); return }
        let apps = RadialMenu.appsUnderPointer()
            ?? config.docks.first(where: \.enabled).map { $0.items.compactMap(\.appPath) } ?? []
        RadialMenu.shared.show(apps: apps, holdModifiers: hold) { path in
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if error != nil { DispatchQueue.main.async { NSSound.beep() } }
            }
        }
    }

    func setModifierTap(_ key: ModifierTap?, for action: TapAction) {
        if key != nil, !AXIsProcessTrusted() { AXWindowControl.requestTrust() }   // global key monitors need it
        config.global.shortcuts.setTap(key, for: action)
        persistAndReconcile()
    }
}
