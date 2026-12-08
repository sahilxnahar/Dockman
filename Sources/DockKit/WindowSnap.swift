import AppKit
import ApplicationServices

/// Moves and resizes an app's front window to a half, the full visible area, the centre,
/// or the next display. Geometry is in AppKit coordinates (origin bottom-left of the primary screen).
public enum WindowSnap {
    public enum Target: CaseIterable {
        case leftHalf, rightHalf, topHalf, bottomHalf, maximize, center, nextDisplay

        public var title: String {
            switch self {
            case .leftHalf: return "Left Half"
            case .rightHalf: return "Right Half"
            case .topHalf: return "Top Half"
            case .bottomHalf: return "Bottom Half"
            case .maximize: return "Maximize"
            case .center: return "Center"
            case .nextDisplay: return "Move to Next Display"
            }
        }
    }

    /// The new frame for `window` inside `visible`. For `.nextDisplay`, `visible` is the destination's.
    public static func frame(for target: Target, window: CGRect, visible v: CGRect) -> CGRect {
        // Halves round down so the two halves of an odd size tile without overlap or gap.
        let halfW = (v.width / 2).rounded(.down), halfH = (v.height / 2).rounded(.down)
        switch target {
        case .leftHalf: return CGRect(x: v.minX, y: v.minY, width: halfW, height: v.height)
        case .rightHalf: return CGRect(x: v.minX + halfW, y: v.minY, width: v.width - halfW, height: v.height)
        case .bottomHalf: return CGRect(x: v.minX, y: v.minY, width: v.width, height: halfH)
        case .topHalf: return CGRect(x: v.minX, y: v.minY + halfH, width: v.width, height: v.height - halfH)
        case .maximize: return v
        case .center, .nextDisplay:
            let w = min(window.width, v.width), h = min(window.height, v.height)
            return CGRect(x: (v.midX - w / 2).rounded(.down), y: (v.midY - h / 2).rounded(.down), width: w, height: h)
        }
    }

    /// Apply `target` to `app`'s focused (or frontmost standard) window through Accessibility.
    public static func apply(_ target: Target, to app: NSRunningApplication) {
        guard AXIsProcessTrusted() else { return }
        // The document window, not a floating palette or sheet that happens to have focus.
        let appEl = AppControl.element(for: app)
        let candidates = [kAXMainWindowAttribute, kAXFocusedWindowAttribute].compactMap {
            AppControl.value(appEl, $0).flatMap(AppControl.axElement)
        }
        let standard = candidates.first { AppControl.value($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole }
        guard let window = standard ?? AppControl.windows(of: app).first?.element,
              let posRaw = axValue(window, kAXPositionAttribute), let sizeRaw = axValue(window, kAXSizeAttribute)
        else { return }
        var pos = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(posRaw, .cgPoint, &pos), AXValueGetValue(sizeRaw, .cgSize, &size) else { return }
        if (AppControl.value(window, kAXMinimizedAttribute) as? Bool) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let current = appKitRect(CGRect(origin: pos, size: size), primaryMaxY: primaryMaxY)
        // Left to right (then bottom to top), so "next" follows how the displays are arranged.
        let screens = NSScreen.screens.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        guard !screens.isEmpty else { return }
        // The display holding most of the window (its centre can sit in a gap between displays).
        func overlap(_ s: NSScreen) -> CGFloat { let r = s.frame.intersection(current); return r.isNull ? 0 : r.width * r.height }
        let best = screens.indices.max { overlap(screens[$0]) < overlap(screens[$1]) }
        let index = best.flatMap { overlap(screens[$0]) > 0 ? $0 : nil }
            ?? screens.firstIndex(of: NSScreen.screens[0]) ?? 0
        let screen = target == .nextDisplay ? screens[(index + 1) % screens.count] : screens[index]
        let area = usable(screenVisible: screen.visibleFrame, dockFrames: DockPanel.reservedFrames)
        setFrame(of: window, to: frame(for: target, window: current, visible: area), primaryMaxY: primaryMaxY) {
            AppControl.raise(window, in: app)
        }
    }

    /// Off the main thread, so an app that stalls on the writes cannot freeze the Docks.
    private static let queue = DispatchQueue(label: "dockman.window-snap", qos: .userInitiated)

    /// Move and resize `window` to `new` (AppKit coordinates) through Accessibility, in the
    /// background; `then` runs on the main thread afterwards.
    static func setFrame(of window: AXUIElement, to new: CGRect, primaryMaxY: CGFloat, then: (() -> Void)? = nil) {
        let ax = axRect(new, primaryMaxY: primaryMaxY)
        queue.async {
            AXFrame.set(window, ax)
            // AXFrame.set stops when the size write is refused (a fixed-size window): still move it.
            if let now = AXFrame.get(window), now.origin != ax.origin { AXFrame.setOrigin(window, ax.origin) }
            if let then { DispatchQueue.main.async(execute: then) }
        }
    }

    /// AppKit (origin bottom-left of the primary display, y up) to Accessibility (top-left, y down).
    /// `primaryMaxY` is the primary display's `frame.maxY`; other displays may sit at negative coordinates.
    public static func axRect(_ r: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryMaxY - r.maxY, width: r.width, height: r.height)
    }

    /// Accessibility (top-left) to AppKit (bottom-left). The flip is its own inverse.
    public static func appKitRect(_ r: CGRect, primaryMaxY: CGFloat) -> CGRect { axRect(r, primaryMaxY: primaryMaxY) }

    /// The part of a display's visible frame that Dockman's always-shown Docks leave free.
    /// Each Dock overlapping the area is carved off from the edge it sits nearest to.
    public static func usable(screenVisible v: NSRect, dockFrames: [NSRect]) -> NSRect {
        var r = v
        for d in dockFrames where d.intersects(r) {
            let gaps = [(d.minX - r.minX, NSRectEdge.minX), (r.maxX - d.maxX, .maxX),
                        (d.minY - r.minY, .minY), (r.maxY - d.maxY, .maxY)]
            guard let edge = gaps.min(by: { $0.0 < $1.0 })?.1 else { continue }
            var next = r
            switch edge {
            case .minX: next = NSRect(x: d.maxX, y: r.minY, width: r.maxX - d.maxX, height: r.height)
            case .maxX: next.size.width = d.minX - r.minX
            case .minY: next = NSRect(x: r.minX, y: d.maxY, width: r.width, height: r.maxY - d.maxY)
            default: next.size.height = d.minY - r.minY
            }
            // A Dock spanning the middle would leave nothing worth snapping into: ignore it.
            if next.width >= v.width / 2, next.height >= v.height / 2 { r = next }
        }
        return r
    }

    static func axValue(_ el: AXUIElement, _ attr: String) -> AXValue? {
        guard let raw = AppControl.value(el, attr), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        return (raw as! AXValue)
    }
}
