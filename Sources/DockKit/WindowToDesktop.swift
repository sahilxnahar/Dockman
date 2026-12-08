import AppKit
import SpacesKit

/// "Move Window to Desktop N" for other apps' windows, done the way a person does it: hold the
/// title bar, switch desktop with the Mission Control shortcut, let go.
/// SLSMoveWindowsToManagedSpace silently ignores other apps' windows (checked on macOS 27.2),
/// so the private call is not an option. This file is the pure, testable part; shortcut parsing
/// and keystroke plans are shared with the Desktops widget (DesktopSwitcher).
public enum WindowToDesktop {
    /// Where to press to hold a window (top-left screen coordinates, as Accessibility reports).
    /// Just past the title text when its frame is known, else the top centre of the title bar
    /// (centre is least likely to be a tab or button). The element-at-point check is the real guard.
    static func grabPoint(window: CGRect, title: CGRect?) -> CGPoint {
        if let t = title, t.width > 0, t.height > 0, t.minY >= window.minY, t.maxY <= window.minY + 60,
           t.maxX + 16 < window.maxX - 24 {
            return CGPoint(x: t.maxX + 16, y: t.midY)
        }
        return CGPoint(x: window.midX, y: window.minY + 12)
    }

    /// Whether an Accessibility (top-left origin) point lies on one of the screens (AppKit frames).
    static func isOnScreen(_ point: CGPoint, screens: [NSRect], primaryHeight: CGFloat) -> Bool {
        let p = NSPoint(x: point.x, y: primaryHeight - point.y)
        return screens.contains { $0.contains(p) }
    }

    /// The managed display holding `spaceID`, or nil.
    static func display(holding spaceID: UInt64, in topology: SpacesTopology) -> ManagedDisplay? {
        topology.displays.first { $0.spaces.contains { $0.id == spaceID } }
    }

    /// An Accessibility (top-left origin) rect converted to AppKit's bottom-left screen space.
    static func appKitRect(_ r: CGRect, primaryHeight: CGFloat) -> NSRect {
        NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}
