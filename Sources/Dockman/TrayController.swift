import AppKit
import ConfigKit
import DockKit

/// Runs the edge file tray from its saved settings and restarts it when Settings change them.
final class TrayController {
    static let shared = TrayController()
    private let tray = EdgeTray()
    private var token: NSObjectProtocol?

    func start() {
        tray.start(TrayPrefs.load())
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(forName: TrayPrefs.changed, object: nil, queue: .main) { [tray] _ in
            tray.start(TrayPrefs.load())
        }
    }
}
