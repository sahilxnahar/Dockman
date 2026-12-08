import SwiftUI
import ConfigKit

/// Settings for dimming every window except the front one.
struct DimSettingsSection: View {
    @State private var prefs = DimPrefs.load()

    var body: some View {
        Section {
            Toggle("Dim background windows", isOn: $prefs.enabled)
            VStack(alignment: .leading) {
                LabeledContent("Strength", value: "\(Int((prefs.opacity * 100).rounded())) %")
                Slider(value: $prefs.opacity, in: DimPrefs.opacityRange, step: 0.05)
                    .accessibilityLabel("Dim strength")
                    .accessibilityValue("\(Int((prefs.opacity * 100).rounded())) percent")
            }
            .disabled(!prefs.enabled)
            Toggle("Dim other displays too", isOn: $prefs.dimOtherDisplays)
                .disabled(!prefs.enabled)
        } header: {
            Text("Dim Background Windows")
        } footer: {
            Text("Shades every window behind the one you're working in. Pauses on the desktop, in full screen, and while a Dockman window is in front. Needs no permission.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: prefs) { _, new in new.save() }
        // The menu-bar toggle can change this too.
        .onReceive(NotificationCenter.default.publisher(for: DimPrefs.changed)) { _ in prefs = DimPrefs.load() }
    }
}
