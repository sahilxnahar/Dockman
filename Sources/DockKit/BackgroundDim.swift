import ApplicationServices
import CoreGraphics
import Foundation
import ConfigKit

/// Pure decisions for "Dim background windows": which window the haze sits under, and which
/// displays it covers. Input is CGWindowListCopyWindowInfo output (front to back); window
/// numbers, layers, owner pids and bounds need no Screen Recording permission.
public enum BackgroundDim {
    public struct Plan: Equatable {
        /// The front app's document window (below any of its popups); the haze is ordered just below it.
        public var below: CGWindowID
        /// Displays that get the haze.
        public var displays: Set<CGDirectDisplayID>
        public init(below: CGWindowID, displays: Set<CGDirectDisplayID>) {
            self.below = below
            self.displays = displays
        }
    }

    /// The visible layer-0 windows owned by `pid`, front to back. Tiny or transparent helper windows
    /// (some apps keep 1×1 or alpha-0 windows on screen) don't count.
    public static func appWindows(in info: [[String: Any]], pid: pid_t) -> [(id: CGWindowID, bounds: CGRect)] {
        info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width >= 40, bounds.height >= 40,
                  ((w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0 else { return nil }
            return (id, bounds)
        }
    }

    /// The window the haze goes right under. Sheets, autocomplete lists and address-bar dropdowns are
    /// separate windows above their parent, so the haze must go under the parent, not the popup.
    /// With the app's Accessibility main window (`mainID`) on screen, that is it: every same-app window
    /// above it stays above the haze. Otherwise walk down while the current window lies strictly inside
    /// the next same-app window (a child popup or sheet) and use that parent.
    public static func frontWindow(in info: [[String: Any]], pid: pid_t,
                                   mainID: CGWindowID? = nil) -> (id: CGWindowID, bounds: CGRect)? {
        let windows = appWindows(in: info, pid: pid)
        if let mainID, let main = windows.first(where: { $0.id == mainID }) { return main }
        guard var i = windows.indices.first else { return nil }
        while i + 1 < windows.count, windows[i + 1].bounds.contains(windows[i].bounds),
              windows[i + 1].bounds != windows[i].bounds { i += 1 }
        return windows[i]
    }

    /// The front app's Accessibility main (else focused) window as a window-server id. Nil without
    /// Accessibility, for an app resting in AXBackoff, or when the app doesn't answer within 0.25 s.
    /// At most two round trips; the caller caches the answer.
    public static func mainWindowID(pid: pid_t) -> CGWindowID? {
        guard AXIsProcessTrusted(), !AXBackoff.shared.isResting(pid) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        for attr in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            var value: CFTypeRef?
            let started = Date()
            let err = AXUIElementCopyAttributeValue(app, attr as CFString, &value)
            // cannotComplete also comes back at once from apps without AX; only a waited-out call counts.
            let timedOut = err == .cannotComplete && Date().timeIntervalSince(started) >= 0.2
            AXBackoff.shared.record(pid, timedOut: timedOut)
            if timedOut { return nil }
            if err == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID(),
               let id = RemoteWindows.windowID(of: value as! AXUIElement) { return id }
        }
        return nil
    }

    /// What to dim now, or nil for nothing. `displays` are window-server bounds (top-left origin).
    /// No dimming when Dockman is in front, the front app has no window (Finder on the desktop),
    /// or the front window fills its display (a full-screen Space, game or video).
    /// `mainWindow` is the front app's Accessibility main window, when known.
    public static func plan(info: [[String: Any]], frontPID: pid_t?, ownPID: pid_t, mainWindow: CGWindowID? = nil,
                            displays: [CGDirectDisplayID: CGRect], dimOtherDisplays: Bool) -> Plan? {
        guard let pid = frontPID, pid != ownPID,
              let front = frontWindow(in: info, pid: pid, mainID: mainWindow) else { return nil }
        let center = CGPoint(x: front.bounds.midX, y: front.bounds.midY)
        let home = displays.first { $0.value.contains(center) }?.key
            ?? displays.max { overlap($0.value, front.bounds) < overlap($1.value, front.bounds) }?.key
        // shortcut: with the menu bar set to auto-hide, a zoomed window also fills its display and counts as full screen.
        if let home, let bounds = displays[home], front.bounds.contains(bounds) { return nil }
        let dim = dimOtherDisplays ? Set(displays.keys) : Set([home].compactMap { $0 })
        return dim.isEmpty ? nil : Plan(below: front.id, displays: dim)
    }

    /// True when the haze already sits right under `below`: the next layer-0 window after it is ours.
    /// Lets the periodic check skip re-ordering when nothing moved.
    public static func isInPlace(info: [[String: Any]], below: CGWindowID, ownPID: pid_t) -> Bool {
        guard let i = info.firstIndex(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == below })
        else { return false }
        let next = info[(i + 1)...].first { ($0[kCGWindowLayer as String] as? Int) == 0 }
        return (next?[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == ownPID
    }

    /// Increase Contrast deepens the haze a step so the front window stands out more.
    public static func effectiveOpacity(_ base: Double, increaseContrast: Bool) -> Double {
        let value = increaseContrast ? base + 0.15 : base
        return min(max(value, DimPrefs.opacityRange.lowerBound), DimPrefs.opacityRange.upperBound)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let r = a.intersection(b)
        return r.isNull ? 0 : r.width * r.height
    }
}
