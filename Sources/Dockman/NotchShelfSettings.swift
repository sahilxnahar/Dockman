import SwiftUI
import ConfigKit
import DockKit

/// Settings for the notch shelf: hover the camera notch to grow it into a small shelf.
struct NotchShelfSettingsSection: View {
    @State private var prefs = NotchShelfPrefs.load()

    var body: some View {
        Section {
            Toggle("Notch Shelf", isOn: $prefs.enabled)
            Toggle("Show on displays without a notch", isOn: $prefs.showWithoutNotch)
                .disabled(!prefs.enabled)
        } header: {
            Text("Notch Shelf")
        } footer: {
            Text("Rest the pointer on the camera notch, or drag files onto it, to open the Shelf with the time, battery and next event. Esc or moving away closes it. Without a notch, the top centre of the screen is used.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: prefs) { _, new in new.save() }
    }
}

/// Runs the notch shelf from its saved settings and restarts it when Settings change them.
final class NotchShelfController {
    static let shared = NotchShelfController()
    private let shelf = NotchShelf()
    private var token: NSObjectProtocol?

    func start() {
        shelf.start(NotchShelfPrefs.load())
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(forName: NotchShelfPrefs.changed, object: nil, queue: .main) { [shelf] _ in
            shelf.start(NotchShelfPrefs.load())
        }
    }
}
