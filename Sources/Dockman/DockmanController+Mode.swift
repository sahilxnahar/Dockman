import AppKit
import ConfigKit
import ServiceManagement
import DockKit
import Foundation

/// The two ways Dockman can sit alongside the macOS Dock (chosen on first launch,
/// switchable in Settings ▸ General).
extension DockmanController {
    /// `recording: false` for the automatic Replace→Keep fallback, which the edit before it already recorded.
    func setMode(_ mode: DockmanMode, recording: Bool = true) {
        // Re-confirming the current mode (Welcome guide ▸ Continue) must change nothing.
        guard config.global.mode != mode else { return }
        // Never undo back to "no mode chosen": the first choice starts the history afresh.
        if config.global.mode == nil { undoStack.removeAll(); redoStack.removeAll(); publishUndo() }
        else if recording { recordUndo() }   // a switch turns Docks on and off, so undo must step back over it
        config.global.mode = mode
        switch mode {
        case .replace:
            // Reuse an existing mirror Dock rather than stacking a second copy.
            if let i = config.docks.firstIndex(where: \.mirrorsSystemDock) {
                config.docks[i].enabled = true
            } else {
                config.docks.insert(makeMacDockCopy(name: "Mac Dock"), at: 0)
            }
            // Replace means one Dock: the synced one. Extra Docks are turned off, not deleted,
            // and remembered so Keep can bring them back.
            for i in config.docks.indices where !config.docks[i].mirrorsSystemDock && config.docks[i].enabled {
                config.docks[i].enabled = false
                config.global.pausedByReplace.append(config.docks[i].id)
            }
            persistAndReconcile()
            setHideSystemDock(true)
        case .addOn:
            // The real Dock is back, so a mirror of it would only duplicate it.
            let paused = Set(config.global.pausedByReplace)
            for i in config.docks.indices {
                if config.docks[i].mirrorsSystemDock { config.docks[i].enabled = false }
                if paused.contains(config.docks[i].id) { config.docks[i].enabled = true }
            }
            config.global.pausedByReplace = []
            persistAndReconcile()
            setHideSystemDock(false)
        }
        onStateChanged?()
    }

    /// A Dock that mirrors the macOS Dock live, on every desktop, matching its side,
    /// icon size and magnification so switching over feels like nothing changed.
    func makeMacDockCopy(name: String) -> DockModel {
        var dock = makeDefaultDock(name: name)
        dock.binding = .allSpaces
        dock.mirrorsSystemDock = true
        dock.items = SystemDockMirror.items()
        let layout = SystemDock.layout
        dock.appearance.edge = layout.edge
        dock.appearance.iconSize = layout.iconSize
        dock.appearance.magnification = layout.magnification
        dock.appearance.magnificationScale = layout.magnificationScale
        // Hide like the macOS Dock did before Dockman took over.
        dock.behavior.autoHide = SystemDock.saved?.autohide ?? (config.global.hideSystemDock
            ? (config.global.priorDockAutohide ?? false) : SystemDock.autohide)
        return dock
    }

    /// Two-way sync: when a mirror Dock's pinned apps change here, tell the macOS Dock.
    /// Only while Dockman is replacing the Dock: in Keep mode the macOS Dock is visible
    /// and every write restarts it. Debounced, so a burst of edits restarts it once.
    func pushMirrorEdits(from old: DockModel, to new: DockModel) {
        guard new.mirrorsSystemDock, new.enabled, config.global.mode == .replace else { return }
        SystemDockMirror.removedPaths = MacDockPrefs.removedPaths(SystemDockMirror.removedPaths,
                                                                  old: old.items, new: new.items)
        let apps = SystemDockMirror.pinnedApps(new.items), others = MacDockPrefs.otherPaths(new.items)
        guard apps != SystemDockMirror.pinnedApps(old.items) || others != MacDockPrefs.otherPaths(old.items) else { return }
        Self.pendingMirrorWrite?.cancel()
        // Cleared once it runs, so the quit-time flush never replays a finished, stale write.
        let work = DispatchWorkItem {
            Self.pendingMirrorWrite = nil
            SystemDockMirror.writeLayout(apps: apps, others: others)
            // Dockman's own change, not an outside one.
            SystemDockMirror.lastKnownApps = apps
            SystemDockMirror.lastKnownOthers = others
        }
        Self.pendingMirrorWrite = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private static var pendingMirrorWrite: DispatchWorkItem?

    /// Undo, redo and profiles replace whole Docks; send their app changes to the macOS Dock too.
    func pushMirrorEdits(from old: [DockModel]) {
        let byID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for dock in config.docks { if let before = byID[dock.id] { pushMirrorEdits(from: before, to: dock) } }
    }

    /// Run a write still waiting out its debounce, so an edit made just before quitting isn't lost.
    func flushMirrorWrite() {
        guard let work = Self.pendingMirrorWrite, !work.isCancelled else { return }
        Self.pendingMirrorWrite = nil
        work.perform()
    }
}

extension DockmanController {
    // MARK: - Launch at login (SMAppService)

    var isLoginItemEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Re-assert the saved preference against the actual system state on launch.
    func syncLoginItem() {
        let status = SMAppService.mainApp.status
        NSLog("Dockman: login-item status = \(status.rawValue) (pref=\(config.global.launchAtLogin))")
        if config.global.launchAtLogin, status != .enabled {
            try? SMAppService.mainApp.register()
        } else if !config.global.launchAtLogin, status == .enabled {
            try? SMAppService.mainApp.unregister()
        }
    }

    func toggleLaunchAtLogin() {
        let enable = !isLoginItemEnabled
        do {
            if enable {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
            else      { try SMAppService.mainApp.unregister() }
            config.global.launchAtLogin = enable
            try? store.save(config)
        } catch {
            NSLog("Dockman: login-item toggle failed: \(error.localizedDescription)")
            // requiresApproval → point the user to System Settings.
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                // Without Dockman at login, a Replace-mode Mac starts with no Dock until the guard job runs.
                let alert = NSAlert()
                alert.messageText = "Dockman couldn't \(enable ? "turn on" : "turn off") Open at Login"
                let notInApps = !Bundle.main.bundlePath.hasPrefix("/Applications/")
                alert.informativeText = error.localizedDescription
                    + (notInApps ? "\n\nDockman is running from \(Bundle.main.bundlePath). Move it to the Applications folder and try again." : "")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
        onStateChanged?()
    }
}
