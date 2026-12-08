import AppKit
import SwiftUI
import ConfigKit

/// First-run window: pick how Dockman works with the macOS Dock, then a few tips.
/// Shown until a mode is picked; reopen from the menu bar ▸ Welcome Guide.
private final class WelcomeModel: ObservableObject {
    // An ObservableObject instead of @State: the @State macro plugin ships only with full Xcode.
    @Published var mode: DockmanMode?
}

private struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
    let choose: (DockmanMode) -> Void
    let openSettings: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Welcome to Dockman")
                .font(.largeTitle.weight(.semibold))
            Text("How should Dockman work with your Mac's Dock?")
                .font(.title3)
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            HStack(alignment: .top, spacing: 16) {
                ModeOption(mode: .addOn, selection: $model.mode,
                           title: "Keep my Dock",
                           detail: "Your Mac's Dock stays as it is. Add small floating Docks and place them anywhere on screen. Dockman runs quietly in the menu bar.")
                ModeOption(mode: .replace, selection: $model.mode,
                           title: "Replace and sync",
                           detail: "Dockman takes over with the same apps as your Dock, kept in sync. Hides itself until you need it. Quit Dockman and your Mac's Dock comes back.")
            }
            .padding(.top, 24)

            Text("You can switch anytime in Settings ▸ General.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 14)

            Divider().padding(.vertical, 20)

            VStack(alignment: .leading, spacing: 10) {
                Tip(symbol: "hand.draw", text: "Drag apps, files or folders onto a Dock. Drag icons to reorder.")
                Tip(symbol: "cursorarrow.click.2", text: "Right-click an icon for its menu, windows and settings.")
                Tip(symbol: "keyboard", text: "⌃⌥Space searches and opens apps. ⌃⌥0 moves through a Dock with the keyboard. Change these in Settings ▸ General.")
            }

            HStack {
                Button("Open Settings") { commit(); openSettings(); close() }
                    .disabled(model.mode == nil)
                Spacer()
                Button("Continue") { commit(); close() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.mode == nil)
            }
            .padding(.top, 24)
        }
        .padding(32)
        .frame(width: 620)
    }

    private func commit() {
        if let mode = model.mode { choose(mode) }
    }
}

/// One selectable mode: a small drawing of the screen above its name, like the
/// Appearance picker in System Settings.
private struct ModeOption: View {
    let mode: DockmanMode
    @SwiftUI.Binding var selection: DockmanMode?
    let title: String
    let detail: String

    private var selected: Bool { selection == mode }

    var body: some View {
        Button { selection = mode } label: {
            VStack(alignment: .leading, spacing: 10) {
                ModePreview(mode: mode)
                    .frame(height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12),
                                          lineWidth: selected ? 3 : 1)
                    )
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    Text(title).font(.headline)
                }
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A desktop sketch: Dockman's Dock (accent) for Replace, the stock Dock (gray) plus a
/// small floating extra Dock for Keep.
private struct ModePreview: View {
    let mode: DockmanMode

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [Color(nsColor: .systemTeal).opacity(0.55),
                                        Color(nsColor: .systemIndigo).opacity(0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if mode == .replace {
                    dock(count: 7, width: w * 0.62, tint: .accentColor)
                        .padding(.bottom, 8)
                } else {
                    dock(count: 7, width: w * 0.62, tint: .white)
                        .padding(.bottom, 8)
                    dock(count: 3, width: w * 0.24, tint: .accentColor)
                        .rotationEffect(.degrees(90))
                        .position(x: w - 18, y: h * 0.42)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func dock(count: Int, width: CGFloat, tint: Color) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(tint.opacity(0.9))
                    .frame(width: 11, height: 11)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(width: width)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

private struct Tip: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

final class WelcomeWindowController {
    private var window: NSWindow?
    private let model = WelcomeModel()

    func show(current: DockmanMode?, choose: @escaping (DockmanMode) -> Void, openSettings: @escaping () -> Void) {
        model.mode = current
        if window == nil {
            let view = WelcomeView(model: model, choose: choose, openSettings: openSettings,
                                   close: { [weak self] in self?.window?.close() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Welcome to Dockman"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // A menu-bar app isn't always allowed to come forward at launch; make sure it's seen.
        window?.orderFrontRegardless()
    }
}
