import AppKit
import EventKit

/// The grown notch: a notch-wide black neck in the menu-bar band over a black body with rounded
/// bottom corners, holding a time/battery/next-event row and the Shelf (the edge tray's view, so
/// parking, drag-out and VoiceOver behave the same). Outside the neck and body it is clear and
/// click-through. The content keeps its full size and is clipped while the panel animates open.
final class NotchShelfView: NSView {
    var onPointerChange: (() -> Void)?
    /// The hotspot (screen coordinates) the panel grew from: the neck's position, and the band the content starts below.
    var spot = NSRect(x: 0, y: 0, width: 0, height: 32) { didSet { needsLayout = true } }
    private var topInset: CGFloat { spot.height }
    private let shape = CAShapeLayer()
    private let content = NSView()
    private let info = NSTextField(labelWithString: "")
    private let tray = EdgeTrayView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.mask = shape
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Notch shelf")

        info.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        info.textColor = .white
        info.lineBreakMode = .byTruncatingTail
        tray.blendingMode = .withinWindow
        tray.material = .hudWindow
        tray.onPointerChange = { [weak self] in self?.onPointerChange?() }

        addSubview(content)
        for v in [info, tray] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            info.topAnchor.constraint(equalTo: content.topAnchor),
            info.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            info.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -18),
            tray.topAnchor.constraint(equalTo: info.bottomAnchor, constant: 6),
            tray.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            tray.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            tray.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // Pinned to the top centre at the open size, so growing the window only reveals it.
        let size = NotchShelfLogic.expandedSize
        let h = size.height - topInset - 6
        content.frame = NSRect(x: (bounds.width - size.width) / 2, y: bounds.height - topInset - 6 - h, width: size.width, height: h)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let parts = local()
        shape.frame = bounds
        shape.path = Self.path(parts)
        CATransaction.commit()
        // Enter/exit on the neck and body only, so leaving into the band beside the neck re-checks.
        trackingAreas.forEach(removeTrackingArea)
        for r in [parts.neck, parts.body] where r.width > 0 && r.height > 0 {
            addTrackingArea(NSTrackingArea(rect: r, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        }
    }

    /// Neck and body in view coordinates, from the window's current (possibly animating) frame.
    private func local() -> (neck: NSRect, body: NSRect) {
        guard let window else { return (.zero, bounds) }
        let s = NotchShelfLogic.shape(panel: window.frame, spot: spot)
        let o = window.frame.origin
        return (s.neck.offsetBy(dx: -o.x, dy: -o.y), s.body.offsetBy(dx: -o.x, dy: -o.y))
    }

    private static func path(_ s: (neck: NSRect, body: NSRect)) -> CGPath {
        let p = CGMutablePath()
        if s.neck.width > 0 { p.addRect(s.neck) }
        let b = s.body
        guard b.height > 0, b.width > 0 else { return p }
        let r = min(18, b.height / 2, b.width / 2)   // bottom corners only: the top meets the menu bar
        p.move(to: CGPoint(x: b.minX, y: b.maxY))
        p.addLine(to: CGPoint(x: b.minX, y: b.minY + r))
        p.addArc(tangent1End: CGPoint(x: b.minX, y: b.minY), tangent2End: CGPoint(x: b.minX + r, y: b.minY), radius: r)
        p.addLine(to: CGPoint(x: b.maxX - r, y: b.minY))
        p.addArc(tangent1End: CGPoint(x: b.maxX, y: b.minY), tangent2End: CGPoint(x: b.maxX, y: b.minY + r), radius: r)
        p.addLine(to: CGPoint(x: b.maxX, y: b.maxY))
        p.closeSubpath()
        return p
    }

    /// Clicks in the menu-bar band beside the neck fall through (the area is also transparent).
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        let s = local()
        guard NotchShelfLogic.contains(s.neck, p) && s.neck.width > 0 || NotchShelfLogic.contains(s.body, p) && s.body.height > 0
        else { return nil }
        return super.hitTest(point)
    }

    func reload(event: String?) {
        tray.reload()
        updateInfo(event: event)
    }

    func updateInfo(event: String?) {
        let text = Self.infoLine(event: event)
        info.stringValue = text
        info.setAccessibilityLabel(text)
    }

    /// "10:42  Tue 8 Dec · Battery 82% · 11:00  Standup"
    static func infoLine(now: Date = Date(), event: String?) -> String {
        let time = DateFormatter(), day = DateFormatter()
        time.setLocalizedDateFormatFromTemplate("jmm")
        day.setLocalizedDateFormatFromTemplate("EEEdMMM")
        var parts = ["\(time.string(from: now))  \(day.string(from: now))"]
        if let b = DockWidgets.battery() { parts.append("Battery \(b.percent)%" + (b.charging ? " charging" : "")) }
        if let event { parts.append(event) }
        return parts.joined(separator: " · ")
    }

    override func mouseEntered(with event: NSEvent) { onPointerChange?() }
    override func mouseExited(with event: NSEvent) { onPointerChange?() }
}

/// The next timed event before the end of tomorrow, as a display line, cached so opening the shelf
/// never touches Calendar on the main thread. Fetched on a utility queue when started, after
/// EKEventStoreChanged, and when read more than a minute after the last fetch; only if access was
/// already granted (never asks).
final class NextEventCache {
    static let maxAge: TimeInterval = 60
    var onChange: ((String?) -> Void)?
    private var cached: (line: String, end: Date)?
    private var fetchedAt = Date.distantPast
    private var observer: NSObjectProtocol?
    private var store: EKEventStore?
    private let queue = DispatchQueue(label: "Dockman.NotchShelf.events", qos: .utility)

    func start() {
        guard observer == nil, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let store = EKEventStore()   // its own store, used only on `queue`
        self.store = store
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        store = nil
        cached = nil
        fetchedAt = .distantPast
    }

    /// The cached line (dropped once that event has ended); refreshes in the background when stale.
    func line(now: Date = Date()) -> String? {
        if store == nil { start() }   // access may have been granted after the shelf started
        else if now.timeIntervalSince(fetchedAt) >= Self.maxAge { refresh() }
        guard let cached, cached.end > now else { return nil }
        return cached.line
    }

    private func refresh() {
        guard let store, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        fetchedAt = Date()
        queue.async { [weak self] in
            let now = Date()
            let cal = Calendar.current
            let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) ?? now
            let next = store.events(matching: store.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: end, calendars: nil))
                .filter { !$0.isAllDay && $0.endDate > now }
                .min { $0.startDate < $1.startDate }
            let result = next.map { (line: DockWidgets.eventLine($0), end: $0.endDate as Date) }
            DispatchQueue.main.async {
                guard let self, self.store === store else { return }   // stopped meanwhile
                self.cached = result
                self.onChange?(result?.line)
            }
        }
    }
}
