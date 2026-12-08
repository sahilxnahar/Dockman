import AppKit
import ApplicationServices
import ConfigKit

/// "Restore window positions when displays reconnect". While two or more displays are attached it
/// snapshots regular apps' window frames every `interval` (no per-window AX observers: too costly),
/// keyed by the display arrangement. When the displays change and the new arrangement was seen
/// before, it waits `settle` and puts back windows the user hasn't touched since the change.
/// Notifications and timers run on the main thread; Accessibility work runs on `queue`.
public final class LayoutKeeper {
    public static let shared = LayoutKeeper()
    static let settle: TimeInterval = 2
    static let interval: TimeInterval = 45

    private let queue = DispatchQueue(label: "xyz.waqas.dockman.layoutKeeper", qos: .utility)
    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("xyz.waqas.dockman/window-layouts.json")
    // queue-only state
    private var store: WindowLayouts?
    private var baseline: [WindowLayouts.Entry]?
    private let generation = LayoutGeneration()   // bumped on main, read on `queue`
    // main-only state
    private var prefsToken: NSObjectProtocol?
    private var screenToken: NSObjectProtocol?
    private var timer: Timer?
    private var settleWork: DispatchWorkItem?
    private var fingerprint = ""

    public func start() {
        if prefsToken == nil {
            prefsToken = NotificationCenter.default.addObserver(forName: WorkspacePrefs.changed, object: nil, queue: .main) { [weak self] _ in
                self?.applyPrefs()
            }
        }
        applyPrefs()
    }

    private func applyPrefs() {
        let on = WorkspacePrefs.load().restoreLayouts
        guard on != (screenToken != nil) else { return }
        if on {
            screenToken = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.screensChanged()
            }
            fingerprint = Self.currentFingerprint()
            snapshot()
            scheduleTimer()
        } else {
            screenToken.map(NotificationCenter.default.removeObserver)
            screenToken = nil
            timer?.invalidate(); timer = nil
            settleWork?.cancel(); settleWork = nil
            queue.async { self.baseline = nil }
        }
    }

    private func scheduleTimer() {
        timer?.invalidate(); timer = nil
        guard AXFrame.displays().count >= 2 else { return }   // one display: nothing to lose
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.snapshot() }
    }

    private func snapshot() {
        guard AXFrame.displays().count >= 2, AXIsProcessTrusted() else { return }
        let fp = fingerprint, gen = generation.current
        queue.async {
            let seen = Self.readWindows().map(\.entry)
            // Reading can take long (a hung app waits out its timeout): drop it if the displays changed meanwhile.
            guard !seen.isEmpty, self.generation.accepts(gen, fingerprint: fp, now: Self.currentFingerprint()) else { return }
            var store = self.loadedStore()
            store.save(seen, for: fp)
            self.store = store
            store.write(to: self.url)
        }
    }

    private func screensChanged() {
        // Stop snapshotting at once so the piled-up windows never overwrite a good layout.
        timer?.invalidate(); timer = nil
        generation.bump()   // and drop any snapshot still being read
        if settleWork == nil, AXIsProcessTrusted() {   // first notification of a burst: where windows are now
            queue.async { self.baseline = Self.readWindows().map(\.entry) }
        }
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settled() }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: work)
    }

    private func settled() {
        settleWork = nil
        let fp = Self.currentFingerprint()
        let changed = fp != fingerprint
        fingerprint = fp
        queue.async {
            defer {
                self.baseline = nil
                DispatchQueue.main.async { self.scheduleTimer() }
            }
            guard changed, let base = self.baseline, let saved = self.loadedStore().entries(for: fp) else { return }
            let now = Self.readWindows()
            let plan = WindowLayouts.restorePlan(saved: saved, atChange: base, now: now.map(\.entry))
            for (i, frame) in plan { AXFrame.set(now[i].window, frame) }
        }
    }

    private func loadedStore() -> WindowLayouts {
        if let store { return store }
        let loaded = WindowLayouts.load(from: url)
        store = loaded
        return loaded
    }

    /// Standard, non-minimised windows of regular apps, front to back per app. Apps AXBackoff is
    /// resting give nothing (`AppControl.value` skips them), so their saved places are kept.
    private static func readWindows() -> [(entry: WindowLayouts.Entry, window: AXUIElement)] {
        var found: [(entry: WindowLayouts.Entry, window: AXUIElement)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundle = app.bundleIdentifier, app.processIdentifier != getpid() else { continue }
            let list = (AppControl.value(AppControl.element(for: app), kAXWindowsAttribute) as? [AXUIElement]) ?? []
            var index = 0
            for w in list {
                guard AppControl.value(w, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole as String,
                      (AppControl.value(w, kAXMinimizedAttribute) as? Bool) != true,
                      let frame = AXFrame.get(w) else { continue }
                let title = (AppControl.value(w, kAXTitleAttribute) as? String) ?? ""
                found.append((WindowLayouts.Entry(bundleID: bundle, title: title, index: index,
                                                  windowID: RemoteWindows.windowID(of: w), frame: frame), w))
                index += 1
            }
        }
        return found
    }

    static func currentFingerprint() -> String {
        WindowLayouts.fingerprint(AXFrame.displays().map { d in
            let uuid = CGDisplayCreateUUIDFromDisplayID(d.id)?.takeRetainedValue()
            return (uuid.flatMap { CFUUIDCreateString(nil, $0) as String? } ?? "display-\(d.id)", d.bounds)
        })
    }
}
