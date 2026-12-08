import AppKit
import ConfigKit
import DockKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: DockmanController!
    private var statusItem: StatusItemController!
    private var quitSignals: [DispatchSourceSignal] = []
    private var linkPromptOpen = false
    private var lastLinkPrompt = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill`, logout and Terminal ⌃C skip applicationWillTerminate, which would leave the
        // macOS Dock hidden. Turn those signals into a normal quit so the Dock comes back.
        // (A force-quit can't be caught; the next launch restores the Dock instead.)
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            quitSignals.append(source)
        }
        controller = DockmanController()
        controller.start()
        controller.restoreTapHiddenDocks()
        statusItem = StatusItemController(controller: controller)
        TrayController.shared.start()
        DispatchQueue.global(qos: .utility).async { WindowShare.cleanUp() }   // leftover shared window images
        NotchShelfController.shared.start()
        SnapLayouts.shared.start()
        LayoutKeeper.shared.start()
        BackgroundDimmer.shared.start()
        TiledResizer.shared.start()
        UserScriptEvents.shared.start()

        // Ask for Accessibility at launch only when a dock needs it to work (summoning
        // windows). Badges quietly stay off without it, so no nagging on every launch.
        if !AXWindowControl.isTrusted, controller.config.docks.contains(where: { $0.behavior.summonWindows }) {
            AXWindowControl.requestTrust()
        }
        // The welcome window doubles as the mode chooser, so show it until a mode is picked.
        if controller.takeOnboardingTurn() || controller.config.global.mode == nil { statusItem.showWelcome() }
        // After the launch-time config changes above, so they never count as edits to sync.
        SettingsSyncController.shared.start(controller: controller)

        // Register the dockman:// scripting scheme (docs/01 §4.6).
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleURLEvent(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL))
    }

    func applicationWillTerminate(_ notification: Notification) {
        WindowToDesktop.cancelCarry()   // never quit with the mouse button held or the cursor detached
        WindowStash.unstashAll()
        controller?.flushMirrorWrite()
        controller?.stop()
        // Never leave the user without a Dock: bring the macOS Dock back on quit
        // (the saved choice is kept, so it is hidden again on next launch).
        if let global = controller?.config.global, global.hideSystemDock {
            SystemDock.restore(priorAutohide: global.priorDockAutohide ?? false)
        }
    }

    @objc func handleURLEvent(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: string),
              let command = DockmanURL.parse(url) else { return }
        if case .settings(let dock) = command {
            statusItem.showSettings(selecting: dock.flatMap { controller.dockID(named: $0) })
            return
        }
        if case .search = command { controller.openSearch(); return }
        // Links arrive from any app or web page, so they never run unchecked.
        guard let id = command.dock.flatMap({ controller.dockID(named: $0) }),
              let dock = controller.config.docks.first(where: { $0.id == id }) else { return }
        guard DockmanURL.allowsExternal(command, targetMirrorsSystemDock: dock.mirrorsSystemDock,
                                        replaceMode: controller.config.global.mode == .replace) else {
            NSSound.beep()
            return
        }
        if DockmanURL.externalNeedsConfirmation(command) {
            // One prompt at a time, and none for a few seconds after one: a page can't keep firing links.
            guard !linkPromptOpen, Date().timeIntervalSince(lastLinkPrompt) > 3 else { NSSound.beep(); return }
            var target: String?
            if case .open(_, let n) = command {
                target = controller.describeItem(dock: id, number: n)
                guard target != nil else { NSSound.beep(); return }
            }
            linkPromptOpen = true
            let allowed = confirmLink(command, dockName: dock.name, target: target)
            linkPromptOpen = false
            lastLinkPrompt = Date()
            if !allowed { return }
            // runModal keeps main-queue work (mirror/sync reloads) running, so item N may have changed under the prompt.
            if case .open(_, let n) = command, controller.describeItem(dock: id, number: n) != target {
                NSSound.beep(); return
            }
        }
        controller.handle(command)
    }

    /// Asks every time: a remembered "yes" would let any app reuse the permission silently.
    private func confirmLink(_ command: DockmanURL.Command, dockName: String, target: String?) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Allow a link to \(command.verb) the Dock “\(dockName)”?"
        alert.informativeText = "Another app or a web page sent Dockman this request. "
            + "If you didn't just click a Dockman link, choose Don't Allow."
            + (target.map { "\n\nIt will open:\n\($0)" } ?? "")
        alert.addButton(withTitle: "Don't Allow")
        alert.addButton(withTitle: "Allow")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
