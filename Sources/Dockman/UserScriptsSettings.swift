import AppKit
import SwiftUI
import DockKit

/// Turns system events into `UserScripts.fire`. Observers exist only while the switch is on.
final class UserScriptEvents {
    static let shared = UserScriptEvents()
    private let scripts = UserScripts.shared
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private let focus = FocusMonitor()
    private var pending: [UserScripts.Event: DispatchWorkItem] = [:]

    func start() {
        apply()
        NotificationCenter.default.addObserver(forName: UserScripts.changed, object: nil, queue: .main) { [weak self] _ in
            self?.apply()
        }
    }

    private func apply() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
        focus.stop(); focus.onChange = nil
        pending.values.forEach { $0.cancel() }; pending = [:]
        guard UserScripts.isEnabled() else { return }

        let ws = NSWorkspace.shared.notificationCenter
        let appEvents: [(Notification.Name, UserScripts.Event)] = [
            (NSWorkspace.didLaunchApplicationNotification, .appLaunched),
            (NSWorkspace.didTerminateApplicationNotification, .appQuit),
            (NSWorkspace.didActivateApplicationNotification, .appActivated),
        ]
        for (name, event) in appEvents {
            observe(ws, name) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.scripts.fire(event, .init(appName: app?.localizedName, bundleID: app?.bundleIdentifier,
                                                appPath: app?.bundleURL?.path, pid: app?.processIdentifier))
            }
        }
        observe(ws, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] _ in self?.debounced(.spaceChanged) }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in
            self?.debounced(.displaysChanged)
        }
        observe(ws, NSWorkspace.didWakeNotification) { [weak self] _ in self?.scripts.fire(.wake, self?.basics() ?? .init()) }
        observe(ws, NSWorkspace.willSleepNotification) { [weak self] _ in self?.scripts.fire(.sleep, self?.basics() ?? .init()) }
        focus.onChange = { [weak self] in
            guard let self else { return }
            scripts.fire(.focusModeChanged, basics())
        }
        focus.start()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ block: @escaping (Notification) -> Void) {
        tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: block)))
    }

    private func basics() -> UserScripts.Context {
        .init(displays: NSScreen.screens.count, focusModes: focus.activeModeNames.sorted())
    }

    /// Display and Space changes come in bursts; run once 0.5 s after the last one.
    private func debounced(_ event: UserScripts.Event) {
        pending[event]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pending[event] = nil
            scripts.fire(event, basics())
        }
        pending[event] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}

/// Settings ▸ General: the switch, the folder, the log, and what was found.
struct UserScriptsSettingsSection: View {
    @State private var enabled = UserScripts.isEnabled()
    @State private var found: [UserScripts.Found] = []
    private let scripts = UserScripts.shared

    var body: some View {
        Section {
            Toggle("Run my scripts on events", isOn: $enabled)
            HStack {
                Button("Open Scripts Folder") {
                    scripts.ensureFolder()
                    NSWorkspace.shared.open(scripts.folder)
                    refresh()
                }
                Button("Open Log") {
                    let log = scripts.logURL
                    if FileManager.default.fileExists(atPath: log.path) { NSWorkspace.shared.open(log) } else { NSSound.beep() }
                }
                Button("Refresh") { refresh() }
            }
            if found.isEmpty {
                Text("No scripts yet.").foregroundStyle(.secondary)
            }
            ForEach(UserScripts.Event.allCases, id: \.self) { event in
                let mine = found.filter { $0.event == event }
                if !mine.isEmpty {
                    LabeledContent(event.rawValue) {
                        VStack(alignment: .trailing) {
                            ForEach(mine, id: \.name) { f in
                                Text(f.problem.map { "\(f.name) — skipped: \($0)" } ?? f.name)
                                    .foregroundStyle(f.problem == nil ? .primary : .secondary)
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Scripts")
        } footer: {
            Text("Runs executable files you put in the Scripts folder when an app launches, quits or comes forward, "
                 + "displays or Desktops change, Focus changes, or the Mac sleeps or wakes. Name a file after its event, "
                 + "like appLaunched.sh. Scripts run as you, so only add ones you trust. The folder's README lists the details.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { refresh() }
        .onChange(of: enabled) { _, on in UserScripts.setEnabled(on) }
    }

    private func refresh() { found = scripts.scan() }
}
