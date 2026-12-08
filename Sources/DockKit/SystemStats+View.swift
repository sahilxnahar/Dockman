import AppKit
import ConfigKit

// Drawing for the System Stats tile and the live rows of its popover.
extension SystemStats {
    /// Two vertical bars (CPU, memory) with their percentages; drawn when shown, so the
    /// colours follow light/dark mode. Captions appear only where they stay legible.
    static func image(size s: CGFloat, snapshot: Snapshot = current) -> NSImage {
        let image = NSImage(size: NSSize(width: s, height: s), flipped: false) { rect in
            let tile = rect.insetBy(dx: s * 0.06, dy: s * 0.06)
            let path = NSBezierPath(roundedRect: tile, xRadius: s * 0.22, yRadius: s * 0.22)
            NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.stroke()
            let captions = s >= 48
            let numberH = s * 0.2, captionH = captions ? s * 0.14 : 0
            let barTop = tile.maxY - s * 0.1 - captionH, barBottom = tile.minY + s * 0.08 + numberH
            let colW = tile.width / 2
            let bars: [(String, Double, NSColor)] = [
                ("CPU", snapshot.cpu, .systemBlue),
                ("MEM", snapshot.memory, snapshot.memory > 0.9 ? .systemRed : snapshot.memory > 0.75 ? .systemOrange : .systemGreen),
            ]
            for (i, (caption, value, color)) in bars.enumerated() {
                let midX = tile.minX + colW * (CGFloat(i) + 0.5)
                let barW = max(s * 0.14, 3)
                let track = NSRect(x: midX - barW / 2, y: barBottom, width: barW, height: max(barTop - barBottom, 1))
                NSColor.labelColor.withAlphaComponent(0.15).setFill()
                NSBezierPath(roundedRect: track, xRadius: barW / 2, yRadius: barW / 2).fill()
                var fill = track
                fill.size.height = max(track.height * CGFloat(min(max(value, 0), 1)), barW)
                color.setFill()
                NSBezierPath(roundedRect: fill, xRadius: barW / 2, yRadius: barW / 2).fill()
                draw("\(percent(value))", size: numberH * 0.85, weight: .semibold, color: .labelColor,
                     in: NSRect(x: midX - colW / 2, y: tile.minY + s * 0.04, width: colW, height: numberH))
                if captions {
                    draw(caption, size: captionH * 0.8, weight: .bold, color: .secondaryLabelColor,
                         in: NSRect(x: midX - colW / 2, y: barTop + s * 0.01, width: colW, height: captionH))
                }
            }
            return true
        }
        image.accessibilityDescription = accessibilityText()
        return image
    }

    private static func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, in r: NSRect) {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        (text as NSString).draw(in: r, withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
            .foregroundColor: color, .paragraphStyle: center])
    }

    /// Popover rows: CPU, memory, network; refreshed on each 2 s tick while shown.
    static func popoverLines() -> [String] {
        let c = current
        let gb = { (b: UInt64) in String(format: "%.1f", Double(b) / 1_073_741_824) }
        return ["CPU  \(percent(c.cpu))%",
                "Memory  \(percent(c.memory))%  (\(gb(c.usedBytes)) of \(gb(c.totalBytes)) GB)",
                "Network  ↓ \(formatRate(c.down))   ↑ \(formatRate(c.up))"]
    }

    /// A label that re-reads `text` whenever the stats tick.
    final class LiveLabel: NSTextField {
        private var token: NSObjectProtocol?
        convenience init(_ text: @escaping () -> String) {
            self.init(labelWithString: text())
            font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            token = DockWidgets.observe(.systemStats) { [weak self] in self?.stringValue = text() }
        }
        deinit { token.map(NotificationCenter.default.removeObserver) }
    }
}
