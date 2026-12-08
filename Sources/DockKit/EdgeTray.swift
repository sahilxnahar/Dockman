import AppKit
import ConfigKit

/// Geometry and show/hide rules for the edge tray, kept free of screens and events so tests can drive them.
enum EdgeTrayLogic {
    /// How close (points) the pointer must come to the edge.
    static let threshold: CGFloat = 2
    static let width: CGFloat = 280
    static let margin: CGFloat = 8

    /// The screen frame whose `edge` the pointer touches, or nil. A side shared with another
    /// display at that height is a seam the pointer can cross, not an edge.
    static func screen(touching edge: TrayPrefs.Edge, at p: NSPoint, screens: [NSRect]) -> NSRect? {
        screens.first { f in
            guard p.y >= f.minY, p.y <= f.maxY else { return false }
            // The pointer's last column on the right is maxX - 1.
            let near = edge == .right ? (p.x <= f.maxX && p.x >= f.maxX - 1 - threshold)
                                      : (p.x >= f.minX && p.x <= f.minX + threshold)
            guard near else { return false }
            let beyond = NSPoint(x: edge == .right ? f.maxX + 1 : f.minX - 1, y: p.y)
            return !screens.contains { $0 != f && $0.contains(beyond) }
        }
    }

    /// The tray's frame on a screen: a slim column against the edge, full height minus margins.
    static func trayFrame(in visible: NSRect, edge: TrayPrefs.Edge) -> NSRect {
        let x = edge == .right ? visible.maxX - width - margin : visible.minX + margin
        return NSRect(x: x, y: visible.minY + margin, width: width, height: visible.height - 2 * margin)
    }

    enum Action: Equatable { case none, show, keep, hideSoon }

    /// What the tray should do now. `hoverReveal` is the "show when the pointer rests at the edge" option.
    static func decide(visible: Bool, fileDrag: Bool, atEdge: Bool, overTray: Bool,
                       hasItems: Bool, hoverReveal: Bool) -> Action {
        guard visible else { return fileDrag && atEdge ? .show : .none }
        if fileDrag && (atEdge || overTray) { return .keep }
        if !fileDrag && overTray && (hasItems || hoverReveal) { return .keep }
        if !fileDrag && atEdge && hoverReveal { return .keep }
        return .hideSoon
    }
}

/// A file tray that slides in at a screen edge while files are dragged there. It shows and
/// edits the Shelf widget's folder, so items parked in either appear in both.
///
/// Energy: three global event monitors (no polling). A drag reads the drag pasteboard's
/// change count, which is cheap; its contents are checked once per new drag. Global mouse
/// monitors need no Accessibility permission. A `mouseMoved` monitor is added only for the
/// hover option, and its one-second timer runs only while the pointer sits at the edge.
public final class EdgeTray: NSObject {
    private var prefs = TrayPrefs()
    private var monitors: [Any] = []
    private var checkedCount = NSPasteboard(name: .drag).changeCount
    private var fileDrag = false
    private var hideTimer: Timer?
    private var dwellTimer: Timer?
    private var panel: NSPanel?
    private var trayView: EdgeTrayView?
    private var hiding = false
    private var generation = 0
    /// While shown: notices the pointer leaving even when no mouseExited arrives (e.g. after a drop).
    private var leaveMonitor: Any?

    public override init() { super.init() }

    /// Start (or restart) with `prefs`; a disabled tray installs nothing.
    public func start(_ prefs: TrayPrefs) {
        stop()
        self.prefs = prefs
        guard prefs.enabled else { return }
        checkedCount = NSPasteboard(name: .drag).changeCount
        var mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
        if prefs.showOnHover { mask.insert(.mouseMoved) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0) }) {
            monitors.append(m)
        }
    }

    public func stop() {
        removeLeaveMonitor()
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        hideTimer?.invalidate(); hideTimer = nil
        dwellTimer?.invalidate(); dwellTimer = nil
        fileDrag = false
        panel?.orderOut(nil)
        panel = nil
        trayView = nil
    }

    private var isShown: Bool { (panel?.isVisible ?? false) && !hiding }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            if !fileDrag {
                let pb = NSPasteboard(name: .drag)
                guard pb.changeCount != checkedCount else { return }
                checkedCount = pb.changeCount
                fileDrag = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                guard fileDrag else { return }
            }
            evaluate()
        case .leftMouseUp:
            guard fileDrag else { return }
            fileDrag = false
            evaluate()
        case .mouseMoved:
            hoverMoved()
        default:
            break
        }
    }

    private func hoverMoved() {
        guard !fileDrag else { return }
        if isShown { evaluate(); return }
        guard touchedScreen() != nil else { dwellTimer?.invalidate(); dwellTimer = nil; return }
        guard dwellTimer == nil else { return }
        dwellTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.dwellTimer = nil
            if !self.fileDrag, let screen = self.touchedScreen() { self.show(on: screen) }
        }
    }

    private func touchedScreen() -> NSScreen? {
        // A Dockman Dock on this edge keeps its drops: don't slide the tray over it.
        let pointer = NSEvent.mouseLocation
        if NSApp.windows.contains(where: { $0 is DockPanel && $0.isVisible && $0.frame.insetBy(dx: -2, dy: -2).contains(pointer) }) {
            return nil
        }
        let frame = EdgeTrayLogic.screen(touching: prefs.edge, at: NSEvent.mouseLocation, screens: NSScreen.screens.map(\.frame))
        return frame.flatMap { f in NSScreen.screens.first { $0.frame == f } }
    }

    /// Re-check the rules against the pointer now.
    func evaluate() {
        let screen = touchedScreen()
        let overTray = isShown && (panel?.frame.contains(NSEvent.mouseLocation) ?? false)
        switch EdgeTrayLogic.decide(visible: isShown, fileDrag: fileDrag, atEdge: screen != nil, overTray: overTray,
                                    hasItems: (trayView?.itemCount ?? 0) > 0, hoverReveal: prefs.showOnHover) {
        case .show: if let screen { show(on: screen) }
        case .keep: hideTimer?.invalidate(); hideTimer = nil
        case .hideSoon:
            guard hideTimer == nil else { return }
            hideTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.hideTimer = nil
                let over = self.panel?.frame.contains(NSEvent.mouseLocation) ?? false
                if EdgeTrayLogic.decide(visible: true, fileDrag: self.fileDrag, atEdge: self.touchedScreen() != nil,
                                        overTray: over, hasItems: (self.trayView?.itemCount ?? 0) > 0,
                                        hoverReveal: self.prefs.showOnHover) == .hideSoon { self.hide() }
            }
        case .none: break
        }
    }

    // MARK: Panel

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = EdgeTrayView()
        view.onPointerChange = { [weak self] in self?.evaluate() }
        p.contentView = view
        trayView = view
        return p
    }

    private func show(on screen: NSScreen) {
        hideTimer?.invalidate(); hideTimer = nil
        guard !isShown else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        trayView?.reload()
        generation += 1
        hiding = false
        let target = EdgeTrayLogic.trayFrame(in: screen.visibleFrame, edge: prefs.edge)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible {
            panel.setFrame(reduceMotion ? target : offscreen(target), display: false)
            panel.alphaValue = reduceMotion ? 0 : 1
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.15 : 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        if leaveMonitor == nil, !prefs.showOnHover {   // the hover option already watches mouseMoved
            leaveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.evaluate() }
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: "File tray", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func hide() {
        guard let panel, isShown else { return }
        removeLeaveMonitor()
        hiding = true
        generation += 1
        let token = generation
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduceMotion ? 0.15 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if reduceMotion { panel.animator().alphaValue = 0 } else { panel.animator().setFrame(offscreen(panel.frame), display: true) }
        }, completionHandler: { [weak self] in
            guard let self, self.generation == token else { return }   // shown again meanwhile
            panel.orderOut(nil)
            self.hiding = false
        })
    }

    private func removeLeaveMonitor() {
        if let m = leaveMonitor { NSEvent.removeMonitor(m) }
        leaveMonitor = nil
    }

    private func offscreen(_ frame: NSRect) -> NSRect {
        frame.offsetBy(dx: prefs.edge == .right ? frame.width + 2 * EdgeTrayLogic.margin : -(frame.width + 2 * EdgeTrayLogic.margin), dy: 0)
    }
}
