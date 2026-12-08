import Foundation

/// Custom backgrounds (colour, gradient, image) and one-click themes.
extension Appearance {
    /// "#RRGGBB" or "#RRGGBBAA" (the "#" optional), the forms `NSColor(hex:)` reads.
    public static func isHex(_ s: String) -> Bool {
        let body = s.hasPrefix("#") ? s.dropFirst() : Substring(s)
        return (body.count == 6 || body.count == 8) && body.allSatisfy(\.isHexDigit)
    }

    /// The custom background to draw, checked against what's on disk now.
    public enum ResolvedFill: Equatable, Sendable {
        case color(String)
        case gradient(String, String, angle: Double)
        case image(String)
        /// The one colour to use when the look must be flat and opaque (nil = system background).
        public var solidHex: String? {
            switch self {
            case .color(let h), .gradient(let h, _, _): return h
            case .image: return nil
            }
        }
    }

    /// nil means draw `style` as before: no fill chosen, a colour missing, or the image gone.
    public func resolvedFill(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> ResolvedFill? {
        let hex = fillHex.flatMap { Self.isHex($0) ? $0 : nil }
        switch fill {
        case .color?: return hex.map { .color($0) }
        case .gradient?:
            guard let a = hex, let b = fillHex2.flatMap({ Self.isHex($0) ? $0 : nil }) else { return nil }
            return .gradient(a, b, angle: Self.clamp(gradientAngle, 0, 360))
        case .image?: return imagePath.flatMap { fileExists($0) ? .image($0) : nil }
        case nil: return nil
        }
    }

    /// One-click looks: style + tint + corners + opacity, and optionally a custom fill.
    public struct Theme: Codable, Equatable, Sendable {
        public let name: String
        public let style: Style
        public let tintHex: String?
        public let cornerRadius: Double
        public let backgroundOpacity: Double
        public let fill: Fill?
        public let fillHex: String?
        public let fillHex2: String?
        public let gradientAngle: Double

        public init(name: String, style: Style, tintHex: String?, cornerRadius: Double, backgroundOpacity: Double,
                    fill: Fill? = nil, fillHex: String? = nil, fillHex2: String? = nil, gradientAngle: Double = 0) {
            self.name = name
            self.style = style
            self.tintHex = tintHex
            self.cornerRadius = cornerRadius
            self.backgroundOpacity = backgroundOpacity
            self.fill = fill
            self.fillHex = fillHex
            self.fillHex2 = fillHex2
            self.gradientAngle = gradientAngle
        }
    }
    public static let themes: [Theme] = [
        Theme(name: "Liquid Glass", style: .liquidGlass, tintHex: nil, cornerRadius: 22, backgroundOpacity: 1),
        Theme(name: "Frosted", style: .classic, tintHex: nil, cornerRadius: 18, backgroundOpacity: 1),
        Theme(name: "Midnight", style: .solid, tintHex: "#1C1C2E", cornerRadius: 16, backgroundOpacity: 0.92),
        Theme(name: "Ocean", style: .liquidGlass, tintHex: "#0A84FF", cornerRadius: 22, backgroundOpacity: 1),
        Theme(name: "Sunset", style: .solid, tintHex: "#FF6B3D", cornerRadius: 20, backgroundOpacity: 0.85),
        Theme(name: "Forest", style: .solid, tintHex: "#2E7D4F", cornerRadius: 14, backgroundOpacity: 0.9),
        Theme(name: "Square", style: .classic, tintHex: nil, cornerRadius: 4, backgroundOpacity: 1),
        Theme(name: "Pill", style: .classic, tintHex: nil, cornerRadius: 40, backgroundOpacity: 1),
        Theme(name: "Icons Only", style: .minimal, tintHex: nil, cornerRadius: 18, backgroundOpacity: 1),
        Theme(name: "Graphite", style: .solid, tintHex: nil, cornerRadius: 18, backgroundOpacity: 0.95,
              fill: .color, fillHex: "#2B2D31"),
        Theme(name: "Aurora", style: .solid, tintHex: nil, cornerRadius: 22, backgroundOpacity: 0.9,
              fill: .gradient, fillHex: "#7F5AF0", fillHex2: "#2CB1BC", gradientAngle: 30),
        Theme(name: "Peach", style: .solid, tintHex: nil, cornerRadius: 24, backgroundOpacity: 0.9,
              fill: .gradient, fillHex: "#FF9A8B", fillHex2: "#FF6A88", gradientAngle: 0),
        Theme(name: "Dusk", style: .solid, tintHex: nil, cornerRadius: 20, backgroundOpacity: 0.92,
              fill: .gradient, fillHex: "#141E30", fillHex2: "#243B55", gradientAngle: 90),
        Theme(name: "High Contrast", style: .solid, tintHex: nil, cornerRadius: 12, backgroundOpacity: 1,
              fill: .color, fillHex: "#000000"),
        Theme(name: "Pastel", style: .solid, tintHex: nil, cornerRadius: 24, backgroundOpacity: 0.9,
              fill: .gradient, fillHex: "#FBC2EB", fillHex2: "#A6C1EE", gradientAngle: 45),
    ]

    public mutating func apply(_ theme: Theme) {
        style = theme.style
        tintHex = theme.tintHex
        cornerRadius = theme.cornerRadius
        backgroundOpacity = theme.backgroundOpacity
        // A theme replaces the whole look, so a style-only theme clears a custom fill.
        fill = theme.fill
        fillHex = theme.fillHex
        fillHex2 = theme.fillHex2
        gradientAngle = theme.gradientAngle
    }
}
