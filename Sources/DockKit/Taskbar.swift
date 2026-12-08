import AppKit

/// One app window as the taskbar sees it. `frame` is in Cocoa screen coordinates.
public struct TaskbarWindow: Equatable {
    public let appPath: String
    public let title: String
    public let frame: CGRect
    public let minimized: Bool
    /// The app's focused window while that app is frontmost.
    public let focused: Bool
    /// Stable per window for its lifetime (CFHash of the AX element); keeps chip order steady.
    public let key: Int
    /// On another desktop (Space): Accessibility can't reach it, so a click brings its app forward.
    public let otherDesktop: Bool
    let element: AXUIElement?

    public init(appPath: String, title: String, frame: CGRect, minimized: Bool, focused: Bool, key: Int,
                element: AXUIElement? = nil, otherDesktop: Bool = false) {
        self.appPath = appPath; self.title = title; self.frame = frame
        self.minimized = minimized; self.focused = focused; self.key = key; self.element = element
        self.otherDesktop = otherDesktop
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.appPath == b.appPath && a.title == b.title && a.frame == b.frame && a.minimized == b.minimized
            && a.focused == b.focused && a.key == b.key && a.otherDesktop == b.otherDesktop
    }
}

/// Pure taskbar logic: which windows a Dock shows, in what order, how wide, and what a click does.
public enum Taskbar {
    /// A chip: one window, or (grouped) all of one app's windows.
    public struct Chip: Equatable {
        public let appPath: String
        public let windows: [TaskbarWindow]
        public var isActive: Bool { windows.contains(where: \.focused) }
        public var allMinimized: Bool { windows.allSatisfy(\.minimized) }
        public var allElsewhere: Bool { windows.allSatisfy(\.otherDesktop) }
    }

    public enum Click: Equatable { case raise(Int), minimize(Int) }

    /// Accessibility reports frames from the primary display's top-left corner, y down.
    public static func cocoaRect(axOrigin: CGPoint, size: CGSize, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: axOrigin.x, y: primaryHeight - axOrigin.y - size.height, width: size.width, height: size.height)
    }

    /// The screen holding most of `frame`, or nil when it is on none of them.
    public static func screenIndex(of frame: CGRect, screens: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (i, screen) in screens.enumerated() {
            let overlap = frame.intersection(screen)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (i, area) }
        }
        return best?.index
    }

    /// Windows on `screen` only, grouped by app in Dock order (apps not in `appOrder` last,
    /// in first-seen order), each app's windows in the order they were last shown.
    public static func windows(_ all: [TaskbarWindow], on screen: CGRect, screens: [CGRect],
                               appOrder: [String], previous: [Int]) -> [TaskbarWindow] {
        guard let target = screens.firstIndex(of: screen) else { return [] }
        let here = all.filter { screenIndex(of: $0.frame, screens: screens) == target }
        var appRank: [String: Int] = [:]
        for path in appOrder + here.map(\.appPath) where appRank[path] == nil { appRank[path] = appRank.count }
        let seen = Dictionary(previous.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        // New windows go after known ones, in the order Accessibility listed them.
        return here.enumerated().sorted { a, b in
            (appRank[a.element.appPath]!, seen[a.element.key] ?? Int.max, a.offset)
                < (appRank[b.element.appPath]!, seen[b.element.key] ?? Int.max, b.offset)
        }.map(\.element)
    }

    /// One chip per window, or one per app when grouping. Input must already be grouped by app.
    public static func chips(_ windows: [TaskbarWindow], groupByApp: Bool) -> [Chip] {
        guard groupByApp else { return windows.map { Chip(appPath: $0.appPath, windows: [$0]) } }
        var chips: [Chip] = []
        for w in windows {
            if chips.last?.appPath == w.appPath {
                chips[chips.count - 1] = Chip(appPath: w.appPath, windows: chips[chips.count - 1].windows + [w])
            } else {
                chips.append(Chip(appPath: w.appPath, windows: [w]))
            }
        }
        return chips
    }

    /// Equal width for `count` chips in `available` points: the preferred width, shrunk to fit but
    /// never below `minimum`; then how many chips fit at that width.
    public static func fit(count: Int, preferred: CGFloat, available: CGFloat, gap: CGFloat,
                           minimum: CGFloat) -> (width: CGFloat, shown: Int) {
        guard count > 0, available > 0 else { return (preferred, 0) }
        let share = (available - gap * CGFloat(count - 1)) / CGFloat(count)
        let width = max(min(preferred, share), min(minimum, preferred))
        let needed = width * CGFloat(count) + gap * CGFloat(count - 1)
        // Only divide when it doesn't fit, so an unbounded `available` can't overflow Int.
        return (width, needed <= available ? count : min(count, Int((available + gap) / (width + gap))))
    }

    /// Like Windows: a background window comes forward (restored if minimised), the front
    /// window minimises. A grouped chip whose app is in front steps to its next window instead.
    public static func click(minimized: [Bool], focused: Int?) -> Click? {
        guard !minimized.isEmpty else { return nil }
        let visible = minimized.indices.filter { !minimized[$0] }
        if let focused {
            guard visible.count > 1, let at = visible.firstIndex(of: focused) else { return .minimize(focused) }
            return .raise(visible[(at + 1) % visible.count])
        }
        return .raise(visible.first ?? 0)
    }

    /// VoiceOver: "title, app, minimised" / "title, app, active"; grouped "app, 3 windows, active".
    public static func accessibilityLabel(_ chip: Chip, appName: String) -> String {
        var parts = chip.windows.count == 1 ? [chip.windows[0].title, appName]
                                            : [appName, "\(chip.windows.count) windows"]
        if chip.isActive { parts.append("active") } else if chip.allMinimized { parts.append("minimised") }
        else if chip.allElsewhere { parts.append("on another desktop") }
        return parts.joined(separator: ", ")
    }
}
