import SwiftUI
import ConfigKit

/// Settings ▸ General: sync settings between Macs through a folder (iCloud Drive, Dropbox, …).
struct SyncSettingsSection: View {
    @ObservedObject private var sync = SettingsSyncController.shared

    var body: some View {
        Section {
            Toggle("Sync settings through a folder", isOn: SwiftUI.Binding(
                get: { sync.prefs.enabled },
                set: { on in on && sync.prefs.folderURL == nil ? chooseFolder() : sync.setEnabled(on) }))
            LabeledContent("Folder") {
                HStack {
                    Text(sync.prefs.folderURL?.lastPathComponent ?? "None").foregroundStyle(.secondary)
                    Button("Choose Folder…") { chooseFolder() }
                }
            }
            if sync.prefs.enabled {
                LabeledContent("Last sync") {
                    HStack {
                        Text(statusLine).foregroundStyle(.secondary)
                        Button("Sync Now") { sync.syncNow() }
                    }
                }
                LabeledContent("Undo a sync") {
                    Button("Restore Previous Settings") { sync.restorePrevious() }
                        .disabled(!sync.hasBackup)
                }
            }
        } header: {
            Text("Sync")
        } footer: {
            Text("Docks, profiles, per-app settings, shortcuts and accessibility settings are shared. Each Mac keeps its own desktop and display choices, login item and system Dock setting. The newest change wins; the replaced copy is kept in Dockman's Application Support folder, and Restore Previous Settings brings it back.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var statusLine: String {
        let when = sync.prefs.lastSync.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never"
        return sync.prefs.status.map { "\(when) · \($0)" } ?? when
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        let iCloud = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let suggested = iCloud.appendingPathComponent("Dockman", isDirectory: true)
        let fm = FileManager.default
        panel.directoryURL = sync.prefs.folderURL
            ?? (fm.fileExists(atPath: suggested.path) ? suggested : fm.fileExists(atPath: iCloud.path) ? iCloud : nil)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sync.setFolder(url)
    }
}
