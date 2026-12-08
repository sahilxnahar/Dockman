import SwiftUI
import ConfigKit

/// The switch for snap layouts (drag a window into a display's menu bar to pick where it goes).
struct SnapLayoutsSettingsSection: View {
    @State private var prefs = SnapPrefs.load()

    /// macOS's "Drag windows to top of screen to enter Mission Control" (Desktop & Dock); on when unset.
    private var missionControlOnTopDrag: Bool {
        let v = CFPreferencesCopyAppValue("enterMissionControlByTopWindowDrag" as CFString, "com.apple.dock" as CFString)
        return (v as? Bool) ?? true
    }

    var body: some View {
        Section {
            Toggle("Snap layouts when dragging a window to the top of the screen", isOn: $prefs.enabled)
        } header: {
            Text("Snap Layouts")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Drag a window by its title bar and hold the pointer in the menu bar of a display, then release it over a layout. Esc or moving away cancels. Needs Accessibility access.")
                if missionControlOnTopDrag {
                    Text("macOS's \u{201C}Drag windows to top of screen to enter Mission Control\u{201D} is on: stop in the menu bar, short of the very top edge, or Mission Control opens instead. You can turn it off in System Settings \u{203A} Desktop & Dock.")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: prefs) { _, new in new.save() }
    }
}
