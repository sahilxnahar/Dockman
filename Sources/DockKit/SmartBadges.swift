import AppKit
import ApplicationServices
import EventKit

/// A small corner mark beside the red unread badge: something about the app needs you now.
public enum SmartMark: Equatable, Sendable {
    case notResponding
    /// A meeting starts in `minutes` (0 = now); `video` when the event carries a call link.
    case meeting(minutes: Int, video: Bool)

    var symbol: String {
        switch self {
        case .notResponding: "exclamationmark.triangle.fill"
        case .meeting(_, let video): video ? "video.fill" : "calendar"
        }
    }

    /// Countdown shown next to the symbol ("5m", "now"); nil for a symbol-only mark.
    var text: String? {
        guard case .meeting(let minutes, _) = self else { return nil }
        return minutes <= 0 ? "now" : "\(minutes)m"
    }

    var accessibilityText: String {
        switch self {
        case .notResponding: return "not responding"
        case .meeting(let minutes, let video):
            let kind = video ? "video meeting" : "meeting"
            if minutes <= 0 { return "\(kind) starting now" }
            return "\(kind) in \(minutes) minute\(minutes == 1 ? "" : "s")"
        }
    }
}

/// Works out which Dock apps get a `SmartMark`, on one shared timer that runs only while a
/// Dock showing smart badges is on screen: responsiveness and the calendar every 20 s
/// (each probe wakes the app, so a faster check would undo App Nap for every Dock app).
/// Cells listen for `changed` and update their own mark, so nothing is rebuilt.
@MainActor
public enum SmartBadges {
    public static let changed = Notification.Name("DockmanSmartBadgesChanged")
    nonisolated static let calendarID = "com.apple.iCal"
    /// Video-call apps that get the meeting mark while running. Browser calls can't be known.
    nonisolated static let videoApps: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2",
        "com.cisco.webexmeetingsapp", "com.webex.meetingmanager", "Cisco-Systems.Spark", "com.apple.FaceTime",
    ]
    nonisolated static let callHosts = ["zoom.us", "teams.microsoft.com", "teams.live.com", "meet.google.com",
                            "webex.com", "facetime.apple.com"]
    nonisolated static let lookahead: TimeInterval = 600
    static let interval: TimeInterval = 20

    struct Event: Equatable { let start: Date; let text: String }
    struct App: Equatable { let path: String; let bundleID: String?; let running: Bool }

    // MARK: Pure rules

    /// The event carries a link or place on a video-call service.
    nonisolated static func isVideoMeeting(_ text: String) -> Bool {
        let t = text.lowercased()
        return callHosts.contains { t.contains($0) }
    }

    /// Whole minutes until `start`, rounded up (4 m 10 s → 5); 0 once it has started.
    nonisolated static func minutesUntil(_ start: Date, now: Date) -> Int {
        max(0, Int(ceil(start.timeIntervalSince(now) / 60)))
    }

    /// Not responding wins; Calendar marks any event within 10 minutes; a running video app
    /// marks only events with a call link.
    nonisolated static func marks(apps: [App], hung: Set<String>, events: [Event], now: Date) -> [String: SmartMark] {
        let soon = events.filter { (-60...lookahead).contains($0.start.timeIntervalSince(now)) }
            .sorted { $0.start < $1.start }
        let next = soon.first
        let nextCall = soon.first { isVideoMeeting($0.text) }
        var out: [String: SmartMark] = [:]
        for app in apps {
            if hung.contains(app.path) {
                out[app.path] = .notResponding
            } else if app.bundleID == calendarID, let next {
                out[app.path] = .meeting(minutes: minutesUntil(next.start, now: now), video: isVideoMeeting(next.text))
            } else if app.running, let id = app.bundleID, videoApps.contains(id), let nextCall {
                out[app.path] = .meeting(minutes: minutesUntil(nextCall.start, now: now), video: true)
            }
        }
        return out
    }

    /// Which running apps to probe: those shown on a visible Dock and not hidden (a hidden
    /// app can't be seen hanging, and probing it would wake it from App Nap).
    nonisolated static func probeTargets(running: [(path: String, pid: pid_t, hidden: Bool)],
                                         shown: Set<String>) -> [String: pid_t] {
        var out: [String: pid_t] = [:]
        for app in running where shown.contains(app.path) && !app.hidden { out[app.path] = app.pid }
        return out
    }

    /// A timeout rests the app for every feature; a reply only clears our own mark, never
    /// a rest that previews or the taskbar set after their own call timed out.
    nonisolated static func noteProbe(_ pid: pid_t, timedOut: Bool, backoff: AXBackoff = .shared) {
        if timedOut { backoff.record(pid, timedOut: true) }
    }

    // MARK: Live state

    public internal(set) static var current: [String: SmartMark] = [:]
    private static let cells = NSHashTable<DockItemCell>.weakObjects()
    private static let disabledViews = NSHashTable<NSView>.weakObjects()
    private static var timer: Timer?
    private static var busy = false
    private static let queue = DispatchQueue(label: "dockman.smartbadges", qos: .utility)

    /// Per-Dock toggle (Settings ▸ Smart badges), set by `DockController` before cells are built.
    /// Called on the main thread (the controller's configure pass).
    nonisolated public static func setEnabled(_ on: Bool, for view: NSView) {
        MainActor.assumeIsolated {
            if on { disabledViews.remove(view) } else { disabledViews.add(view) }
        }
    }
    static func isEnabled(for view: NSView) -> Bool { !disabledViews.contains(view) }

    static func track(_ cell: DockItemCell) {
        cells.add(cell)
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { refresh() }
        }
        refresh()
    }

    private static func refresh() {
        let live = cells.allObjects
        guard !live.isEmpty else {   // every Dock with smart badges is gone: stop
            timer?.invalidate(); timer = nil; current = [:]
            return
        }
        let paths = Set(live.filter { cell in
            guard let w = cell.window else { return false }
            return w.isVisible && w.occlusionState.contains(.visible)
        }.compactMap(\.smartBadgePath))
        guard !paths.isEmpty, !busy else { return }
        let running = NSWorkspace.shared.runningApplications.filter(\.isFinishedLaunching).compactMap { app in
            app.bundleURL.map { (path: $0.standardizedFileURL.path, pid: app.processIdentifier, hidden: app.isHidden) }
        }
        let open = Set(running.map(\.path))
        let pids = probeTargets(running: running, shown: paths)
        busy = true
        queue.async {
            let trusted = AXIsProcessTrusted()
            let hung = Set(pids.filter { trusted && !responds($0.value) }.keys)
            let fresh = upcomingEvents(now: Date())
            let apps = paths.map { App(path: $0, bundleID: Bundle(path: $0)?.bundleIdentifier, running: open.contains($0)) }
            Task { @MainActor in
                busy = false
                let marks = marks(apps: apps, hung: hung, events: fresh, now: Date())
                guard marks != current else { return }
                current = marks
                NotificationCenter.default.post(name: changed, object: nil)
            }
        }
    }

    /// One Accessibility round trip with a 0.25 s cap; a timeout means the app is hung.
    /// Runs on `queue`, never the main thread.
    nonisolated private static func responds(_ pid: pid_t) -> Bool {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var value: CFTypeRef?
        let started = Date()
        let err = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        // cannotComplete also comes back at once from apps without AX; only a waited-out call counts.
        let timedOut = err == .cannotComplete && Date().timeIntervalSince(started) >= 0.2
        noteProbe(pid, timedOut: timedOut)
        return !timedOut
    }

    /// Events starting in the next 10 minutes, only if Calendar access was already granted
    /// (the Next Event widget is where the user grants it; this never asks).
    nonisolated private static let store = EKEventStore()   // its own store, used only on `queue`
    nonisolated private static func upcomingEvents(now: Date) -> [Event] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let store = Self.store
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-60),
                                                 end: now.addingTimeInterval(lookahead), calendars: nil)
        return store.events(matching: predicate).filter { !$0.isAllDay }.map { e in
            Event(start: e.startDate, text: [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }.joined(separator: " "))
        }
    }
}
