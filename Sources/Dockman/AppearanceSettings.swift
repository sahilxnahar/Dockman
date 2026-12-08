import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ConfigKit
import DockKit

/// The Appearance page of a Dock's settings: look, custom background and motion.
struct AppearanceSettingsSections: View {
    @ObservedObject var controller: DockmanController
    let dockID: UUID
    let dock: DockModel
    @State private var previewImage: NSImage?  // decoded once per path, not on every re-render

    private let tints: [(String, String?)] = [
        ("Default", nil), ("Blue", "#0A84FF"), ("Purple", "#BF5AF2"),
        ("Pink", "#FF375F"), ("Orange", "#FF9F0A"), ("Green", "#30D158"), ("Gray", "#8E8E93"),
    ]

    var body: some View {
        Section("Look") {
            ThemeGallery(controller: controller, dockID: dockID, appearance: dock.appearance)
            Picker("Style", selection: Binding(
                get: { dock.appearance.style }, set: { controller.setStyle(dockID, $0) })) {
                ForEach([Appearance.Style.liquidGlass, .classic, .solid, .minimal], id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
            VStack(alignment: .leading) {
                LabeledContent("Icon Size", value: "\(Int(dock.appearance.iconSize)) px")
                Slider(value: Binding(
                    get: { dock.appearance.iconSize },
                    set: { controller.setIconSize(dockID, $0) }), in: 24...128, step: 4)
            }
            Toggle("Magnification", isOn: Binding(
                get: { dock.appearance.magnification },
                set: { controller.setMagnification(dockID, $0) }))

            if dock.appearance.magnification {
                VStack(alignment: .leading) {
                    LabeledContent("Magnification Size",
                                   value: String(format: "%.1f×", dock.appearance.magnificationScale))
                    Slider(value: Binding(
                        get: { dock.appearance.magnificationScale },
                        set: { controller.setMagnificationScale(dockID, $0) }), in: 1.1...2.2, step: 0.1)
                }
                .help("How large icons grow under the cursor")
                VStack(alignment: .leading) {
                    LabeledContent("Magnification Spread", value: "\(Int(dock.behavior.extras.magnifySpread)) icons")
                    Slider(value: Binding(
                        get: { dock.behavior.extras.magnifySpread },
                        set: { v in controller.mutate(dockID) { $0.behavior.extras.magnifySpread = v } }),
                           in: DockExtras.spreadRange, step: 1)
                }
                .help("How many neighbouring icons grow along with the one under the cursor")
            }
            VStack(alignment: .leading) {
                LabeledContent("Corner Radius", value: "\(Int(dock.appearance.cornerRadius)) px")
                Slider(value: Binding(
                    get: { dock.appearance.cornerRadius },
                    set: { controller.setCornerRadius(dockID, $0) }), in: 0...40, step: 1)
            }
            Toggle("Float Above the Edge", isOn: Binding(
                get: { dock.appearance.edgeGap > 0 },
                set: { controller.setEdgeGap(dockID, $0 ? Appearance.defaultEdgeGap : 0) }))
                .disabled(dock.appearance.floating)
                .help("Leave a gap between the Dock and the screen edge")
            Toggle("Attach When a Window Touches It", isOn: Binding(
                get: { dock.behavior.extras.attachWhenTouched },
                set: { v in controller.mutate(dockID) { $0.behavior.extras.attachWhenTouched = v } }))
                .disabled(dock.appearance.floating || dock.appearance.edgeGap == 0)
                .help("Drop flush against the edge with square corners while a window reaches the Dock, then float back")
            if dock.appearance.style != .minimal || dock.appearance.fill != nil {
                VStack(alignment: .leading) {
                    LabeledContent("Background Opacity", value: "\(Int(dock.appearance.backgroundOpacity * 100))%")
                    Slider(value: Binding(
                        get: { dock.appearance.backgroundOpacity },
                        set: { controller.setBackgroundOpacity(dockID, $0) }), in: 0.2...1, step: 0.05)
                }
            }
            HStack {
                Text("Tint")
                Spacer()
                ForEach(tints, id: \.0) { name, hex in
                    Circle()
                        .fill(hex.flatMap { Color(dockHex: $0) } ?? Color.secondary.opacity(0.25))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(dock.appearance.tintHex == hex ? Color.primary : .clear, lineWidth: 2))
                        .onTapGesture { controller.setTint(dockID, hex) }
                        .help(name)
                        .accessibilityLabel("\(name) tint")
                        .accessibilityAddTraits(.isButton)
                }
            }
        }

        backgroundSection

        Section("Motion") {
            Picker("Hover", selection: Binding(
                get: { dock.appearance.hoverEffect }, set: { controller.setHoverEffect(dockID, $0) })) {
                Text("Grow").tag(Appearance.HoverEffect.grow)
                Text("Lift").tag(Appearance.HoverEffect.lift)
                Text("Glow").tag(Appearance.HoverEffect.glow)
                Text("None").tag(Appearance.HoverEffect.none)
            }
            .pickerStyle(.segmented)
            Picker("App Launch", selection: Binding(
                get: { dock.appearance.launchEffect }, set: { controller.setLaunchEffect(dockID, $0) })) {
                Text("Bounce").tag(Appearance.LaunchEffect.bounce)
                Text("Pulse").tag(Appearance.LaunchEffect.pulse)
                Text("None").tag(Appearance.LaunchEffect.none)
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading) {
                LabeledContent("Speed", value: dock.appearance.motionSpeed < 0.9 ? "Relaxed" : dock.appearance.motionSpeed > 1.2 ? "Snappy" : "Normal")
                Slider(value: Binding(get: { dock.appearance.motionSpeed }, set: { controller.setMotionSpeed(dockID, $0) }),
                       in: 0.5...2, step: 0.1)
            }
            Text("Animations are skipped when Reduce Motion is on in macOS Accessibility settings.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Custom background

    private var appearance: Appearance { dock.appearance }

    private func set(_ change: @escaping (inout Appearance) -> Void) {
        controller.mutate(dockID) { change(&$0.appearance) }
    }

    private var backgroundSection: some View {
        Section {
            Picker("Background", selection: Binding(get: { appearance.fill }, set: { kind in
                set {
                    $0.fill = kind
                    // Start from visible colours so picking a kind changes the Dock at once.
                    if kind == .color || kind == .gradient, $0.fillHex == nil { $0.fillHex = "#2B2D31" }
                    if kind == .gradient, $0.fillHex2 == nil { $0.fillHex2 = "#5E5CE6" }
                }
            })) {
                Text("Style").tag(Appearance.Fill?.none)
                Text("Colour").tag(Appearance.Fill?.some(.color))
                Text("Gradient").tag(Appearance.Fill?.some(.gradient))
                Text("Image").tag(Appearance.Fill?.some(.image))
            }
            .pickerStyle(.segmented)

            if appearance.fill == .color || appearance.fill == .gradient {
                ColorPicker(appearance.fill == .gradient ? "Start Colour" : "Colour",
                            selection: colorBinding(\.fillHex), supportsOpacity: false)
            }
            if appearance.fill == .gradient {
                ColorPicker("End Colour", selection: colorBinding(\.fillHex2), supportsOpacity: false)
                VStack(alignment: .leading) {
                    LabeledContent("Angle", value: "\(Int(appearance.gradientAngle))°")
                    Slider(value: Binding(get: { appearance.gradientAngle },
                                          set: { v in set { $0.gradientAngle = v } }), in: 0...360, step: 15)
                        .accessibilityLabel("Gradient angle")
                        .accessibilityValue("\(Int(appearance.gradientAngle)) degrees")
                }
            }
            if appearance.fill == .image {
                HStack {
                    imagePreview
                    Button("Choose Image…") { chooseImage() }
                        .accessibilityHint("Pick a picture to fill the Dock's background")
                }
                .task(id: appearance.imagePath) { previewImage = appearance.imagePath.flatMap { NSImage(contentsOfFile: $0) } }
            }
        } header: {
            Text("Background")
        } footer: {
            Text("With Reduce Transparency or Increase Contrast on, a custom background shows as one solid colour.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var imagePreview: some View {
        if appearance.resolvedFill() != nil, let path = appearance.imagePath, let image = previewImage {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 96, height: 32).clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Background image: \((path as NSString).lastPathComponent)")
            Spacer()
        } else {
            Text(appearance.imagePath == nil ? "No image chosen" : "Image not found; using the style")
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func colorBinding(_ key: WritableKeyPath<Appearance, String?>) -> SwiftUI.Binding<Color> {
        SwiftUI.Binding(
            get: { appearance[keyPath: key].flatMap { Color(dockHex: $0) } ?? .gray },
            set: { color in
                guard let hex = Self.hex(NSColor(color)) else { return }
                set { $0[keyPath: key] = hex }
            })
    }

    static func hex(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        let v = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v[0], v[1], v[2])
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a picture for the Dock's background."
        panel.prompt = "Use Image"
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            set { $0.imagePath = url.path; $0.fill = .image }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }
}
