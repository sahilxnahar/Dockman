import AppKit
import ConfigKit

/// Geometry and open/close rules for the notch shelf, kept free of screens and events so tests can drive them.
enum NotchShelfLogic {
    static let expandedSize = NSSize(width: 420, height: 260)   // room for about three shelf rows
    /// Width of the stand-in hotspot on displays without a notch (opt-in); its height is the menu bar's.
    static let fakeWidth: CGFloat = 200
    static let openDelay: TimeInterval = 0.25
    static let closeDelay: TimeInterval = 0.4

    /// The camera housing on a display, from its frame, `safeAreaInsets.top` and the widths of
    /// `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` (only widths are used, so the areas'
    /// coordinate space doesn't matter). Nil when the display has no notch.
    static func notchRect(frame: NSRect, topInset: CGFloat, leftWidth: CGFloat?, rightWidth: CGFloat?) -> NSRect? {
        guard topInset > 0, let l = leftWidth, let r = rightWidth else { return nil }
        let width = frame.width - l - r
        guard width > 0 else { return nil }
        return NSRect(x: frame.minX + l, y: frame.maxY - topInset, width: width, height: topInset)
    }

    /// Where the pointer opens the shelf on a display: its notch, or (if allowed) a fake one at the top
    /// centre exactly as tall as that display's menu bar. None when the menu bar auto-hides (height 0).
    static func hotspot(frame: NSRect, visibleFrame: NSRect, notch: NSRect?, allowFake: Bool) -> NSRect? {
        if let notch { return notch }
        let menuBar = frame.maxY - visibleFrame.maxY
        guard allowFake, menuBar > 0 else { return nil }
        return NSRect(x: frame.midX - fakeWidth / 2, y: frame.maxY - menuBar, width: fakeWidth, height: menuBar)
    }

    /// Inclusive on every side: at the very top of a display the pointer sits on `maxY`.
    static func contains(_ r: NSRect, _ p: NSPoint) -> Bool {
        p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY
    }

    static func hotspot(containing p: NSPoint, in spots: [NSRect]) -> NSRect? {
        spots.first { contains($0, p) }
    }

    /// The open panel's frame: hangs from the top of the screen, centred on the hotspot, kept on the screen.
    /// Only its neck and body (see `shape`) are drawn and take clicks.
    static func expandedFrame(around spot: NSRect, in screen: NSRect) -> NSRect {
        let w = min(expandedSize.width, screen.width)
        let x = max(screen.minX, min(spot.midX - w / 2, screen.maxX - w))
        return NSRect(x: x, y: screen.maxY - expandedSize.height, width: w, height: expandedSize.height)
    }

    /// The drawn, clickable parts of an open panel: a notch-wide neck in the menu-bar band (the hotspot's
    /// height) and the body below the menu bar. The rest of the band stays clear for the status items.
    static func shape(panel: NSRect, spot: NSRect) -> (neck: NSRect, body: NSRect) {
        let band = min(spot.height, panel.height)
        let neck = NSRect(x: spot.minX, y: panel.maxY - band, width: spot.width, height: band).intersection(panel)
        let body = NSRect(x: panel.minX, y: panel.minY, width: panel.width, height: panel.height - band)
        return (neck.isNull ? .zero : neck, body)
    }

    /// Whether `p` is over the panel's neck or body; the menu-bar band beside the neck counts as off it.
    static func inShape(_ p: NSPoint, panel: NSRect, spot: NSRect) -> Bool {
        let s = shape(panel: panel, spot: spot)
        return (s.neck.width > 0 && contains(s.neck, p)) || (s.body.height > 0 && contains(s.body, p))
    }

    /// Detects a file drag while querying the (cross-process) drag pasteboard at most once per drag:
    /// on the first drag event inside a hotspot after each mouse-down / mouse-up.
    struct DragProbe {
        private(set) var checked = false
        private(set) var fileDrag = false
        var lastCount: Int

        mutating func reset() { checked = false; fileDrag = false }

        /// `count` and `hasFiles` read the drag pasteboard; neither runs again until `reset()`.
        mutating func probe(count: () -> Int, hasFiles: () -> Bool) -> Bool {
            guard !checked else { return fileDrag }
            checked = true
            let c = count()
            // An unchanged count means no new drag session (e.g. a window drag), so stale files don't count.
            fileDrag = c != lastCount && hasFiles()
            lastCount = c
            return fileDrag
        }
    }

    enum Action: Equatable { case openNow, startDwell, cancelDwell, keep, closeSoon }

    /// What the shelf should do for the pointer now. A file drag onto the notch opens at once;
    /// a plain hover waits `openDelay`. Once open, the hotspot or the panel keeps it open.
    static func decide(isOpen: Bool, inHotspot: Bool, overPanel: Bool, fileDrag: Bool) -> Action {
        guard isOpen else { return inHotspot ? (fileDrag ? .openNow : .startDwell) : .cancelDwell }
        return inHotspot || overPanel ? .keep : .closeSoon
    }
}

/// Hovering the camera notch (or dragging files onto it) grows it into a black panel holding
/// the Shelf and a time/battery/next-event row.
///
/// Energy: while enabled, one global monitor (mouseMoved, mouse down/up, drags) doing a rect check
/// against cached hotspots; the drag pasteboard is read at most once per drag, and the next calendar
/// event is fetched off the main thread. No timers except the short open/close delays.
/// Off, or with no hotspot on any display, it installs nothing.
public final class NotchShelf: NSObject {
    private typealias L = NotchShelfLogic
    private var prefs = NotchShelfPrefs()
    private var monitor: Any?
    private var keyMonitors: [Any] = []
    private var screenObserver: NSObjectProtocol?
    private var spots: [(spot: NSRect, screen: NSRect)] = []
    private var drag = L.DragProbe(lastCount: NSPasteboard(name: .drag).changeCount)
    private var fileDrag: Bool { drag.fileDrag }
    private let events = NextEventCache()
    private var openTimer: Timer?
    private var closeTimer: Timer?
    private var panel: NSPanel?
    private var shelfView: NotchShelfView?
    private var closing = false
    private var generation = 0
    private var openSpot = NSRect.zero

    public override init() { super.init() }

    /// Start (or restart) with `prefs`; a disabled shelf installs nothing.
    public func start(_ prefs: NotchShelfPrefs) {
        stop()
        self.prefs = prefs
        guard prefs.enabled else { return }
        events.onChange = { [weak self] in self?.shelfView?.updateInfo(event: $0) }
        events.start()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in self?.refreshSpots() }
        refreshSpots()
    }

    public func stop() {
        screenObserver.map(NotificationCenter.default.removeObserver)
        screenObserver = nil
        removeMonitor()
        removeKeyMonitors()
        openTimer?.invalidate(); openTimer = nil
        closeTimer?.invalidate(); closeTimer = nil
        drag.reset()
        events.stop()
        panel?.orderOut(nil)
        panel = nil
        shelfView = nil
    }

    private func refreshSpots() {
        spots = NSScreen.screens.compactMap { s in
            let notch = L.notchRect(frame: s.frame, topInset: s.safeAreaInsets.top,
                                    leftWidth: s.auxiliaryTopLeftArea?.width, rightWidth: s.auxiliaryTopRightArea?.width)
            return L.hotspot(frame: s.frame, visibleFrame: s.visibleFrame, notch: notch,
                             allowFake: prefs.showWithoutNotch).map { ($0, s.frame) }
        }
        if spots.isEmpty { removeMonitor(); if isOpen { close() }; return }
        guard monitor == nil else { return }
        drag = L.DragProbe(lastCount: NSPasteboard(name: .drag).changeCount)
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] in
            self?.handle($0)
        }
    }

    private func removeMonitor() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    private var isOpen: Bool { (panel?.isVisible ?? false) && !closing }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            drag.reset()
        case .leftMouseDragged:
            if !drag.checked {
                // Only a drag over a notch can open the shelf, and by then the drag session has started.
                guard currentSpot() != nil else { return }
                let pb = NSPasteboard(name: .drag)
                _ = drag.probe(count: { pb.changeCount },
                               hasFiles: { pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) })
            }
            guard fileDrag else { return }
            evaluate()
        case .leftMouseUp:
            let wasFileDrag = fileDrag
            drag.reset()
            if wasFileDrag { evaluate() }
        default:
            evaluate()
        }
    }

    private func currentSpot() -> NSRect? { L.hotspot(containing: NSEvent.mouseLocation, in: spots.map(\.spot)) }
    private func overPanel() -> Bool {
        isOpen && (panel.map { L.inShape(NSEvent.mouseLocation, panel: $0.frame, spot: openSpot) } ?? false)
    }

    /// Re-check the rules against the pointer now.
    func evaluate() {
        let spot = currentSpot()
        switch L.decide(isOpen: isOpen, inHotspot: spot != nil, overPanel: overPanel(), fileDrag: fileDrag) {
        case .openNow: if let spot { open(at: spot) }
        case .startDwell:
            guard openTimer == nil else { return }
            openTimer = Timer.scheduledTimer(withTimeInterval: L.openDelay, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.openTimer = nil
                if let spot = self.currentSpot() { self.open(at: spot) }
            }
        case .cancelDwell: openTimer?.invalidate(); openTimer = nil
        case .keep: closeTimer?.invalidate(); closeTimer = nil
        case .closeSoon:
            guard closeTimer == nil else { return }
            closeTimer = Timer.scheduledTimer(withTimeInterval: L.closeDelay, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.closeTimer = nil
                if L.decide(isOpen: self.isOpen, inHotspot: self.currentSpot() != nil, overPanel: self.overPanel(),
                            fileDrag: self.fileDrag) == .closeSoon { self.close() }
            }
        }
    }

    // MARK: Panel

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Above the menu bar and its extras; it only exists on screen while open.
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.setAccessibilityLabel("Notch shelf")
        let view = NotchShelfView()
        view.onPointerChange = { [weak self] in self?.evaluate() }
        p.contentView = view
        shelfView = view
        return p
    }

    private func open(at spot: NSRect) {
        openTimer?.invalidate(); openTimer = nil
        closeTimer?.invalidate(); closeTimer = nil
        guard !isOpen, let screen = spots.first(where: { $0.spot == spot })?.screen else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        openSpot = spot
        shelfView?.spot = spot
        shelfView?.reload(event: events.line())
        generation += 1
        closing = false
        let target = L.expandedFrame(around: spot, in: screen)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible {
            panel.setFrame(reduceMotion ? target : spot, display: false)
            panel.alphaValue = reduceMotion ? 0 : 1
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.15 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)   // quick out, soft landing
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        installKeyMonitors()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: "Notch shelf", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func close() {
        guard let panel, isOpen else { return }
        removeKeyMonitors()
        closing = true
        generation += 1
        let token = generation
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduceMotion ? 0.15 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if reduceMotion { panel.animator().alphaValue = 0 } else { panel.animator().setFrame(openSpot, display: true) }
        }, completionHandler: { [weak self] in
            guard let self, self.generation == token else { return }   // opened again meanwhile
            panel.orderOut(nil)
            self.closing = false
        })
    }

    /// Esc closes. The global monitor sees keys only with Accessibility trust; the local one covers the panel being key.
    private func installKeyMonitors() {
        guard keyMonitors.isEmpty else { return }
        let escape: (NSEvent) -> Bool = { [weak self] e in
            guard e.keyCode == 53, let self, self.isOpen else { return false }
            self.close()
            return true
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { _ = escape($0) }) { keyMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { escape($0) ? nil : $0 }) { keyMonitors.append(l) }
    }

    private func removeKeyMonitors() {
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors.removeAll()
    }
}
