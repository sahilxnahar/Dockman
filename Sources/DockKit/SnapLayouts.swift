import AppKit
import ApplicationServices
import ConfigKit

/// Windows 11-style snap layouts: drag a window by its title bar, hold the pointer in the menu-bar
/// strip of a display (short of the very top edge, which macOS may keep for Mission Control) for a
/// moment, and a small picker of layouts drops in. Release over a zone
/// and the window takes that zone's frame.
///
/// Energy: one global mouse monitor (drag + up) while enabled, no polling. A drag is checked against
/// window-server bounds only; Accessibility is read once, when a drag is seen moving the window.
public final class SnapLayouts: NSObject {
    public static let shared = SnapLayouts()

    private enum Gesture {
        case idle, rejected
        /// The window under the pointer when the drag began; a drag that moves it (same size) is a window move.
        case candidate(id: CGWindowID, pid: pid_t, origin: CGPoint, size: CGSize, checks: Int)
        case moving(AXUIElement)
    }

    private var gesture = Gesture.idle
    private var monitor: Any?
    private var keyMonitor: Any?
    private var token: NSObjectProtocol?
    private var dwellTimer: Timer?
    private var picker: NSPanel?
    private var pickerView: SnapPickerView?
    private var preview: NSPanel?
    /// The display the picker is open on, and the area its zones fill.
    private var shown: (screen: NSRect, area: NSRect)?

    /// Load the saved setting, and follow changes to it.
    public func start() {
        apply(SnapPrefs.load())
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(forName: SnapPrefs.changed, object: nil, queue: .main) { [weak self] _ in
            self?.apply(SnapPrefs.load())
        }
    }

    private func apply(_ prefs: SnapPrefs) {
        monitor.map(NSEvent.removeMonitor); monitor = nil
        reset()
        guard prefs.enabled else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            event.type == .leftMouseUp ? self?.mouseUp() : self?.dragged()
        }
    }

    // MARK: Drag tracking

    private func dragged() {
        switch gesture {
        case .rejected:
            return
        case .idle:
            gesture = begin() ?? .rejected
        case let .candidate(id, pid, origin, size, checks):
            guard let now = Self.bounds(of: id) else { gesture = .rejected; return }
            if now.origin == origin {
                gesture = checks >= 8 ? .rejected : .candidate(id: id, pid: pid, origin: origin, size: size, checks: checks + 1)
            } else if now.size == size, let window = Self.axWindow(pid: pid, id: id) {
                // Moved at the same size: a title-bar drag. A changed size is an edge resize.
                gesture = .moving(window)
                track()
            } else {
                gesture = .rejected
            }
        case .moving:
            track()
        }
    }

    /// The window under the pointer as the drag starts. Not the frontmost app's: activation can lag
    /// the first drag event, and a ⌘-drag moves a background window without activating it.
    private func begin() -> Gesture? {
        guard AXIsProcessTrusted() else { return nil }
        let p = NSEvent.mouseLocation, primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let q = CGPoint(x: p.x, y: primaryMaxY - p.y)
        // Content drags cost no Accessibility call: the window's bounds are watched until it moves (or 8 events pass).
        guard let hit = Self.window(at: q, in: info, excluding: ProcessInfo.processInfo.processIdentifier) else { return nil }
        return .candidate(id: hit.id, pid: hit.pid, origin: hit.bounds.origin, size: hit.bounds.size, checks: 0)
    }

    /// A window's bounds from the window server (top-left origin, like Accessibility); never waits on the app.
    private static func bounds(of id: CGWindowID) -> CGRect? {
        guard let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
              let d = w[kCGWindowBounds as String] else { return nil }
        return CGRect(dictionaryRepresentation: d as! CFDictionary)
    }

    /// The Accessibility element for window `id` of `pid`, once it is known to be moving.
    private static func axWindow(pid: pid_t, id: CGWindowID) -> AXUIElement? {
        let list = AppControl.value(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement]
        return list?.first { RemoteWindows.windowID(of: $0) == id }
    }

    /// The topmost normal window (layer 0, at least 100×60, not `pid`'s) containing `p`, from a
    /// front-to-back CGWindowList. `p` is in window-server coordinates (top-left origin).
    static func window(at p: CGPoint, in info: [[String: Any]], excluding pid: pid_t) -> (id: CGWindowID, pid: pid_t, bounds: CGRect)? {
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let owner = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, owner != pid,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let d = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: d as! CFDictionary),
                  r.width >= 100, r.height >= 60, r.contains(p) else { continue }
            return (id, owner, r)
        }
        return nil
    }

    private func track() {
        let p = NSEvent.mouseLocation
        if let shown, let picker {
            guard SnapZones.keepsOpen(p, picker: picker.frame, screen: shown.screen) else { hidePicker(); return }
            hover(p)
            return
        }
        guard SnapZones.screen(inTopStripAt: p, screens: NSScreen.screens.map(\.frame)) != nil else {
            dwellTimer?.invalidate(); dwellTimer = nil
            return
        }
        // The pointer may rest still in the strip (no more drag events), hence a timer.
        guard dwellTimer == nil else { return }
        dwellTimer = Timer.scheduledTimer(withTimeInterval: SnapZones.dwell, repeats: false) { [weak self] _ in
            self?.dwellTimer = nil
            self?.dwellEnded()
        }
    }

    private func dwellEnded() {
        guard case .moving = gesture, NSEvent.pressedMouseButtons & 1 != 0,
              let frame = SnapZones.screen(inTopStripAt: NSEvent.mouseLocation, screens: NSScreen.screens.map(\.frame)),
              let screen = NSScreen.screens.first(where: { $0.frame == frame }) else { return }
        showPicker(on: screen)
    }

    private func mouseUp() {
        defer { reset() }
        guard case let .moving(window) = gesture, let shown, let hit = pickerView?.hovered else { return }
        let zone = SnapZones.Layout.allCases[hit.layout].zones[hit.zone]
        let target = SnapZones.frame(of: zone, in: shown.area)
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        // Let the window server finish its own drag first, or it may put the window back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            WindowSnap.setFrame(of: window, to: target, primaryMaxY: primaryMaxY)
        }
    }

    private func reset() {
        gesture = .idle
        dwellTimer?.invalidate(); dwellTimer = nil
        hidePicker()
    }

    // MARK: Picker and preview

    private func showPicker(on screen: NSScreen) {
        let area = WindowSnap.usable(screenVisible: screen.visibleFrame, dockFrames: DockPanel.reservedFrames)
        shown = (screen.frame, area)
        let frame = SnapZones.pickerFrame(screen: screen.frame, visible: screen.visibleFrame)
        let panel = picker ?? Self.overlay(level: .popUpMenu)
        if picker == nil {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 12
            blur.layer?.masksToBounds = true
            let view = SnapPickerView(frame: NSRect(origin: .zero, size: frame.size))
            blur.addSubview(view)
            panel.contentView = blur
            panel.setAccessibilityLabel("Snap layouts")
            picker = panel
            pickerView = view
        }
        pickerView?.hovered = nil
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        // Esc cancels. A global key monitor needs Accessibility, which snapping needs anyway.
        if keyMonitor == nil {
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return }
                self?.hidePicker()
                self?.gesture = .rejected
            }
        }
    }

    private func hover(_ p: NSPoint) {
        guard let picker, let pickerView, let shown else { return }
        let local = NSPoint(x: p.x - picker.frame.minX, y: p.y - picker.frame.minY)
        let hit = SnapZones.hit(local)
        guard hit?.layout != pickerView.hovered?.layout || hit?.zone != pickerView.hovered?.zone else { return }
        pickerView.hovered = hit
        guard let hit else { preview?.orderOut(nil); return }
        let zone = SnapZones.Layout.allCases[hit.layout].zones[hit.zone]
        let panel = preview ?? Self.overlay(level: .floating)
        if preview == nil {
            let fill = NSView()
            fill.wantsLayer = true
            fill.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
            fill.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
            fill.layer?.borderWidth = 2
            fill.layer?.cornerRadius = 10
            panel.contentView = fill
            panel.hasShadow = false
            preview = panel
        }
        panel.setFrame(SnapZones.frame(of: zone, in: shown.area), display: true)
        panel.orderFrontRegardless()
    }

    private func hidePicker() {
        keyMonitor.map(NSEvent.removeMonitor); keyMonitor = nil
        shown = nil
        pickerView?.hovered = nil
        picker?.orderOut(nil)
        preview?.orderOut(nil)
    }

    /// A click-through, non-activating overlay on every Space.
    private static func overlay(level: NSWindow.Level) -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = level
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        return p
    }
}

/// The row of layout thumbnails; the zone under the pointer is drawn in the accent colour.
final class SnapPickerView: NSView {
    var hovered: (layout: Int, zone: Int)? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        for (i, layout) in SnapZones.Layout.allCases.enumerated() {
            let thumb = SnapZones.thumbRect(i)
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: thumb, xRadius: 6, yRadius: 6).fill()
            for (j, zone) in layout.zones.enumerated() {
                let on = hovered?.layout == i && hovered?.zone == j
                (on ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.28)).setFill()
                let r = SnapZones.frame(of: zone, in: thumb).insetBy(dx: 2, dy: 2)
                NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
            }
        }
    }
}
