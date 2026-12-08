import SwiftUI
import ConfigKit

/// Settings for the file tray that slides in at a screen edge while files are dragged.
struct TraySettingsSection: View {
    @State private var prefs = TrayPrefs.load()

    var body: some View {
        Section {
            Toggle("File Tray at Screen Edge", isOn: $prefs.enabled)
            Picker("Edge", selection: $prefs.edge) {
                Text("Left").tag(TrayPrefs.Edge.left)
                Text("Right").tag(TrayPrefs.Edge.right)
            }
            .disabled(!prefs.enabled)
            Toggle("Also show when the pointer rests at the edge for 1 s", isOn: $prefs.showOnHover)
                .disabled(!prefs.enabled)
        } header: {
            Text("File Tray")
        } footer: {
            Text("Drag files to the edge of any display to park them. The tray holds the same items as the Shelf widget; files stay where they are.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: prefs) { _, new in new.save() }
    }
}
