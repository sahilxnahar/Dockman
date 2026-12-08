import SwiftUI
import ConfigKit

/// What Settings search looks through: each section with the labels of its rows.
/// `page` is "General" or a `DockPage` raw value.
/// shortcut: hand-kept list, so a new row must be added here to be findable; upgrade to
/// labels collected from the views if this drifts.
let settingsSearchIndex: [SettingsSearchEntry] = [
    .init(page: "General", title: "Startup", keywords: ["Start at Login", "Launch"]),
    .init(page: "General", title: "Your Mac's Dock", keywords: ["Mode", "Replace and sync", "Keep my Dock", "macOS Dock", "System Dock"]),
    .init(page: "General", title: "Accessibility", keywords: ["Running Indicator", "Dot", "Bar", "Ring", "Label Font", "Bold labels",
                                                              "High contrast", "Label Size", "Big targets", "Sounds", "Dwell to click", "Dwell Time"]),
    .init(page: "General", title: "Keyboard", keywords: ["⌃⌘1–9 open the Dock's icons", "Navigate", "Show/hide a dock", "Shortcut", "Hotkey"]),
    .init(page: "General", title: "Double-Tap a Modifier", keywords: ["Modifier", "Double tap", "Shortcut", "Hotkey"]),
    .init(page: "General", title: "App Shortcuts", keywords: ["Add App Shortcut", "Suggested", "Shortcut", "Hotkey"]),
    .init(page: "General", title: "File Tray", keywords: ["File Tray at Screen Edge", "Edge", "Tray", "Files"]),
    .init(page: "General", title: "Windows", keywords: ["Restore window positions when displays reconnect", "Workspace", "Displays"]),
    .init(page: "General", title: "Browser Tabs", keywords: ["Show browser tabs in previews", "Safari", "Chrome"]),
    .init(page: "General", title: "Dim Background Windows", keywords: ["Dim", "Strength", "Dim other displays too", "Focus"]),
    .init(page: "General", title: "Tiled Windows", keywords: ["Resize side-by-side windows together", "Tiling"]),
    .init(page: "General", title: "Snap Layouts", keywords: ["Snap layouts when dragging a window", "Tiling"]),
    .init(page: "General", title: "Sync", keywords: ["Sync settings through a folder", "iCloud", "Restore Previous Settings"]),
    .init(page: "General", title: "Scripts", keywords: ["Run my scripts on events", "Automation"]),
    .init(page: "General", title: "Notch Shelf", keywords: ["Show on displays without a notch", "Shelf", "Notch"]),
    .init(page: "General", title: "Docks", keywords: ["Add Left Dock", "Add Right Dock", "Vertical", "Side", "Add Dock on Current Desktop", "Add Copy of the macOS Dock", "Export Docks", "Import Docks"]),
    .init(page: "General", title: "Window Previews", keywords: ["Memory", "Clear"]),
    .init(page: "General", title: "About", keywords: ["Version", "Scripting", "URL"]),
    .init(page: "Items", title: "Items", keywords: ["Add Item", "App", "File", "Folder", "App Folder", "Separator", "Spacer",
                                                     "Running Apps", "Widget", "Reorder"]),
    .init(page: "Appearance", title: "Look", keywords: ["Style", "Icon Size", "Magnification", "Magnification Size", "Magnification Spread",
                                                         "Corner Radius", "Float Above the Edge", "Attach When a Window Touches It",
                                                         "Background Opacity", "Tint"]),
    .init(page: "Appearance", title: "Background", keywords: ["Background", "Colour", "Color", "Gradient", "End Colour", "Angle"]),
    .init(page: "Appearance", title: "Motion", keywords: ["Hover", "Grow", "Lift", "Glow", "App Launch", "Bounce", "Pulse", "Speed", "Animation"]),
    .init(page: "Behavior", title: "When It Shows", keywords: ["Sync with the macOS Dock", "Show During Focus", "Show While App Is Active"]),
    .init(page: "Behavior", title: "Behavior", keywords: ["Auto-hide", "Reveal Delay", "Hide", "Hide Delay", "Push against the edge to show",
                                                           "Reveal from Corner", "Collapsed to a button", "Show/Hide Shortcut", "Middle-Click an App",
                                                           "Trackpad Gestures", "Smart badges", "One dot per open window", "Window previews",
                                                           "Window Previews Open", "Group Open Apps into a Stack",
                                                           "Summon windows to this screen", "Show over fullscreen apps"]),
    .init(page: "Behavior", title: "Taskbar", keywords: ["Show Windows As", "Chip Width", "Group windows of the same app",
                                                          "Only show windows on the current desktop"]),
    .init(page: "Behavior", title: "Duplicate or Delete", keywords: ["Duplicate Dock", "Delete Dock", "Remove"]),
    .init(page: "Placement", title: "Monitors & Desktops", keywords: ["Monitor", "Display", "Screen", "Desktop", "Space"]),
    .init(page: "Placement", title: "Layout", keywords: ["Position", "Alignment", "Floating island", "Rows", "Columns", "Margin",
                                                          "Screen Edge Gap", "Lock layout"]),
]

/// Sidebar rows shown while the search field has text. Picking one opens its page;
/// Dock pages open on the Dock already selected, or the first Dock.
struct SettingsSearchResults: View {
    @ObservedObject var controller: DockmanController
    @ObservedObject var tab: SettingsTabModel

    var body: some View {
        let dockID = targetDock
        let hits = settingsSearchIndex.filter { $0.matches(tab.query) && ($0.page == "General" || dockID != nil) }
        if hits.isEmpty {
            Text("No settings match").foregroundStyle(.secondary)
        } else {
            Section("Results") {
                ForEach(hits, id: \.self) { entry in
                    Button { open(entry, dockID) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                            Text([entry.page == "General" ? "General" : "Dock ▸ \(entry.page)",
                                  entry.matchedKeyword(tab.query)].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var targetDock: UUID? {
        if case .dock(let id) = tab.selection, controller.dock(id) != nil { return id }
        return controller.config.docks.first?.id
    }

    private func open(_ entry: SettingsSearchEntry, _ dockID: UUID?) {
        if let page = DockPage(rawValue: entry.page), let dockID {
            tab.page = page
            tab.selection = .dock(dockID)
        } else {
            tab.selection = .general
        }
    }
}
