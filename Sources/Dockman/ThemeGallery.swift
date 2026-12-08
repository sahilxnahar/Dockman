import SwiftUI
import ConfigKit

/// Grid of preset swatches; clicking one applies it to the dock through `applyTheme`.
struct ThemeGallery: View {
    @ObservedObject var controller: DockmanController
    let dockID: UUID
    let appearance: Appearance

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
            ForEach(Appearance.themes, id: \.name) { theme in
                let selected = Self.matches(appearance, theme)
                Button { controller.applyTheme(dockID, theme) } label: {
                    VStack(spacing: 4) {
                        ThemeSwatch(theme: theme)
                            .overlay(RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
                        Text(theme.name).font(.caption).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(theme.name) theme")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help("Apply the \(theme.name) look: style, tint, corners, opacity and background")
            }
        }
        .padding(.vertical, 4)
    }

    /// The dock currently shows exactly this theme's values.
    static func matches(_ a: Appearance, _ t: Appearance.Theme) -> Bool {
        var copy = a
        copy.apply(t)
        return copy == a
    }
}

/// A small stand-in dock: the theme's background, corners and opacity, with dots for icons.
private struct ThemeSwatch: View {
    let theme: Appearance.Theme

    var body: some View {
        // Swatch is ~1/3 dock height, so corners are scaled to match.
        let shape = RoundedRectangle(cornerRadius: min(theme.cornerRadius / 3, 14), style: .continuous)
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .windowBackgroundColor))
            Rectangle().fill(LinearGradient(colors: [.blue.opacity(0.35), .purple.opacity(0.35)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            background.opacity(theme.style == .minimal && theme.fill == nil ? 0 : theme.backgroundOpacity)
                .clipShape(shape)
                .frame(width: 76, height: 26)
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill([Color.red, .orange, .green, .blue][i]).frame(width: 12, height: 12)
                }
            }
        }
        .frame(height: 48)
    }

    @ViewBuilder private var background: some View {
        let a = theme.fillHex.flatMap { Color(dockHex: $0) }
        let b = theme.fillHex2.flatMap { Color(dockHex: $0) }
        switch theme.fill {
        case .gradient? where a != nil && b != nil:
            let r = theme.gradientAngle * .pi / 180
            let dx = cos(r) / 2, dy = sin(r) / 2
            LinearGradient(colors: [a!, b!], startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                           endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
        case .color? where a != nil:
            a!
        default:
            let tint = theme.tintHex.flatMap { Color(dockHex: $0) }
            if theme.style == .solid {
                tint ?? Color(nsColor: .controlBackgroundColor)
            } else {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    (tint ?? .clear).opacity(0.3)
                }
            }
        }
    }
}
