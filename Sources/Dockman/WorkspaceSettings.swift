import SwiftUI
import ConfigKit

/// Window layouts across display changes, plus a note on stashing windows at a screen edge.
struct WorkspaceSettingsSection: View {
    @State private var prefs = WorkspacePrefs.load()

    var body: some View {
        Section {
            Toggle("Restore window positions when displays reconnect", isOn: $prefs.restoreLayouts)
        } header: {
            Text("Windows")
        } footer: {
            Text("With two or more displays, Dockman notes where windows are about once a minute and puts them back when that set of displays returns. Right-click a running app and choose Stash Window to slide its window to the screen edge; click the app to bring it back. Needs Accessibility.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: prefs) { _, new in new.save() }
    }
}
