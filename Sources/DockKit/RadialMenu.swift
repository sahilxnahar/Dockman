import AppKit
import ConfigKit

/// Slot geometry for the radial menu. Pure; slot 0 is at the top, the rest go clockwise.
public enum RadialMath {
    public static let radius: CGFloat = 110
    public static let deadZone: CGFloat = 30
    public static let maxSlots = 8

    /// Slot centres relative to the ring's centre (AppKit coordinates, y up).
    public static func slotOffsets(count: Int, radius: CGFloat = radius) -> [CGPoint] {
        (0..<count).map { i in
            let a = CGFloat.pi / 2 - CGFloat(i) * 2 * .pi / CGFloat(count)
            return CGPoint(x: cos(a) * radius, y: sin(a) * radius)
        }
    }

    /// The slot whose angle sector holds `offset` (pointer minus centre), or nil inside the dead zone.
    public static func slot(for offset: CGPoint, count: Int, deadZone: CGFloat = deadZone) -> Int? {
        guard count > 0, hypot(offset.x, offset.y) > deadZone else { return nil }
        let step = 360 / Double(count)
        var fromTop = 90 - atan2(Double(offset.y), Double(offset.x)) * 180 / .pi   // clockwise from 12 o'clock
        fromTop = fromTop.truncatingRemainder(dividingBy: 360)
        if fromTop < 0 { fromTop += 360 }
        return Int((fromTop + step / 2) / step) % count
    }
}

/// A ring of up to 8 apps around the pointer, in a transparent non-activating panel. Point toward
/// an icon and click (or let go of the shortcut's keys) to open it; Esc or the centre cancels.
public final class RadialMenu {
    public static let shared = RadialMenu()

    private var panel: NSPanel?
    private var view: RadialMenuView?
    private var monitors: [Any] = []
    private var launch: ((String) -> Void)?
    private var holdModifiers: NSEvent.ModifierFlags = []

    public var isOpen: Bool { panel != nil }

    /// The app paths (first 8) of the Dock showing under the pointer, or nil when none is there.
    public static func appsUnderPointer() -> [String]? {
        let mouse = NSEvent.mouseLocation
        for case let panel as DockPanel in NSApp.windows where panel.isVisible && panel.isOnActiveSpace && panel.frame.contains(mouse) {
            guard let content = panel.contentView as? DockContentView else { continue }
            return Array(content.items.compactMap(\.appPath).prefix(RadialMath.maxSlots))
        }
        return nil
    }

    /// Open around the pointer. `holdModifiers`: the shortcut's keys; letting go of them on a
    /// highlighted icon opens it (a plain tap leaves the menu open for a click).
    public func show(apps: [String], holdModifiers: NSEvent.ModifierFlags = [], launch: @escaping (String) -> Void) {
        close()
        let apps = Array(apps.prefix(RadialMath.maxSlots))
        guard !apps.isEmpty else { NSSound.beep(); return }
        self.launch = launch
        self.holdModifiers = holdModifiers

        let side = (RadialMath.radius + RadialMenuView.iconSide) * 2
        let mouse = NSEvent.mouseLocation
        let p = NSPanel(contentRect: NSRect(x: mouse.x - side / 2, y: mouse.y - side / 2, width: side, height: side),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isReleasedWhenClosed = false
        let v = RadialMenuView(frame: NSRect(x: 0, y: 0, width: side, height: side), apps: apps,
                               reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        v.onPick = { [weak self] path in self?.pick(path) }
        v.onCancel = { [weak self] in self?.close() }
        p.contentView = v
        p.orderFrontRegardless()
        panel = p
        view = v
        v.appear()
        NSAccessibility.post(element: v, notification: .announcementRequested, userInfo: [
            .announcement: "Radial menu, \(apps.count) app\(apps.count == 1 ? "" : "s")",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        installMonitors()
    }

    public func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel?.orderOut(nil)
        panel = nil
        view = nil
        launch = nil
    }

    private func pick(_ path: String) {
        let launch = launch
        close()
        launch?(path)
    }

    private func pointerMoved() {
        guard let panel, let view else { return }
        let m = NSEvent.mouseLocation
        view.highlight(RadialMath.slot(for: CGPoint(x: m.x - panel.frame.midX, y: m.y - panel.frame.midY), count: view.apps.count))
    }

    private func installMonitors() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        func add(_ m: Any?) { if let m { monitors.append(m) } }
        add(NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.pointerMoved() })
        add(NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] e in self?.pointerMoved(); return e })
        // A click elsewhere closes it; clicks on the panel reach the view.
        add(NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.close() })
        add(NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) })
        add(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.isOpen else { return e }
            self.key(e); return nil
        })
        guard !holdModifiers.isEmpty else { return }
        let released: (NSEvent) -> Void = { [weak self] e in
            guard let self, !e.modifierFlags.contains(self.holdModifiers) else { return }
            self.holdModifiers = []
            if let path = self.view?.highlightedApp { self.pick(path) }
        }
        add(NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: released))
        add(NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in released(e); return e })
    }

    private func key(_ e: NSEvent) {
        switch Int(e.keyCode) {
        case 53: close()                                                    // Esc
        case 36, 76: if let path = view?.highlightedApp { pick(path) }      // Return, Enter
        default: break
        }
    }
}
