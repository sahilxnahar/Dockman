import AppKit

/// Snap-layout geometry, kept free of screens and events so tests can drive it.
/// Frames are AppKit coordinates (origin bottom-left of the primary display, y up).
public enum SnapZones {
    /// The layouts offered, left to right in the picker.
    public enum Layout: CaseIterable {
        case halves, thirds, quarters, twoThirdsOneThird

        /// Zones as fractions of the usable area, measured from its top-left (y down), as they read on screen.
        public var zones: [CGRect] {
            switch self {
            case .halves:
                return [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
            case .thirds:
                return (0..<3).map { CGRect(x: CGFloat($0) / 3, y: 0, width: 1.0 / 3, height: 1) }
            case .quarters:
                return [(0.0, 0.0), (0.5, 0.0), (0.0, 0.5), (0.5, 0.5)].map { CGRect(x: $0.0, y: $0.1, width: 0.5, height: 0.5) }
            case .twoThirdsOneThird:
                return [CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1), CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)]
            }
        }
    }

    /// The trigger strip: within `stripDepth` points of a display's top, but short of the last
    /// `edgeGuard` points, where macOS's "Drag windows to top of screen to enter Mission Control" fires.
    static let stripDepth: CGFloat = 24
    static let edgeGuard: CGFloat = 2
    /// How long the pointer must rest in the strip.
    static let dwell: TimeInterval = 0.3
    /// Picker metrics: one thumbnail per layout in a row.
    static let thumb = CGSize(width: 72, height: 44)
    static let pad: CGFloat = 10
    /// How far past the picker the pointer may stray before the picker closes.
    static let slack: CGFloat = 40

    /// The frame of a unit `zone` inside `area`. Each edge rounds from its own fraction, so
    /// neighbouring zones share an edge exactly: no gap, no overlap.
    public static func frame(of zone: CGRect, in area: NSRect) -> NSRect {
        func x(_ f: CGFloat) -> CGFloat { (area.minX + f * area.width).rounded() }
        func y(_ f: CGFloat) -> CGFloat { (area.maxY - f * area.height).rounded() }
        let left = x(zone.minX), right = x(zone.maxX), top = y(zone.minY), bottom = y(zone.maxY)
        return NSRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    /// The display frame whose top strip holds the pointer. A top shared with a display above
    /// is a seam the pointer crosses, not an edge.
    static func screen(inTopStripAt p: NSPoint, screens: [NSRect]) -> NSRect? {
        screens.first { f in
            guard p.x >= f.minX, p.x < f.maxX, p.y >= f.maxY - stripDepth, p.y < f.maxY - edgeGuard else { return false }
            let above = NSPoint(x: p.x, y: f.maxY + 1)
            return !screens.contains { $0 != f && $0.contains(above) }
        }
    }

    static var pickerSize: CGSize {
        let n = CGFloat(Layout.allCases.count)
        return CGSize(width: n * thumb.width + (n + 1) * pad, height: thumb.height + 2 * pad)
    }

    /// The picker sits top-centre of the display, just under the menu bar.
    static func pickerFrame(screen: NSRect, visible: NSRect) -> NSRect {
        let s = pickerSize
        return NSRect(x: (screen.midX - s.width / 2).rounded(), y: visible.maxY - s.height - 8, width: s.width, height: s.height)
    }

    /// A layout's thumbnail, in picker-view coordinates.
    static func thumbRect(_ layout: Int) -> NSRect {
        NSRect(x: pad + CGFloat(layout) * (thumb.width + pad), y: pad, width: thumb.width, height: thumb.height)
    }

    /// The (layout, zone) under `p` (picker-view coordinates), if any.
    static func hit(_ p: NSPoint) -> (layout: Int, zone: Int)? {
        for (i, layout) in Layout.allCases.enumerated() {
            let t = thumbRect(i)
            guard t.contains(p) else { continue }
            if let j = layout.zones.firstIndex(where: { frame(of: $0, in: t).contains(p) }) { return (i, j) }
        }
        return nil
    }

    /// While the picker is open: the pointer may roam the picker (plus slack) and the strip above
    /// it up to the display's top edge; anywhere else closes it.
    static func keepsOpen(_ p: NSPoint, picker: NSRect, screen: NSRect) -> Bool {
        let minY = picker.minY - slack
        return NSRect(x: picker.minX - slack, y: minY, width: picker.width + 2 * slack, height: screen.maxY + 1 - minY).contains(p)
    }
}
