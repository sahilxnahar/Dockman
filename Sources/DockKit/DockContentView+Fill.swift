import AppKit
import ConfigKit

extension DockContentView {
    /// Square or round the background slab in place (attach when touched): no restyle,
    /// no cell rebuild. Records the radius so the next `configure` sees nothing to redo.
    func setSlabCorner(_ r: CGFloat) {
        cornerRadius = r
        let radius = min(r, (iconSize + DockItemCell.dotZone + padding * 2) / 2)
        appliedCorner = radius
        guard let wrapper = styleWrapper else { return }
        if #available(macOS 26.0, *), let glass = wrapper as? NSGlassEffectView { glass.cornerRadius = radius }
        wrapper.layer?.cornerRadius = radius   // visual effect, solid, fill and the high-contrast outline
    }

    /// `opaque` (Reduce Transparency / Increase Contrast) flattens any fill to one
    /// solid colour so icons stay legible over busy gradients and photos.
    func makeFillView(_ fill: Appearance.ResolvedFill, opaque: Bool, radius: CGFloat) -> NSView {
        let isGradient: Bool
        if case .gradient = fill, !opaque { isGradient = true } else { isGradient = false }
        let view = FillView(gradient: isGradient)
        view.wantsLayer = true
        guard let layer = view.layer else { return view }
        layer.cornerRadius = radius
        layer.masksToBounds = true
        // Run now and again on every light/dark change: the system fallback colour is a fixed CGColor.
        view.paint = { layer in Self.paint(layer, fill: fill, opaque: opaque) }
        view.repaint()
        return view
    }

    private static func paint(_ layer: CALayer, fill: Appearance.ResolvedFill, opaque: Bool) {
        let solid = fill.solidHex.flatMap { NSColor(hex: $0) } ?? .windowBackgroundColor
        switch fill {
        case _ where opaque:
            layer.backgroundColor = solid.withAlphaComponent(1).cgColor
        case .color:
            layer.backgroundColor = solid.cgColor
        case .gradient(let a, let b, let angle):
            guard let g = layer as? CAGradientLayer else { break }
            g.colors = [a, b].map { (NSColor(hex: $0) ?? .windowBackgroundColor).cgColor }
            (g.startPoint, g.endPoint) = Self.gradientPoints(angle: angle)
        case .image(let path):
            if let image = Self.fillImage(at: path) {
                layer.contents = image
                layer.contentsGravity = .resizeAspectFill
            } else {
                layer.backgroundColor = solid.cgColor   // unreadable file: plain slab, never a hole
            }
        }
    }

    /// A background photo decoded at most `maxPixels` on its long side: a Dock is never bigger,
    /// and a 50-megapixel photo decoded whole would hold hundreds of MB per Dock window.
    static func fillImage(at path: String, maxPixels: Int = 2048) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Unit-square start/end for a gradient running at `angle` degrees (0 = left to right,
    /// 90 = bottom to top, matching the layer's bottom-left origin).
    static func gradientPoints(angle: Double) -> (CGPoint, CGPoint) {
        let r = angle * .pi / 180
        let dx = CGFloat(cos(r)) / 2, dy = CGFloat(sin(r)) / 2
        return (CGPoint(x: 0.5 - dx, y: 0.5 - dy), CGPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    final class FillView: NSView {
        private let gradient: Bool
        var paint: ((CALayer) -> Void)?
        init(gradient: Bool) { self.gradient = gradient; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func makeBackingLayer() -> CALayer { gradient ? CAGradientLayer() : CALayer() }
        func repaint() {
            guard let layer else { return }
            effectiveAppearance.performAsCurrentDrawingAppearance { paint?(layer) }
        }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            repaint()
        }
    }
}
