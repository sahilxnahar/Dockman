import AppKit
import SpacesKit
import ConfigKit

/// Owns the on-screen windows for a single `DockModel` (one window per target
/// display) and keeps them pinned to the bound Space(s). Idempotent: `reconcile`
/// can be called on every Space/display change and converges to the desired
/// state (docs/03 §4, docs/05 R-15).
public final class DockController {
    public private(set) var model: DockModel
    private let spaces: SkyLightSpacesService

    var windows: [String: DockPanel] = [:]        // displayUUID -> window
    var views: [String: DockContentView] = [:]

    /// True when the bound Space(s) no longer exist and the Dock is parked on the
    /// current desktop awaiting a re-pin (docs/05 R-3, AC-4).
    public private(set) var isOrphaned = false
    /// Whether we've ever resolved this binding by an EXACT (uuid/id) match this
    /// session. Once true, a later exact miss means the Space was deleted (orphan)
    /// rather than IDs churning at login — so we stop trusting the ordinal fallback.
    private var everResolvedExact = false

    /// User edited the Dock's items via the UI (drag/drop/remove/keep). The app
    /// persists the new model and re-renders.
    public var onModelEdited: ((DockModel) -> Void)?
    /// An action item issued a dockman command (handled at app level).
    public var onActionCommand: ((DockAction) -> Void)?
    /// Per-app preferences (global, shared by all docks) and their edit callback.
    public var appPrefs: [String: AppPrefs] = [:]
    /// Displays a frontmost window fills edge to edge (see `CoveredDisplays`).
    public var coveredDisplays: Set<String> = []
    public var onAppPrefsEdited: ((String, AppPrefs) -> Void)?

    private(set) var lastRunning: [RunningAppInfo] = []

    // Auto-hide state, per display window.
    var revealed: [String: Bool] = [:]
    var hideWork: [String: DispatchWorkItem] = [:]
    var revealWork: [String: DispatchWorkItem] = [:]
    /// Intellihide: displays where a window is in this Dock's way. Pressure built up at the edge.
    var overlapped: Set<String> = []
    /// Attach when touched: displays where a window touches this Dock, so it sits flush.
    var attached: Set<String> = []
    var pressure: [String: CGFloat] = [:]
    /// When a corner last revealed each window: it stays up while the pointer travels to it.
    var cornerRevealedAt: [String: Date] = [:]
    private var floatSave: DispatchWorkItem?
    private var moveObservers: [String: NSObjectProtocol] = [:]

    /// Floating islands have no edge to hide against, so auto-hide is off for them.
    var autoHides: Bool { model.behavior.autoHide && !model.appearance.floating }

    public init(model: DockModel, spaces: SkyLightSpacesService) {
        self.model = model
        self.spaces = spaces
    }

    public func update(model: DockModel) {
        // A changed binding restarts the exact/ordinal heuristic.
        if model.binding != self.model.binding { everResolvedExact = false }
        self.model = model
    }

    /// Re-render items only (running indicators / zone) without re-pinning windows.
    public func refreshItems(running: [RunningAppInfo]) {
        lastRunning = running
        for (uuid, view) in views {
            let frame = screen(for: uuid)?.frame
            configure(view, maxLength: frame.map(maxLength(forScreenFrame:)) ?? .greatestFiniteMagnitude, screenFrame: frame)
        }
        resizeWindowsToFit()
    }

    private func configure(_ view: DockContentView, maxLength maxLen: CGFloat, screenFrame: NSRect?) {
        view.taskbar = model.behavior.taskbar
        view.screenFrame = screenFrame
        view.customIcons = model.customIcons
        view.itemConditions = model.itemConditions
        view.appPrefs = appPrefs
        view.locked = model.appearance.locked
        view.magnifySpread = CGFloat(model.behavior.extras.magnifySpread)
        view.dotPerWindow = model.behavior.extras.dotPerWindow
        view.middleClick = model.behavior.extras.middleClick
        view.groupRunningApps = model.behavior.extras.groupRunningApps
        view.previewTrigger = model.behavior.extras.previewTrigger
        SmartBadges.setEnabled(model.behavior.extras.smartBadges, for: view)
        TrackpadGestures.setEnabled(model.behavior.extras.iconSwipes, for: view)
        view.rows = model.appearance.rows
        view.hoverEffect = model.appearance.hoverEffect
        view.backgroundFill = model.appearance.resolvedFill()
        view.windowPreviews = model.behavior.windowPreviews
        view.launchEffect = model.appearance.launchEffect
        view.motionSpeed = CGFloat(model.appearance.motionSpeed)
        view.collapsed = model.behavior.collapsed
        view.recentApps = model.mirrorsSystemDock ? MacDockExtras.recentApps : []
        view.minimizedWindows = model.mirrorsSystemDock ? MacDockExtras.minimized : []
        view.setAccessibilityLabel("\(model.name) dock")
        // Big targets: never smaller than 64 px.
        let size = DockAccess.prefs.bigTargets ? max(model.appearance.iconSize, 64) : model.appearance.iconSize
        let fitted = DockFit.iconSize(items: model.items, iconSize: CGFloat(size), maxLength: maxLen,
                                      rows: model.appearance.rows, padding: CGFloat(model.appearance.padding),
                                      vertical: model.appearance.edge.isVertical)
        view.configure(items: model.items, iconSize: fitted,
                       running: lastRunning, vertical: model.appearance.edge.isVertical, maxLength: maxLen,
                       style: model.appearance.style, tintHex: model.appearance.tintHex,
                       edge: model.appearance.edge, magnify: model.appearance.magnification,
                       magnifyScale: CGFloat(model.appearance.magnificationScale),
                       padding: CGFloat(model.appearance.padding),
                       cornerRadius: attached.contains { isAttached($0) && views[$0] === view } ? 0 : CGFloat(model.appearance.cornerRadius),
                       backgroundOpacity: CGFloat(model.appearance.backgroundOpacity))
    }

    /// Create/position/pin windows to match `model` against `topology`.
    public func reconcile(topology: SpacesTopology, running: [RunningAppInfo] = []) {
        lastRunning = running
        return reconcileImpl(topology: topology)
    }

    private func reconcileImpl(topology: SpacesTopology) {
        guard model.enabled else { teardown(); return }

        let targetScreens = resolveTargetScreens(NSScreen.screens, spansDisplays: topology.spansDisplays)
        let targetUUIDs = Set(targetScreens.compactMap(Self.uuid(for:)))

        // Drop windows for displays we no longer target.
        for (uuid, panel) in windows where !targetUUIDs.contains(uuid) {
            spaces.unregisterOwnedWindow(CGWindowID(panel.windowNumber))
            panel.orderOut(nil)
            windows[uuid] = nil
            moveObservers.removeValue(forKey: uuid).map(NotificationCenter.default.removeObserver)
            views[uuid] = nil
            // A display unplugged while its Dock was revealed must come back hidden (audit 20).
            revealed[uuid] = nil
            attached.remove(uuid); overlapped.remove(uuid); pressure[uuid] = nil; cornerRevealedAt[uuid] = nil
            hideWork.removeValue(forKey: uuid)?.cancel()
            revealWork.removeValue(forKey: uuid)?.cancel()
        }

        var orphanedThisPass = false
        for screen in targetScreens {
            guard let uuid = Self.uuid(for: screen) else { continue }

            let panel: DockPanel
            let view: DockContentView
            if let existingPanel = windows[uuid], let existingView = views[uuid] {
                panel = existingPanel
                view = existingView
            } else {
                panel = DockPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 80))
                view = DockContentView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
                view.autoresizingMask = [.width, .height]
                wireView(view, uuid: uuid)
                panel.contentView = view
                windows[uuid] = panel
                views[uuid] = view
            }

            configure(view, maxLength: maxLength(forScreenFrame: screen.frame), screenFrame: screen.frame)
            panel.hasShadow = model.appearance.style != .minimal
            let size = view.fittingSize()
            let revealedFrame = Self.frame(for: model.appearance, size: size, screenFrame: screen.frame, attached: isAttached(uuid))
            // Auto-hide fades the window in place (alpha + mouse-transparency) rather
            // than sliding it off-screen — robust across stacked-display layouts where
            // "below the screen" is another display, not empty space.
            panel.setFrame(revealedFrame, display: true)
            panel.reservesScreenSpace = !model.behavior.autoHide && !model.appearance.floating
            if autoHides {
                let shown = revealed[uuid] ?? !hidesWhenIdle(uuid)
                revealed[uuid] = shown
                panel.alphaValue = shown ? 1 : 0
                panel.ignoresMouseEvents = !shown
            } else {
                revealed[uuid] = nil
                hideWork[uuid]?.cancel(); hideWork[uuid] = nil
                panel.alphaValue = 1
                panel.ignoresMouseEvents = false
                panel.contentView?.layer?.sublayerTransform = CATransform3DIdentity
            }
            panel.isMovableByWindowBackground = model.appearance.floating && !model.appearance.locked
            // Behind windows: on the desktop like a widget, so app windows cover it instead of the reverse.
            panel.level = model.appearance.floating && model.behavior.extras.behindWindows
                ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
                : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
            observeFloatingMoves(panel, uuid: uuid)

            // All-spaces docks use the public path; pinned docks omit it.
            if model.binding.mode == .allSpaces {
                panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            } else {
                panel.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
            }

            panel.orderFrontRegardless()
            let wid = CGWindowID(panel.windowNumber)
            spaces.registerOwnedWindow(wid)

            switch model.binding.mode {
            case .spaces:
                // Pin to the resolved Space(s) — own window only, SIP-safe.
                let res = BindingResolver.resolveDetailed(model.binding, topology: topology,
                                                          displayUUID: uuid,
                                                          allowOrdinal: !everResolvedExact)
                if !res.spaceIDs.isEmpty {
                    spaces.set(window: wid, spaces: res.spaceIDs)
                    if res.matchedExactly { everResolvedExact = true }
                } else if !model.binding.spaces.isEmpty {
                    // Orphaned: bound Space(s) gone. Park on the current desktop so the
                    // Dock stays usable; the menu surfaces a one-click re-pin (AC-4).
                    if let park = currentSpaceInfo(displayUUID: uuid, topology: topology)?.id {
                        spaces.move(window: wid, toExactly: park)
                    }
                    orphanedThisPass = true
                }

            case .allSpaces:
                // Visible on every desktop, but hide on fullscreen Spaces unless opted in.
                let type = currentSpaceInfo(displayUUID: uuid, topology: topology)?.type ?? .unknown
                if (type == .fullscreen || coveredDisplays.contains(uuid)) && !model.behavior.showOverFullscreen {
                    panel.orderOut(nil)
                } else {
                    panel.orderFrontRegardless()
                }
            }
        }
        isOrphaned = orphanedThisPass
    }

    public func teardown() {
        for (_, panel) in windows {
            spaces.unregisterOwnedWindow(CGWindowID(panel.windowNumber))
            panel.orderOut(nil)
        }
        hideWork.values.forEach { $0.cancel() }
        hideWork.removeAll()
        revealWork.values.forEach { $0.cancel() }
        revealWork.removeAll()
        moveObservers.values.forEach(NotificationCenter.default.removeObserver)
        moveObservers.removeAll()
        revealed.removeAll(); overlapped.removeAll(); pressure.removeAll(); attached.removeAll(); cornerRevealedAt.removeAll()
        windows.removeAll()
        views.removeAll()
        isOrphaned = false
    }

    // MARK: - Keyboard focus

    public var onFocusNextDock: (() -> Void)?

    /// What `openItem(number:)` would open, chosen the same way.
    public func describeItem(number: Int) -> String? {
        let visible = windows.filter { $0.value.isOnActiveSpace && $0.value.isVisible }
        let mouse = NSEvent.mouseLocation
        let uuid = visible.first(where: { screen(for: $0.key)?.frame.contains(mouse) == true })?.key ?? visible.first?.key
        return uuid.flatMap { views[$0] }?.describeItem(number: number)
    }

    /// Open icon `number` of this Dock on the screen under the cursor, or (unless `underPointerOnly`)
    /// on any screen where it shows.
    @discardableResult
    public func openItem(number: Int, underPointerOnly: Bool = false) -> Bool {
        let visible = windows.filter { $0.value.isOnActiveSpace && $0.value.isVisible }
        let mouse = NSEvent.mouseLocation
        let here = visible.first(where: { screen(for: $0.key)?.frame.contains(mouse) == true })?.key
        let uuid = underPointerOnly ? here : here ?? visible.first?.key
        return uuid.flatMap { views[$0] }?.activateItem(number: number) ?? false
    }

    /// Give this Dock keyboard focus on the screen under the cursor (or any visible one).
    /// Returns false when the Dock isn't showing on the current desktop.
    @discardableResult
    public func beginKeyboardFocus() -> Bool {
        let visible = windows.filter { $0.value.isOnActiveSpace && $0.value.isVisible }
        let mouse = NSEvent.mouseLocation
        guard let (uuid, panel) = visible.first(where: { screen(for: $0.key)?.frame.contains(mouse) == true }) ?? visible.first,
              let view = views[uuid] else { return false }
        if autoHides { reveal(uuid: uuid) }
        panel.allowsKeyboardFocus = true
        panel.makeKeyAndOrderFront(nil)
        view.onKeyboardFocusEnded = { [weak self, weak panel] in
            panel?.allowsKeyboardFocus = false
            if let self, self.autoHides { self.scheduleHide(uuid: uuid) }
        }
        view.onFocusNextDock = { [weak self] in self?.onFocusNextDock?() }
        view.beginKeyboardFocus()
        return true
    }

    /// Floating islands: remember where the user dragged them (as fractions of the
    /// display, so the spot survives resolution changes). Saves once the drag settles.
    private func observeFloatingMoves(_ panel: NSPanel, uuid: String) {
        guard moveObservers[uuid] == nil else { return }
        moveObservers[uuid] = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self, weak panel] _ in
            guard let self, let panel, self.model.appearance.floating else { return }
            // A Dock kept to one display follows a drag onto another display.
            let centre = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            let dropped = NSScreen.screens.first { $0.frame.contains(centre) }
            let newUUID = dropped.flatMap(Self.uuid(for:))
            let switching = newUUID != nil && newUUID != uuid && self.model.binding.displayUUIDs == [uuid]
            guard let f = (switching ? dropped : self.screen(for: uuid))?.frame else { return }
            let x = f.width > panel.frame.width ? (panel.frame.minX - f.minX) / (f.width - panel.frame.width) : 0.5
            let y = f.height > panel.frame.height ? (panel.frame.minY - f.minY) / (f.height - panel.frame.height) : 0.5
            let fx = min(max(Double(x), 0), 1), fy = min(max(Double(y), 0), 1)
            // Our own setFrame lands exactly on the saved spot: ignore it.
            guard switching || abs(fx - self.model.appearance.floatX) > 0.001 || abs(fy - self.model.appearance.floatY) > 0.001 else { return }
            self.floatSave?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                var edited = self.model
                edited.appearance.floatX = fx
                edited.appearance.floatY = fy
                if switching, let newUUID { edited.binding.displayUUIDs = [newUUID] }
                self.model = edited
                self.onModelEdited?(edited)
            }
            self.floatSave = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
    }

    func screen(for uuid: String) -> NSScreen? {
        NSScreen.screens.first { Self.uuid(for: $0) == uuid }
    }

    /// Current Space on a given display, honoring DHSS topology.
    private func currentSpaceInfo(displayUUID: String, topology: SpacesTopology) -> SpaceInfo? {
        if topology.spansDisplays { return topology.displays.first?.currentSpace }
        return topology.displays.first(where: { $0.displayIdentifier == displayUUID })?.currentSpace
    }

    // MARK: - Actions

    private func wireView(_ view: DockContentView, uuid: String) {
        view.onActivateItem = { [weak self] item in self?.activate(item, fromDisplay: uuid) }
        view.onRunAction = { [weak self] action in self?.run(action) }
        view.onSummonApp = { [weak self] path in
            guard let self, let screen = self.screen(for: uuid) else { return }
            AXWindowControl.summon(appPath: path, toScreen: screen)
        }
        view.onItemsChanged = { [weak self] items in
            guard let self else { return }
            var edited = self.model
            edited.items = items
            self.model = edited
            self.onModelEdited?(edited)        // persist upstream
            self.refreshItems(running: self.lastRunning)
        }
        view.onAppPrefsChanged = { [weak self] path, prefs in self?.onAppPrefsEdited?(path, prefs) }
        view.onItemConditionChanged = { [weak self] key, condition in
            guard let self else { return }
            self.model.itemConditions[key] = condition
            self.model.unreadConditions[key] = nil   // the user's choice replaces a newer build's
            self.onModelEdited?(self.model)
            self.refreshItems(running: self.lastRunning)
        }
        view.onToggleCollapsed = { [weak self] in
            guard let self else { return }
            var edited = self.model
            edited.behavior.collapsed.toggle()
            self.model = edited
            self.onModelEdited?(edited)
            self.refreshItems(running: self.lastRunning)
        }
        view.onCustomIconChanged = { [weak self] path, spec in
            guard let self else { return }
            var edited = self.model
            edited.customIcons[path] = spec
            self.model = edited
            self.onModelEdited?(edited)
            self.refreshItems(running: self.lastRunning)
        }
    }

    private func resizeWindowsToFit() {
        for (uuid, view) in views {
            guard let panel = windows[uuid],
                  let screen = NSScreen.screens.first(where: { Self.uuid(for: $0) == uuid }) else { continue }
            panel.setFrame(Self.frame(for: model.appearance, size: view.fittingSize(), screenFrame: screen.frame,
                                      attached: isAttached(uuid)), display: true)
        }
    }

    private func activate(_ item: DockItem, fromDisplay uuid: String) {
        switch item {
        case .app(let path, _):
            // "Summon" mode: bring the app's window to this Dock's screen (Accessibility).
            if model.behavior.summonWindows, let screen = screen(for: uuid) {
                AXWindowControl.summon(appPath: path, toScreen: screen)
                return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true   // the TARGET app activates; Dockman stays an agent
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                               configuration: configuration, completionHandler: nil)
        case .file(let path, _):
            if SyncedFiles.needsConfirmation(path) {   // came from another Mac's synced settings
                guard DockContentView.confirmOpen(path) else { return }
                SyncedFiles.trust(path)
            }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        default:
            break
        }
    }

    private func run(_ action: DockAction) {
        switch action.kind {
        case .openURL:
            if let url = URL(string: action.value) { NSWorkspace.shared.open(url) }
        case .command:
            onActionCommand?(action)
        case .launchApp:
            guard action.value.hasSuffix(".app") else { return }   // only ever opens an app bundle
            let args = action.arguments ?? []
            let key = TrustedLaunches.fingerprint(action)
            // A second click brings back the copy this item started instead of starting another.
            if let running = Self.launchedCopies[key], !running.isTerminated {
                running.unhide(); running.activate(); return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = args
            configuration.createsNewApplicationInstance = !args.isEmpty   // a running copy would ignore new args
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: action.value),
                                               configuration: configuration) { app, _ in
                guard let app, !args.isEmpty else { return }
                DispatchQueue.main.async { Self.launchedCopies[key] = app }
            }
        }
    }

    /// App copies started from a `.launchApp` item, keyed by app + arguments.
    private static var launchedCopies: [String: NSRunningApplication] = [:]

    // MARK: - Geometry helpers

    private func resolveTargetScreens(_ screens: [NSScreen], spansDisplays: Bool) -> [NSScreen] {
        let uuids = screens.map(Self.uuid(for:))
        return Self.targetScreenIndices(uuids: uuids, binding: model.binding, spansDisplays: spansDisplays,
                                        mainIndex: NSScreen.main.flatMap { screens.firstIndex(of: $0) })
            .map { screens[$0] }
    }

    /// Which displays get a window for this Dock (indices into `uuids`).
    /// - The user's display filter applies first.
    /// - A Dock pinned to desktops belongs only on the displays that own them; otherwise
    ///   every other display parks a duplicate onto the pinned desktop. When displays share
    ///   Spaces ("Displays have separate Spaces" off) every desktop spans every display.
    /// - If the owning display is unplugged: one parked Dock on the main screen (or the
    ///   first allowed one), not one per display.
    static func targetScreenIndices(uuids: [String?], binding: Binding, spansDisplays: Bool,
                                    mainIndex: Int?) -> [Int] {
        var allowed = Array(uuids.indices)
        if !binding.displayUUIDs.isEmpty {
            allowed = allowed.filter { uuids[$0].map(binding.displayUUIDs.contains) ?? false }
        }
        // Every chosen display unplugged: one Dock on the main screen rather than none at all.
        if allowed.isEmpty, !uuids.isEmpty { allowed = [mainIndex.flatMap { uuids.indices.contains($0) ? $0 : nil } ?? 0] }
        guard binding.mode == .spaces, !spansDisplays else { return allowed }
        let owners = Set(binding.spaces.compactMap(\.displayUUID))
        guard !owners.isEmpty else { return allowed }
        let owning = allowed.filter { uuids[$0].map(owners.contains) ?? false }
        if !owning.isEmpty { return owning }
        if let main = mainIndex, allowed.contains(main) { return [main] }
        return Array(allowed.prefix(1))
    }

    public static func uuid(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let cf = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, cf) as String?
    }

    /// Max Dock length (along its axis) that fits on a display, leaving edge margins.
    func maxLength(forScreenFrame f: NSRect) -> CGFloat {
        // Keep at least a small clearance on the length axis even when the dock
        // itself sits flush (edgeGap 0) against its screen edge.
        let margin = max(CGFloat(model.appearance.edgeGap), 8)
        return model.appearance.edge.isVertical ? f.height - margin * 2 : f.width - margin * 2
    }
}
