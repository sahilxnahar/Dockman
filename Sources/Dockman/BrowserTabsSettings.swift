import SwiftUI
import ConfigKit

/// Browser tabs in window previews. Off by default because macOS asks for Automation per browser.
struct BrowserTabsSettingsSection: View {
    @State private var prefs = BrowserTabPrefs.load()

    var body: some View {
        Section {
            Toggle("Show browser tabs in previews", isOn: $prefs.enabled)
        } header: {
            Text("Browser Tabs")
        } footer: {
            Text(prefs.enabled
                 ? "Works with Safari, Chrome, Brave, Edge, Arc and Chromium. The first time you preview each browser, macOS asks whether Dockman may control it; choose Allow to see its tabs. You can change this later in System Settings ▸ Privacy & Security ▸ Automation."
                 : "Lists each browser window's tabs in its preview; click a tab to switch to it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: prefs) { _, new in new.save() }
    }
}
