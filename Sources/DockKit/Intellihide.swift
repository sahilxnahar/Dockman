import AppKit
import ConfigKit

/// Decides when an auto-hide Dock in an intellihide mode is in a window's way.
/// All rectangles are top-left-origin global points, as the window server gives them.
public enum Intellihide {
    public struct Window: Equatable {
        public let pid: pid_t
        public let bounds: CGRect
        public init(pid: pid_t, bounds: CGRect) { self.pid = pid; self.bounds = bounds }
    }

    /// True when `mode` says the Dock at `dock` (on the display `display`) should hide.
    public static func shouldHide(mode: HidePrefs.Mode, dock: CGRect, display: CGRect,
                                  windows: [Window], frontPID: pid_t?) -> Bool {
        let touching = windows.filter { $0.bounds.intersects(dock) }
        switch mode {
        case .always: return true
        case .anyWindow: return !touching.isEmpty
        case .focusedApp: return touching.contains { $0.pid == frontPID }
        case .maximized:
            // "Fills the display": at least 90% of it both ways (a zoomed window stops at the menu bar and the Dock).
            return touching.contains { $0.bounds.width >= display.width * 0.9 && $0.bounds.height >= display.height * 0.9 }
        }
    }

    /// Attach-when-touched: true when a window reaches within `gap` of the Dock's floating
    /// frame `dock` (so it fills the gap to the edge, or touches the Dock itself).
    public static func touches(dock: CGRect, gap: CGFloat, windows: [Window]) -> Bool {
        let zone = dock.insetBy(dx: -gap, dy: -gap)
        return windows.contains { $0.bounds.intersects(zone) }
    }

    /// An AppKit (bottom-left-origin) rectangle in window-server coordinates.
    public static func flipped(_ r: NSRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
    }

    /// Ordinary on-screen windows of other apps, read now.
    public static func currentWindows() -> [Window] {
        let me = getpid()
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict), bounds.width > 1, bounds.height > 1
            else { return nil }
            return Window(pid: pid, bounds: bounds)
        }
    }

    /// How far one mouse move pushes past `edge` (NSEvent deltas: y grows downward).
    public static func push(edge: Appearance.Edge, dx: CGFloat, dy: CGFloat) -> CGFloat {
        switch edge {
        case .bottom: return max(dy, 0)
        case .top: return max(-dy, 0)
        case .left: return max(-dx, 0)
        case .right: return max(dx, 0)
        }
    }

    /// Points of push against the edge that reveal a Dock in pressure mode.
    public static let pressureThreshold: CGFloat = 60

    /// Side of the square hot zone in a reveal corner.
    public static let cornerZone: CGFloat = 4

    /// True when `point` is within `zone` points of `corner` of `screen`.
    /// Unlike the rest of this type, both are AppKit (bottom-left-origin) coordinates, as NSEvent gives them.
    /// Seconds a corner-revealed Dock waits for the pointer to reach it before it may hide.
    public static let cornerGrace: TimeInterval = 1.5

    public static func inCorner(_ point: CGPoint, corner: HidePrefs.RevealCorner, screen: CGRect,
                                zone: CGFloat = cornerZone) -> Bool {
        let left = point.x >= screen.minX && point.x < screen.minX + zone
        // x == maxX is the next display's first column; the top pixel row, though, is reported as y == maxY.
        let right = point.x < screen.maxX && point.x > screen.maxX - zone
        let bottom = point.y >= screen.minY && point.y < screen.minY + zone
        let top = point.y <= screen.maxY && point.y > screen.maxY - zone
        switch corner {
        case .none: return false
        case .topLeft: return top && left
        case .topRight: return top && right
        case .bottomLeft: return bottom && left
        case .bottomRight: return bottom && right
        }
    }
}
