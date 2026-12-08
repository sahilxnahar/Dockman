import AppKit

/// Remember/forget logic for Show Desktop, kept pure so it can be tested.
struct ShowDesktopState: Equatable {
    enum Step: Equatable { case hide([pid_t]), unhide([pid_t]), nothing }

    private(set) var hidden: [pid_t] = []

    /// First click hides the apps that have visible windows; the next click unhides exactly those.
    mutating func toggle(visible: [pid_t]) -> Step {
        if !hidden.isEmpty {
            defer { hidden = [] }
            return .unhide(hidden)
        }
        hidden = visible
        return visible.isEmpty ? .nothing : .hide(visible)
    }

    /// The user brought one of the hidden apps back themselves: the saved set no longer applies.
    mutating func activated(_ pid: pid_t) {
        if hidden.contains(pid) { hidden = [] }
    }
}

/// Windows-style Show Desktop using only public NSRunningApplication hide/unhide.
enum ShowDesktop {
    private static var state = ShowDesktopState()
    private static var observer: NSObjectProtocol?
    /// macOS activates the next app while ours hide; those activations aren't the user's.
    private static var ignoreActivationsUntil = Date.distantPast

    static func toggle() {
        startObserving()
        switch state.toggle(visible: appsWithVisibleWindows()) {
        case .hide(let pids):
            // Activate Dockman first so hiding the front app doesn't activate (and unhide) another one.
            NSApp.activate(ignoringOtherApps: true)
            ignoreActivationsUntil = Date().addingTimeInterval(1)
            pids.compactMap(NSRunningApplication.init(processIdentifier:)).forEach { $0.hide() }
        case .unhide(let pids):
            pids.compactMap(NSRunningApplication.init(processIdentifier:)).forEach { $0.unhide() }
        case .nothing:
            break
        }
    }

    /// Regular apps (not Dockman) that own at least one on-screen, normal-level window.
    private static func appsWithVisibleWindows() -> [pid_t] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let owners = Set(info.compactMap { w -> pid_t? in
            guard (w[kCGWindowLayer as String] as? Int) == 0 else { return nil }
            return w[kCGWindowOwnerPID as String] as? pid_t
        })
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isHidden && $0.processIdentifier != me
                && owners.contains($0.processIdentifier) }
            .map(\.processIdentifier)
    }

    private static func startObserving() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            guard Date() >= ignoreActivationsUntil,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            state.activated(app.processIdentifier)
        }
    }
}
