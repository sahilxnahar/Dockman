import AppKit
import ConfigKit

/// Calendar and Clock icons that show today's date and the current time, like the macOS Dock.
/// One shared minute timer (only while a live Clock cell exists) plus the day-changed
/// notification keep every live cell current; cells are held weakly.
public enum LiveIcons {
    public enum Kind { case calendar, clock }

    public static func kind(bundleID: String?) -> Kind? {
        switch bundleID {
        case "com.apple.iCal": return .calendar
        case "com.apple.clock": return .clock
        default: return nil
        }
    }

    static func kind(for item: DockItem) -> Kind? {
        guard case .app(let path, _) = item,
              path.hasSuffix("/Calendar.app") || path.hasSuffix("/Clock.app") else { return nil }
        return kind(bundleID: Bundle(path: path)?.bundleIdentifier)
    }

    /// The next whole minute strictly after `date`.
    public static func nextMinute(after date: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: date, matching: DateComponents(second: 0), matchingPolicy: .nextTime) ?? date.addingTimeInterval(60)
    }

    /// Hour and minute hand angles in degrees, clockwise from 12.
    public static func handAngles(for date: Date, calendar: Calendar = .current) -> (hour: CGFloat, minute: CGFloat) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = CGFloat(c.minute ?? 0), h = CGFloat((c.hour ?? 0) % 12)
        return (h * 30 + m * 0.5, m * 6)
    }

    // MARK: Drawing

    /// Drawn when shown, so it follows light/dark mode; the time is fixed at creation.
    static func image(_ kind: Kind, size: CGFloat, date: Date = Date()) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            // Same footprint as a standard macOS app icon: 824/1024 of the canvas.
            let tile = rect.insetBy(dx: rect.width * 0.098, dy: rect.height * 0.098)
            let path = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            shadow.shadowBlurRadius = rect.width * 0.02
            shadow.shadowOffset = NSSize(width: 0, height: -rect.width * 0.01)
            shadow.set()
            (dark ? NSColor(white: 0.13, alpha: 1) : .white).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            let ink = dark ? NSColor.white : .black
            switch kind {
            case .calendar: drawCalendar(in: tile, date: date, ink: ink)
            case .clock: drawClock(in: tile, date: date, ink: ink, dark: dark)
            }
            return true
        }
        image.accessibilityDescription = kind == .calendar ? "Calendar" : "Clock"
        return image
    }

    private static func drawCalendar(in tile: NSRect, date: Date, ink: NSColor) {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE")
        let weekday = f.string(from: date).uppercased().replacingOccurrences(of: ".", with: "")
        let day = String(Calendar.current.component(.day, from: date))
        let w = tile.width
        draw(weekday, font: .systemFont(ofSize: w * 0.17, weight: .semibold), color: .systemRed,
             centerX: tile.midX, top: tile.minY + w * 0.08)
        draw(day, font: .systemFont(ofSize: w * 0.56, weight: .light), color: ink,
             centerX: tile.midX, top: tile.minY + w * 0.25)
    }

    private static func draw(_ text: String, font: NSFont, color: NSColor, centerX: CGFloat, top: CGFloat) {
        let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let size = s.size()
        s.draw(at: NSPoint(x: centerX - size.width / 2, y: top))
    }

    private static func drawClock(in tile: NSRect, date: Date, ink: NSColor, dark: Bool) {
        let face = tile.insetBy(dx: tile.width * 0.08, dy: tile.width * 0.08)
        let c = NSPoint(x: face.midX, y: face.midY), r = face.width / 2
        (dark ? NSColor.black : NSColor(white: 0.97, alpha: 1)).setFill()
        NSBezierPath(ovalIn: face).fill()
        ink.setStroke()
        func point(_ degrees: CGFloat, _ length: CGFloat) -> NSPoint {
            let a = degrees * .pi / 180   // flipped: y grows downward, so 12 o'clock is -y
            return NSPoint(x: c.x + sin(a) * length, y: c.y - cos(a) * length)
        }
        for i in 0..<12 {
            let tick = NSBezierPath()
            tick.lineWidth = r * (i % 3 == 0 ? 0.06 : 0.03)
            tick.move(to: point(CGFloat(i) * 30, r * 0.78))
            tick.line(to: point(CGFloat(i) * 30, r * 0.92))
            tick.stroke()
        }
        let (hour, minute) = handAngles(for: date)
        for (angle, length, width) in [(hour, r * 0.5, r * 0.09), (minute, r * 0.78, r * 0.06)] {
            let hand = NSBezierPath()
            hand.lineWidth = width
            hand.lineCapStyle = .round
            hand.move(to: c)
            hand.line(to: point(angle, length))
            hand.stroke()
        }
        NSColor.systemOrange.setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - r * 0.06, y: c.y - r * 0.06, width: r * 0.12, height: r * 0.12)).fill()
    }

    // MARK: Refresh

    private static let cells = NSHashTable<DockItemCell>.weakObjects()
    private static let clockCells = NSHashTable<DockItemCell>.weakObjects()
    private static var timer: Timer?
    private static var observers: [NSObjectProtocol] = []

    static func register(_ cell: DockItemCell, kind: Kind) {
        cells.add(cell)
        if kind == .clock { clockCells.add(cell) }
        if observers.isEmpty {
            let refresh: (Notification) -> Void = { _ in refreshAll() }
            observers = [
                NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main, using: refresh),
                NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: refresh),
                NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: refresh),
            ]
        }
        scheduleClock()
    }

    private static func refreshAll() {
        cells.allObjects.forEach { $0.reloadIcon() }
        timer?.invalidate()
        timer = nil
        scheduleClock()
    }

    /// One-shot to the next whole minute, re-armed each tick; stops once no Clock cell is left.
    private static func scheduleClock() {
        guard timer == nil, !clockCells.allObjects.isEmpty else { return }
        let t = Timer(fire: nextMinute(after: Date()), interval: 0, repeats: false) { _ in
            timer = nil
            clockCells.allObjects.forEach { $0.reloadIcon() }
            scheduleClock()
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
