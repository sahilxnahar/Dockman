import SwiftUI
import ConfigKit

/// Dragging the edge two windows share resizes both.
struct TiledResizeSettingsSection: View {
    @State private var prefs = TiledResizePrefs.load()

    var body: some View {
        Section {
            Toggle("Resize side-by-side windows together", isOn: $prefs.enabled)
        } footer: {
            Text("When two windows touch edge to edge, dragging that edge resizes both, so one shrinks as the other grows. Needs Accessibility.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: prefs) { _, new in new.save() }
    }
}
