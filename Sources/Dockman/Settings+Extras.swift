import SwiftUI
import ConfigKit
import DockKit

/// The per-Dock "extras" rows of the Behavior section: clicks, gestures, dots, badges, previews.
struct DockExtrasRows: View {
    @ObservedObject var controller: DockmanController
    let dockID: UUID
    let dock: DockModel

    var body: some View {
        Picker("Middle-Click an App", selection: Binding(
            get: { dock.behavior.extras.middleClick },
            set: { v in controller.mutate(dockID) { $0.behavior.extras.middleClick = v } })) {
            ForEach(DockExtras.MiddleClick.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Trackpad Gestures", isOn: Binding(
                get: { dock.behavior.extras.iconSwipes },
                set: { v in controller.mutate(dockID) { $0.behavior.extras.iconSwipes = v } }))
            Text("Swipe up on an app for its windows, down to hide it. Pinch the Dock for all apps.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Toggle("Smart badges", isOn: Binding(
            get: { dock.behavior.extras.smartBadges },
            set: { v in controller.mutate(dockID) { $0.behavior.extras.smartBadges = v } }))
            .help("Mark apps that are not responding, and Calendar or a video app when a meeting starts within 10 minutes")
        Toggle("One dot per open window", isOn: Binding(
            get: { dock.behavior.extras.dotPerWindow },
            set: { v in controller.mutate(dockID) { $0.behavior.extras.dotPerWindow = v } }))
            .help("Show up to three dots under a running app, one for each of its windows")
        Toggle("Window previews", isOn: Binding(
            get: { dock.behavior.windowPreviews }, set: { v in controller.mutate(dockID) { $0.behavior.windowPreviews = v } }))
            .help("See a running app's windows; click one to bring it forward")
        Picker("Window Previews Open", selection: Binding(
            get: { dock.behavior.extras.previewTrigger },
            set: { v in controller.mutate(dockID) { $0.behavior.extras.previewTrigger = v } })) {
            ForEach(DockExtras.PreviewTrigger.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .disabled(!dock.behavior.windowPreviews)
        Toggle("Group Open Apps into a Stack", isOn: Binding(
            get: { dock.behavior.extras.groupRunningApps },
            set: { v in controller.mutate(dockID) { $0.behavior.extras.groupRunningApps = v } }))
            .help("Running apps that aren't pinned share one Open Apps icon; click it to pick one, hold ⌥ to hide one")
    }
}
