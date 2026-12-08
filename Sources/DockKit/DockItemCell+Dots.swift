import AppKit

extension DockItemCell {
    /// A row of small dots, one per window; the frontmost app's are solid, others softer.
    func drawWindowDots(_ layer: CALayer, count: Int, k: CGFloat) {
        let d = 4 * k, gap = 3 * k
        let width = CGFloat(count) * d + CGFloat(count - 1) * gap
        dot.frame = NSRect(x: (iconSize - width) / 2, y: (Self.dotZone - d) / 2, width: width, height: d)
        layer.backgroundColor = nil
        layer.borderWidth = 0
        let color = NSColor.labelColor.withAlphaComponent(isActive || DockAccess.highContrast ? 1 : 0.7).cgColor
        for i in 0..<count {
            let c = CALayer()
            c.frame = CGRect(x: CGFloat(i) * (d + gap), y: 0, width: d, height: d)
            c.cornerRadius = d / 2
            c.backgroundColor = color
            layer.addSublayer(c)
        }
    }
}
