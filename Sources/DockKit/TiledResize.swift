import AppKit
import ApplicationServices
import ConfigKit

/// Geometry for "Resize side-by-side windows together". All rects and points are in Accessibility /
/// window-server coordinates: origin at the top-left of the primary display, y growing downward.
enum TiledResize {
    /// An edge of the first window that the second one sits against.
    enum Edge: Equatable { case minX, maxX, minY, maxY
        var opposite: Edge { switch self { case .minX: .maxX; case .maxX: .minX; case .minY: .maxY; case .maxY: .minY } }
    }

    static let tolerance: CGFloat = 4     // gap allowed between the two edges
    static let grab: CGFloat = 6          // how near the shared edge a press must be
    static let minSize = CGSize(width: 200, height: 150)

    /// The edge of `a` that `b` shares: edges within `tolerance` and the two overlapping along that edge
    /// by at least half of the shorter one.
    static func sharedEdge(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = tolerance) -> Edge? {
        func overlaps(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> Bool {
            let o = min(a1, b1) - max(a0, b0)
            return o > 0 && o >= 0.5 * min(a1 - a0, b1 - b0)
        }
        if overlaps(a.minY, a.maxY, b.minY, b.maxY) {
            if abs(a.maxX - b.minX) <= tolerance { return .maxX }
            if abs(a.minX - b.maxX) <= tolerance { return .minX }
        }
        if overlaps(a.minX, a.maxX, b.minX, b.maxX) {
            if abs(a.maxY - b.minY) <= tolerance { return .maxY }
            if abs(a.minY - b.maxY) <= tolerance { return .minY }
        }
        return nil
    }

    /// Whether `p` is within `grab` of `edge` of `r`, and along that edge's span.
    static func isNear(_ p: CGPoint, edge: Edge, of r: CGRect, grab: CGFloat = grab) -> Bool {
        switch edge {
        case .minX, .maxX:
            let x = edge == .minX ? r.minX : r.maxX
            return abs(p.x - x) <= grab && p.y >= r.minY - grab && p.y <= r.maxY + grab
        case .minY, .maxY:
            let y = edge == .minY ? r.minY : r.maxY
            return abs(p.y - y) <= grab && p.x >= r.minX - grab && p.x <= r.maxX + grab
        }
    }

    /// Cheap rejection before `pair`, run on every click: nil unless the frontmost window under `p` has an
    /// edge within `grab` of it. Otherwise the indices worth matching: that window first, then the windows
    /// with an edge line within `grab + tolerance` of `p` (a neighbour's edge can sit up to `tolerance` away).
    static func candidates(at p: CGPoint, windows: [CGRect]) -> [Int]? {
        func edgeNear(_ r: CGRect, _ reach: CGFloat) -> Bool {
            abs(p.x - r.minX) <= reach || abs(p.x - r.maxX) <= reach || abs(p.y - r.minY) <= reach || abs(p.y - r.maxY) <= reach
        }
        guard let ai = windows.firstIndex(where: { $0.insetBy(dx: -grab, dy: -grab).contains(p) }),
              edgeNear(windows[ai], grab) else { return nil }
        let rest = windows.indices.filter { $0 != ai && edgeNear(windows[$0], grab + tolerance) }
        return rest.isEmpty ? nil : [ai] + rest
    }

    /// For a press at `p` among on-screen `windows` (front to back): the window pressed (the frontmost
    /// one within `grab` of `p`), the neighbour on the same display sharing the pressed edge, and the edge.
    static func pair(at p: CGPoint, windows: [CGRect], displays: [CGRect]) -> (a: Int, b: Int, edge: Edge)? {
        guard let ai = windows.firstIndex(where: { $0.insetBy(dx: -grab, dy: -grab).contains(p) }) else { return nil }
        let a = windows[ai]
        func display(_ r: CGRect) -> Int? { displays.firstIndex { $0.contains(CGPoint(x: r.midX, y: r.midY)) } }
        let home = display(a)
        for (bi, b) in windows.enumerated() where bi != ai && display(b) == home {
            if let e = sharedEdge(a, b), isNear(p, edge: e, of: a) { return (ai, bi, e) }
        }
        return nil
    }

    /// Where the follower goes when the driver's `edge` has moved from `driverStart` to `driverNow`,
    /// keeping the gap between them and the follower's far edge in place. Nil means stop following:
    /// the driver was moved rather than resized at that edge, or the follower would get too small.
    static func followerFrame(edge: Edge, driverStart: CGRect, driverNow: CGRect,
                              followerStart f: CGRect, minSize: CGSize = minSize) -> CGRect? {
        // The driver's opposite edge must stay put, or this is a move (or a resize elsewhere).
        let fixed: (CGFloat, CGFloat) = switch edge {
        case .maxX: (driverStart.minX, driverNow.minX)
        case .minX: (driverStart.maxX, driverNow.maxX)
        case .maxY: (driverStart.minY, driverNow.minY)
        case .minY: (driverStart.maxY, driverNow.maxY)
        }
        guard abs(fixed.0 - fixed.1) <= 1 else { return nil }
        var r = f
        switch edge {
        case .maxX: r.origin.x = driverNow.maxX + (f.minX - driverStart.maxX); r.size.width = f.maxX - r.minX
        case .minX: r.size.width = driverNow.minX - (driverStart.minX - f.maxX) - f.minX
        case .maxY: r.origin.y = driverNow.maxY + (f.minY - driverStart.maxY); r.size.height = f.maxY - r.minY
        case .minY: r.size.height = driverNow.minY - (driverStart.minY - f.maxY) - f.minY
        }
        return r.width >= minSize.width && r.height >= minSize.height ? r : nil
    }
}

/// Watches left-button presses on a shared window edge and, while that edge is dragged, keeps the
/// neighbour's adjacent edge with it. Frames are read from the window server (cheap, never blocks on a
/// hung app); the neighbour is moved over Accessibility on `queue`, one write at a time, latest wins.
public final class TiledResizer {
    public static let shared = TiledResizer()
    static let interval: TimeInterval = 1.0 / 30

    private struct Window { let id: CGWindowID; let pid: pid_t; let frame: CGRect }

    /// The window that follows. `element` is found and used on `queue` only.
    private final class Follower: @unchecked Sendable {
        let id: CGWindowID, pid: pid_t, start: CGRect
        var element: AXUIElement?, lost = false
        init(id: CGWindowID, pid: pid_t, start: CGRect) { self.id = id; self.pid = pid; self.start = start }

        func apply(_ frame: CGRect) {
            guard !lost, !AXBackoff.shared.isResting(pid) else { return }
            if element == nil, let app = NSRunningApplication(processIdentifier: pid) {
                let open = AppControl.windows(of: app).map(\.element).filter {
                    (AppControl.value($0, kAXMinimizedAttribute) as? Bool) != true
                }
                // Match by window-server id; a frame match is the fallback if the private call is gone.
                element = open.first { RemoteWindows.windowID(of: $0) == id } ?? open.first { el in
                    AXFrame.get(el).map { abs($0.minX - start.minX) <= 2 && abs($0.minY - start.minY) <= 2
                        && abs($0.width - start.width) <= 2 && abs($0.height - start.height) <= 2 } ?? false
                }
            }
            guard let element else { lost = true; return }
            AXFrame.set(element, frame)
        }
    }

    private struct Session {
        let a: Window, b: Window, edge: TiledResize.Edge   // edge of `a` that touches `b`
        var driverIsA: Bool?
        var lastTick = Date.distantPast
        var follower: Follower?
    }

    private let queue = DispatchQueue(label: "xyz.waqas.dockman.tiledResize", qos: .userInteractive)
    // main-only state
    private var prefsToken: NSObjectProtocol?
    private var monitor: Any?
    private var session: Session?
    private var writing = false
    private var pending: (Follower, CGRect)?

    public func start() {
        if prefsToken == nil {
            prefsToken = NotificationCenter.default.addObserver(forName: TiledResizePrefs.changed, object: nil, queue: .main) { [weak self] _ in
                self?.applyPrefs()
            }
        }
        applyPrefs()
    }

    private func applyPrefs() {
        let on = TiledResizePrefs.load().enabled
        guard on != (monitor != nil) else { return }
        if on {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] in
                self?.handle($0)
            }
        } else {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            session = nil
        }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: session = AXIsProcessTrusted() ? Self.pairUnderPointer() : nil
        case .leftMouseDragged:
            guard let s = session, Date().timeIntervalSince(s.lastTick) >= Self.interval else { return }
            tick()
        case .leftMouseUp:
            if session != nil { tick() }
            session = nil
        default: break
        }
    }

    private static func pairUnderPointer() -> Session? {
        guard let p = CGEvent(source: nil)?.location else { return nil }
        let all = onScreenWindows()
        guard let keep = TiledResize.candidates(at: p, windows: all.map(\.frame)) else { return nil }
        let windows = keep.map { all[$0] }
        guard let hit = TiledResize.pair(at: p, windows: windows.map(\.frame), displays: AXFrame.displays().map(\.bounds))
        else { return nil }
        return Session(a: windows[hit.a], b: windows[hit.b], edge: hit.edge)
    }

    private func tick() {
        guard var s = session else { return }
        s.lastTick = Date()
        guard let nowA = Self.frame(of: s.a.id), let nowB = Self.frame(of: s.b.id) else { session = nil; return }
        if s.driverIsA == nil {
            // Whichever window the system resizes first leads; the press can land on either side of the seam.
            if nowA != s.a.frame { s.driverIsA = true } else if nowB != s.b.frame { s.driverIsA = false } else { session = s; return }
        }
        let aLeads = s.driverIsA!
        let driver = aLeads ? s.a : s.b, follower = aLeads ? s.b : s.a
        guard let target = TiledResize.followerFrame(edge: aLeads ? s.edge : s.edge.opposite, driverStart: driver.frame,
                                                     driverNow: aLeads ? nowA : nowB, followerStart: follower.frame)
        else { session = nil; return }
        let mover = s.follower ?? Follower(id: follower.id, pid: follower.pid, start: follower.frame)
        s.follower = mover
        session = s
        if target != (aLeads ? nowB : nowA) { write(target, mover) }
    }

    private func write(_ frame: CGRect, _ follower: Follower) {
        if writing { pending = (follower, frame); return }
        writing = true
        queue.async { [weak self] in
            follower.apply(frame)
            DispatchQueue.main.async {
                guard let self else { return }
                self.writing = false
                if let (f, r) = self.pending { self.pending = nil; self.write(r, f) }
            }
        }
    }

    // MARK: Window server

    private static func onScreenWindows() -> [Window] {
        let me = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != me,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let frame = bounds(w) else { return nil }
            return Window(id: id, pid: pid, frame: frame)
        }
    }

    private static func frame(of id: CGWindowID) -> CGRect? {
        (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first.flatMap(bounds)
    }

    private static func bounds(_ w: [String: Any]) -> CGRect? {
        guard let d = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: d as! CFDictionary),
              r.width > 1, r.height > 1 else { return nil }
        return r
    }
}
