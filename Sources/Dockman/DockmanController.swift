import AppKit
import Combine
import ServiceManagement
import SpacesKit
import ConfigKit
import DockKit

/// App-level coordinator: owns the config, the SkyLight service, the Space
/// monitor, and one `DockController` per Dock. Reconciles everything on any
/// Space/display change (docs/03 §4). Observable so the SwiftUI Settings UI updates.
final class DockmanController: ObservableObject {
    let store: ConfigStore
    @Published var config: Config
    let spaces = SkyLightSpacesService()
    let monitor: SpaceMonitor
    let activity = AppActivityMonitor()

    private(set) var controllers: [UUID: DockController] = [:]
    private var mouseMonitors: [Any] = []
    var intellihideTimer: Timer?
    let hotKeys = HotKeys()
    let focus = FocusMonitor()
    private let mirror = SystemDockMirror()
    var registeredHotkeys: [Int: UUID] = [:]
    /// The shortcuts last handed to macOS; nil until the first registration.
    var registeredShortcuts: ShortcutPrefs?
    var switcherRegistered = false
    /// True while Settings records a new shortcut, so pressing the old one doesn't fire it.
    var shortcutsPaused = false
    /// Shortcuts macOS refused because another app already holds them.
    var refusedShortcuts: Set<ShortcutPrefs.Name> = []
    /// App shortcuts macOS refused (taken by another app or by ⌃⌘1–9 "Open Dock item").
    var refusedAppShortcuts: Set<String> = []
    private var focusedDock: UUID?
    /// Undo/redo history of dock layouts (items, docks added/removed), newest last.
    var undoStack: [UndoSnapshot] = []
    var redoStack: [UndoSnapshot] = []
    var lastUndoRecord = Date.distantPast
    /// The frontmost app other than Dockman itself, for app-triggered docks.
    private(set) var frontAppPath: String?
    /// Dock IDs whose bound Space was deleted and are currently parked (AC-4).
    private(set) var orphanedDockIDs: Set<UUID> = []
    /// Fired after config/topology changes so UI (status item) can refresh.
    var onStateChanged: (() -> Void)?

    /// `store` is swapped only by the self-test, which must never read or write the user's config.
    init(store: ConfigStore = ConfigStore()) {
        self.store = store
        config = store.load()
        monitor = SpaceMonitor(service: spaces)
    }

    func start() {
        monitor.onChange = { [weak self] in self?.reconcileAll(); self?.refreshTaskbar() }
        monitor.start()
        activity.onChange = { [weak self] in self?.refreshActivity(); self?.refreshTaskbar(); self?.checkCoveredDisplays(); self?.checkIntellihide(); self?.checkWindowCounts() }
        TaskbarWindows.onChange = { [weak self] in self?.refreshActivity() }
        activity.start()
        frontAppPath = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
        focus.onChange = { [weak self] in self?.reconcileAll() }
        focus.start()
        mirror.onChange = { [weak self] in self?.syncMirroredDocks() }
        mirror.start()
        syncMirroredDocks()
        // Re-render when the user changes Reduce Transparency / Reduce Motion etc.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.reconcileAll() }
        syncLoginItem()
        syncSystemDock()
        reconcileAll()
        // The system Dock posts no notification when a badge changes, so re-read it on a
        // slow, coalesced timer (one small accessibility query; skipped without permission).
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.refreshBadges() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        badgeTimer = timer
        refreshBadges()
        DownloadProgress.onChange = { [weak self] in self?.refreshActivity() }
        NotificationCenter.default.addObserver(forName: ConditionMonitor.didChange, object: nil, queue: .main) { [weak self] _ in self?.refreshActivity() }
        DownloadProgress.start()
        let minimizedTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshMinimized()
            self?.refreshTaskbar()
            self?.checkCoveredDisplays()
            self?.checkWindowCounts()
            // Granting Accessibility posts nothing, so pick it up here and claim Option-Tab then.
            if let self, AXIsProcessTrusted() != self.switcherRegistered { self.updateHotkeys() }
        }
        minimizedTimer.tolerance = 0.5
        RunLoop.main.add(minimizedTimer, forMode: .common)
        self.minimizedTimer = minimizedTimer
        // A window can't be pictured once minimised, so picture an app's windows as it goes to the background.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let self, self.config.docks.contains(where: { $0.mirrorsSystemDock && $0.enabled }),
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MacDockExtras.snapshot(app)
        }
    }

    private var badgeTimer: Timer?
    private var minimizedTimer: Timer?
    private var coveredDisplays: Set<String> = []

    /// A game or player filling the screen without macOS full screen posts nothing, so this rides
    /// app switches and the 2-second timer. Only all-desktops Docks hide there, so only they ask.
    private func checkCoveredDisplays() {
        let covered = config.docks.contains { $0.enabled && $0.binding.mode == .allSpaces && !$0.behavior.showOverFullscreen }
            ? CoveredDisplays.current() : []
        guard covered != coveredDisplays else { return }
        coveredDisplays = covered
        reconcileAll()
    }

    /// Minimised windows post no workspace notification, so a synced Dock checks for them
    /// every couple of seconds, off the main thread.
    private func refreshMinimized() {
        guard config.docks.contains(where: { $0.mirrorsSystemDock && $0.enabled }) else { return }
        MacDockExtras.refreshMinimized { [weak self] in self?.refreshActivity() }
    }

    /// Window titles, focus and minimising post no workspace notification, so taskbar Docks
    /// also re-read on the same light timer; nothing is read while no taskbar Dock is on.
    private func refreshTaskbar() {
        guard config.docks.contains(where: { $0.enabled && $0.behavior.taskbar.show == .taskbar && !$0.appearance.edge.isVertical })
        else { return }
        TaskbarWindows.refresh()
    }

    private func refreshBadges() {
        // Rides this slow timer so the clipboard/condition polls stop soon after their last user leaves.
        DockWidgets.syncClipboardWatch(docks: config.docks)
        ConditionMonitor.sync(docks: config.docks)
        guard AXIsProcessTrusted(), config.docks.contains(where: { $0.enabled && ($0.items.contains { $0.appPath != nil } || $0.items.contains(.runningAppsZone)) })
        else { return }
        DockBadges.refresh { [weak self] badges in
            guard let self, badges != DockBadges.current else { return }
            DockBadges.current = badges
            self.refreshActivity()
        }
    }

    // MARK: - Launch at login (SMAppService)

    var isLoginItemEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Re-assert the saved preference against the actual system state on launch.
    private func syncLoginItem() {
        let status = SMAppService.mainApp.status
        NSLog("Dockman: login-item status = \(status.rawValue) (pref=\(config.global.launchAtLogin))")
        if config.global.launchAtLogin, status != .enabled {
            try? SMAppService.mainApp.register()
        } else if !config.global.launchAtLogin, status == .enabled {
            try? SMAppService.mainApp.unregister()
        }
    }

    func toggleLaunchAtLogin() {
        let enable = !isLoginItemEnabled
        do {
            if enable { try SMAppService.mainApp.register() }
            else      { try SMAppService.mainApp.unregister() }
            config.global.launchAtLogin = enable
            try? store.save(config)
        } catch {
            NSLog("Dockman: login-item toggle failed: \(error.localizedDescription)")
            // requiresApproval → point the user to System Settings.
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
        onStateChanged?()
    }

    func stop() {
        monitor.stop()
        activity.stop()
        badgeTimer?.invalidate()
        minimizedTimer?.invalidate()
        focus.stop()
        mirror.stop()
        mouseMonitors.forEach { NSEvent.removeMonitor($0) }
        mouseMonitors.removeAll()
        controllers.values.forEach { $0.teardown() }
        controllers.removeAll()
    }

    /// Running apps changed → update indicators/zone without re-pinning.
    func refreshActivity() {
        // App-triggered docks: re-pin only when the frontmost app actually changed.
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier, front?.bundleURL?.path != frontAppPath {
            frontAppPath = front?.bundleURL?.path
            if config.docks.contains(where: { !$0.showForApps.isEmpty }) { reconcileAll(); return }
        }
        // Render with the last known badges; the async read re-renders only if they changed.
        if AXIsProcessTrusted() { refreshBadges() } else { DockBadges.current = [:] }
        let running = activity.snapshot()
        controllers.values.forEach { $0.refreshItems(running: running) }
    }

    // MARK: - Reconcile

    func reconcileAll() {
        DockAccess.prefs = config.global.access
        let topology = monitor.topology
        let running = activity.snapshot()
        for dock in config.docks {
            let controller = controllers[dock.id] ?? makeController(for: dock)
            // Focus-gated docks stay hidden (not disabled in the saved config) while none of their modes is on.
            var runtime = dock
            if !dock.focusModes.isEmpty, focus.activeModeNames.isDisjoint(with: dock.focusModes) { runtime.enabled = false }
            if !dock.showForApps.isEmpty, !dock.showForApps.contains(frontAppPath ?? "") { runtime.enabled = false }
            controller.update(model: runtime)
            controller.appPrefs = config.apps
            controller.coveredDisplays = coveredDisplays
            controller.reconcile(topology: topology, running: running)
        }
        // Tear down controllers whose dock was removed.
        for (id, controller) in controllers where !config.docks.contains(where: { $0.id == id }) {
            controller.teardown()
            controllers[id] = nil
        }
        orphanedDockIDs = Set(controllers.compactMap { $0.value.isOrphaned ? $0.key : nil })
        updateMouseMonitoring()
        updateHotkeys()
        DockWidgets.syncClipboardWatch(docks: config.docks)
        ConditionMonitor.sync(docks: config.docks)
        onStateChanged?()
    }

    /// The focus shortcut / Tab: move keyboard focus to the next dock showing on this desktop.
    func focusNextDock() {
        let order = config.docks.map(\.id)
        let start = focusedDock.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        for offset in 0..<order.count {
            let id = order[(start + offset) % order.count]
            if controllers[id]?.beginKeyboardFocus() == true { focusedDock = id; return }
        }
        NSSound.beep()                      // no dock visible here
    }

    /// The search shortcut: type-to-launch over every dock's items plus installed apps.
    func openSearch() {
        SearchPanel.shared.show(dockItems: config.docks.flatMap { $0.items.compactMap(\.path) })
    }

    /// Give `digit` to `id`, taking it away from any other dock that had it.
    func setHotkey(_ id: UUID, _ digit: Int?) {
        if let digit {
            for i in config.docks.indices where config.docks[i].behavior.hotkeyDigit == digit {
                config.docks[i].behavior.hotkeyDigit = nil
            }
        }
        mutate(id) { $0.behavior.hotkeyDigit = digit }
    }
    /// True once per install: the caller shows the welcome guide.
    func takeOnboardingTurn() -> Bool {
        guard !config.global.onboardingShown else { return false }
        config.global.onboardingShown = true
        try? store.save(config)
        return true
    }

    /// Save one app's preferences and re-render every dock (they share per-app settings).
    func setAppPrefs(_ appPath: String, _ prefs: AppPrefs) {
        config.apps[appPath] = prefs == AppPrefs() ? nil : prefs
        try? store.save(config)
        let running = activity.snapshot()
        controllers.values.forEach { $0.appPrefs = config.apps; $0.refreshItems(running: running) }
        onStateChanged?()
    }

    func setAccess(_ change: (inout AccessPrefs) -> Void) {
        change(&config.global.access)
        persistAndReconcile()
    }

    func setShowForApps(_ id: UUID, _ paths: [String]) {
        mutate(id) { $0.showForApps = paths }
    }


    func setMirrorsSystemDock(_ id: UUID, _ on: Bool) {
        mutate(id) { $0.mirrorsSystemDock = on }
        if on { syncMirroredDocks() }
    }

    /// A new dock that copies the macOS Dock, shown on every desktop; pick its screens in Settings.
    func newSystemDockCopy() {
        config.docks.append(makeMacDockCopy(name: "macOS Dock Copy"))
        persistAndReconcile()
    }

    /// Copy the macOS Dock's current layout into every mirroring dock that differs.
    func syncMirroredDocks() {
        guard config.docks.contains(where: \.mirrorsSystemDock) else { return }
        MacDockExtras.recentApps = SystemDockMirror.recentApps()
        let fresh = SystemDockMirror.items()
        let freshApps = MacDockPrefs.pinnedApps(fresh)
        var changed = false
        // Apps pinned or unpinned outside Dockman also update undo history and profiles, so
        // restoring one never writes an outdated app list back to the macOS Dock.
        if let known = SystemDockMirror.lastKnownApps {
            let outside = MacDockPrefs.externalChanges(known: known, fresh: freshApps)
            changed = foldOutsideAppChanges(added: outside.added, removed: outside.removed)
        }
        SystemDockMirror.lastKnownApps = freshApps
        // Folders and files taken off the macOS Dock since the last read leave the synced Dock too.
        let freshOthers = MacDockPrefs.otherPaths(fresh)
        let vanished = Set(SystemDockMirror.lastKnownOthers ?? []).subtracting(freshOthers)
        SystemDockMirror.lastKnownOthers = freshOthers
        // Merge, don't overwrite: folders, files and widgets added on the synced Dock stay.
        for i in config.docks.indices where config.docks[i].mirrorsSystemDock {
            let merged = MacDockPrefs.merge(config.docks[i].items, fresh: fresh,
                                            removed: SystemDockMirror.removedPaths, vanished: vanished)
            guard merged != config.docks[i].items else { continue }
            config.docks[i].items = merged
            changed = true
        }
        if changed { persistAndReconcile() } else { refreshActivity() }
    }


    // MARK: - Auto-hide cursor tracking

    /// Run the global/local mouse monitors only while some Dock uses auto-hide.
    private func updateMouseMonitoring() {
        let needed = config.docks.contains { $0.enabled && $0.behavior.autoHide && !$0.appearance.floating }
        if needed && mouseMonitors.isEmpty {
            let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                self?.dispatchMouseMove(event)
            }
            let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                self?.dispatchMouseMove(event); return event
            }
            mouseMonitors = [global, local].compactMap { $0 }
        } else if !needed {
            mouseMonitors.forEach { NSEvent.removeMonitor($0) }
            mouseMonitors.removeAll()
        }
        checkIntellihide()
    }

    private func dispatchMouseMove(_ event: NSEvent) {
        let location = NSEvent.mouseLocation
        controllers.values.forEach { $0.handleMouseMoved(location, dx: event.deltaX, dy: event.deltaY) }
    }

    // MARK: - Hide system Dock (docs/05 R-17)

    func setHideSystemDock(_ on: Bool) {
        guard config.global.hideSystemDock != on else { return }
        if on {
            config.global.priorDockAutohide = SystemDock.autohide
            SystemDock.hide(priorAutohide: config.global.priorDockAutohide ?? false)
        } else {
            SystemDock.restore(priorAutohide: config.global.priorDockAutohide ?? false)
            config.global.priorDockAutohide = nil
        }
        config.global.hideSystemDock = on
        try? store.save(config)
        onStateChanged?()
    }

    private func syncSystemDock() {
        if config.global.hideSystemDock {
            SystemDock.hide(priorAutohide: config.global.priorDockAutohide ?? false)
        } else if SystemDock.looksHiddenByDockman {
            // Dockman died while hiding the Dock (crash, force-quit): put it back now.
            SystemDock.restore(priorAutohide: config.global.priorDockAutohide ?? false)
        }
    }

    func persistAndReconcile() {
        // Never leave the user without a Dock: Replace with no Dockman Dock on brings the macOS Dock back.
        if config.global.mode == .replace, !config.docks.contains(where: \.enabled) {
            return setMode(.addOn, recording: false)   // persists, reconciles and unhides the macOS Dock itself
        }
        try? store.save(config)
        reconcileAll()
    }

    // MARK: - Controllers & item edits

    private func makeController(for dock: DockModel) -> DockController {
        let controller = DockController(model: dock, spaces: spaces)
        let id = dock.id
        controller.onModelEdited = { [weak self] edited in self?.updateDockFromDock(id, edited) }
        controller.onActionCommand = { [weak self] action in self?.runActionCommand(action) }
        controller.onFocusNextDock = { [weak self] in self?.focusNextDock() }
        controller.onAppPrefsEdited = { [weak self] path, prefs in self?.setAppPrefs(path, prefs) }
        controllers[id] = controller
        return controller
    }

    /// Persist an item edit (drag/drop/remove/keep). The Dock already re-rendered;
    /// no window re-pin is required.
    func updateDockItems(_ id: UUID, _ items: [DockItem]) {
        guard let index = config.docks.firstIndex(where: { $0.id == id }) else { return }
        if config.docks[index].items != items { recordUndo() }
        config.docks[index].items = items
        config.docks[index].pruneItemConditions()
        ConditionMonitor.sync(docks: config.docks)
        try? store.save(config)
        onStateChanged?()
    }

    /// Persist an edit made on the dock itself (items, custom icons, collapse, floating
    /// position). The Dock already re-rendered, so no re-pin is needed.
    private func updateDockFromDock(_ id: UUID, _ edited: DockModel) {
        guard let index = config.docks.firstIndex(where: { $0.id == id }) else { return }
        var edited = edited
        edited.pruneItemConditions()   // a removed item's condition mustn't hide it when re-added
        if config.docks[index].items != edited.items || config.docks[index].customIcons != edited.customIcons
            || config.docks[index].itemConditions != edited.itemConditions {
            recordUndo()
        }
        pushMirrorEdits(from: config.docks[index], to: edited)
        config.docks[index].items = edited.items
        config.docks[index].customIcons = edited.customIcons
        config.docks[index].itemConditions = edited.itemConditions
        config.docks[index].unreadConditions = edited.unreadConditions
        ConditionMonitor.sync(docks: config.docks)
        config.docks[index].behavior.collapsed = edited.behavior.collapsed
        config.docks[index].appearance.floatX = edited.appearance.floatX
        config.docks[index].appearance.floatY = edited.appearance.floatY
        try? store.save(config)
        onStateChanged?()
    }

    // MARK: - Commands (URL scheme + action items)

    func handle(_ command: DockmanURL.Command) {
        switch command {
        case .toggle(let name):
            if let id = dockID(named: name) { toggleDock(id) }
        case .pin(let name):
            if let id = dockID(named: name) { pinDockHere(id) }
        case .show(let name):
            if let id = dockID(named: name), let i = index(of: id), !config.docks[i].enabled { toggleDock(id) }
        case .hide(let name):
            if let id = dockID(named: name), let i = index(of: id), config.docks[i].enabled { toggleDock(id) }
        case .open(let name, let n):
            if let id = dockID(named: name), controllers[id]?.openItem(number: n) != true { NSSound.beep() }
        case .search:
            openSearch()
        case .settings:
            break   // window-level; AppDelegate opens it
        }
    }

    private func runActionCommand(_ action: DockAction) {
        guard let url = URL(string: action.value), let command = DockmanURL.parse(url) else { return }
        // Action items can come from an imported Dock, so they get the same Replace-mode guard as links.
        let target = command.dock.flatMap { dockID(named: $0) }.flatMap { dock($0) }
        guard DockmanURL.allowsExternal(command, targetMirrorsSystemDock: target?.mirrorsSystemDock ?? false,
                                        replaceMode: config.global.mode == .replace) else { NSSound.beep(); return }
        handle(command)
    }

    func describeItem(dock id: UUID, number: Int) -> String? { controllers[id]?.describeItem(number: number) }

    func dockID(named name: String) -> UUID? {
        config.docks.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.id
    }
    func index(of id: UUID) -> Int? { config.docks.firstIndex(where: { $0.id == id }) }

    // MARK: - Defaults

    func makeDefaultDock(name: String) -> DockModel {
        let candidates = [
            "/System/Library/CoreServices/Finder.app",
            "/Applications/Safari.app",
            "/System/Applications/Notes.app",
            "/System/Applications/System Settings.app",
            "/System/Applications/Utilities/Terminal.app",
        ]
        var items: [DockItem] = candidates
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { .app(bundlePath: $0, label: nil) }
        if items.isEmpty {
            items = [.app(bundlePath: "/System/Library/CoreServices/Finder.app", label: nil)]
        }
        // Show currently-running apps (not already pinned) after a divider — like the
        // system Dock's running-apps area. This is what makes open apps appear.
        items.append(.separator)
        items.append(.runningAppsZone)

        let binding = currentSpaceRef().map { Binding(mode: .spaces, spaces: [$0]) } ?? .allSpaces
        return DockModel(id: UUID(), name: name, items: items, binding: binding)
    }
}
