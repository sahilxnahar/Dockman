import AppKit
import ConfigKit

/// Off-screen self-test (`dockman --selftest <dir>`): pure decisions driven with synthetic input.
/// Nothing here touches screens, windows, events or the user's config.
public enum DockSelfTest {
    public struct Check: Equatable {
        public let name: String
        public let pass: Bool
        public let detail: String
        public init(_ name: String, _ pass: Bool, _ detail: String = "") {
            self.name = name
            self.pass = pass
            self.detail = detail
        }
    }

    /// Every logic check, in report order.
    public static func checks() -> [Check] {
        backgroundDim() + edgeTray() + snapZones() + dockFit() + windowDrag() + notch()
    }

    // MARK: Background dim

    static let displayA = CGRect(x: 0, y: 0, width: 1512, height: 982)
    static let displayB = CGRect(x: 1512, y: 0, width: 1920, height: 1080)

    static func window(_ id: UInt32, pid: Int32, _ r: CGRect, layer: Int = 0) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: layer, kCGWindowBounds as String: r.dictionaryRepresentation]
    }

    static func backgroundDim() -> [Check] {
        let displays: [CGDirectDisplayID: CGRect] = [1: displayA, 2: displayB]
        let menuBar = window(1, pid: 50, CGRect(x: 0, y: 0, width: 1512, height: 32), layer: 25)
        let front = window(10, pid: 100, CGRect(x: 200, y: 150, width: 800, height: 600))
        let other = window(11, pid: 200, CGRect(x: 0, y: 0, width: 1400, height: 900))
        let onA = BackgroundDim.plan(info: [menuBar, front, other], frontPID: 100, ownPID: 999,
                                     displays: displays, dimOtherDisplays: false)
        let everywhere = BackgroundDim.plan(info: [menuBar, front, other], frontPID: 100, ownPID: 999,
                                            displays: displays, dimOtherDisplays: true)
        let full = BackgroundDim.plan(info: [window(20, pid: 100, displayA), other], frontPID: 100, ownPID: 999,
                                      displays: displays, dimOtherDisplays: false)
        let noWindows = BackgroundDim.plan(info: [menuBar, other], frontPID: 300, ownPID: 999,
                                           displays: displays, dimOtherDisplays: false)
        let popup = window(30, pid: 100, CGRect(x: 300, y: 300, width: 200, height: 100))
        let underPopup = BackgroundDim.plan(info: [popup, front, other], frontPID: 100, ownPID: 999,
                                            displays: displays, dimOtherDisplays: false)
        let ownFront = BackgroundDim.plan(info: [front], frontPID: 100, ownPID: 100,
                                          displays: displays, dimOtherDisplays: false)
        return [
            Check("BackgroundDim.plan front window on display A", onA == .init(below: 10, displays: [1]), "\(String(describing: onA))"),
            Check("BackgroundDim.plan dim other displays too", everywhere == .init(below: 10, displays: [1, 2]), "\(String(describing: everywhere))"),
            Check("BackgroundDim.plan full-screen front window -> nil", full == nil, "\(String(describing: full))"),
            Check("BackgroundDim.plan front app without on-screen windows -> nil", noWindows == nil, "\(String(describing: noWindows))"),
            Check("BackgroundDim.plan haze goes under a popup's parent", underPopup?.below == 10, "\(String(describing: underPopup))"),
            Check("BackgroundDim.plan Dockman in front -> nil", ownFront == nil, "\(String(describing: ownFront))"),
        ]
    }

    // MARK: Edge tray

    static func edgeTray() -> [Check] {
        typealias L = EdgeTrayLogic
        let screens = [displayA, displayB]
        let seam = L.screen(touching: .right, at: NSPoint(x: 1511, y: 500), screens: screens)
        let farRight = L.screen(touching: .right, at: NSPoint(x: 3431, y: 500), screens: screens)
        let left = L.screen(touching: .left, at: NSPoint(x: 0, y: 500), screens: screens)
        let middle = L.screen(touching: .left, at: NSPoint(x: 700, y: 500), screens: screens)
        let frame = L.trayFrame(in: NSRect(x: 0, y: 70, width: 1512, height: 880), edge: .right)
        let table: [(String, L.Action, L.Action)] = [
            ("hidden, file dragged to edge -> show", L.decide(visible: false, fileDrag: true, atEdge: true, overTray: false, hasItems: false, hoverReveal: false), .show),
            ("hidden, plain pointer at edge -> none", L.decide(visible: false, fileDrag: false, atEdge: true, overTray: false, hasItems: true, hoverReveal: true), .none),
            ("shown, drag over tray -> keep", L.decide(visible: true, fileDrag: true, atEdge: false, overTray: true, hasItems: false, hoverReveal: false), .keep),
            ("shown, pointer over tray with items -> keep", L.decide(visible: true, fileDrag: false, atEdge: false, overTray: true, hasItems: true, hoverReveal: false), .keep),
            ("shown, pointer over empty tray -> hideSoon", L.decide(visible: true, fileDrag: false, atEdge: false, overTray: true, hasItems: false, hoverReveal: false), .hideSoon),
            ("shown, pointer left -> hideSoon", L.decide(visible: true, fileDrag: false, atEdge: false, overTray: false, hasItems: true, hoverReveal: true), .hideSoon),
            ("shown, hover option at edge -> keep", L.decide(visible: true, fileDrag: false, atEdge: true, overTray: false, hasItems: false, hoverReveal: true), .keep),
        ]
        return [
            Check("EdgeTrayLogic.screen seam between displays is not an edge", seam == nil, "\(String(describing: seam))"),
            Check("EdgeTrayLogic.screen outer right edge -> display B", farRight == displayB, "\(String(describing: farRight))"),
            Check("EdgeTrayLogic.screen left edge -> display A", left == displayA, "\(String(describing: left))"),
            Check("EdgeTrayLogic.screen middle of display -> nil", middle == nil, "\(String(describing: middle))"),
            Check("EdgeTrayLogic.trayFrame right column", frame == NSRect(x: 1512 - 280 - 8, y: 78, width: 280, height: 864), "\(frame)"),
        ] + table.map { Check("EdgeTrayLogic.decide \($0.0)", $0.1 == $0.2, "got \($0.1)") }
    }

    // MARK: Snap zones

    /// 1512x982 display, 32 pt menu bar, a bottom Dock reserving 70 pt.
    static let snapVisible = NSRect(x: 0, y: 0, width: 1512, height: 950)
    static let snapDock = NSRect(x: 380, y: 0, width: 752, height: 70)

    static func snapZones() -> [Check] {
        let area = WindowSnap.usable(screenVisible: snapVisible, dockFrames: [snapDock])
        var checks = [Check("Snap usable area excludes the bottom Dock", area == NSRect(x: 0, y: 70, width: 1512, height: 880), "\(area)")]
        for layout in SnapZones.Layout.allCases {
            let frames = layout.zones.map { SnapZones.frame(of: $0, in: area) }
            let inside = frames.allSatisfy { area.contains($0) }
            let total = frames.reduce(0) { $0 + $1.width * $1.height }
            let overlap = frames.indices.contains { i in
                frames.indices.contains { j in i < j && !frames[i].intersection(frames[j]).isEmpty } }
            let whole = frames.allSatisfy { $0.origin.x == $0.origin.x.rounded() && $0.width == $0.width.rounded() }
            checks.append(Check("Snap \(layout) zones tile the area (no gap, no overlap, whole points)",
                                inside && !overlap && whole && total == area.width * area.height,
                                frames.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" }.joined(separator: " | ")))
        }
        let picker = SnapZones.pickerFrame(screen: displayA, visible: snapVisible)
        checks.append(Check("Snap picker top-centre under the menu bar",
                            abs(picker.midX - displayA.midX) <= 1 && picker.maxY == snapVisible.maxY - 8, "\(picker)"))
        let strip = SnapZones.screen(inTopStripAt: NSPoint(x: 700, y: 970), screens: [displayA, displayB])
        let guardBand = SnapZones.screen(inTopStripAt: NSPoint(x: 700, y: 981), screens: [displayA, displayB])
        checks.append(Check("Snap top strip triggers below the Mission Control edge", strip == displayA && guardBand == nil,
                            "strip \(String(describing: strip)), edge \(String(describing: guardBand))"))
        return checks
    }

    // MARK: Dock fit

    static func dockFit() -> [Check] {
        let apps = (0..<25).map { DockItem.app(bundlePath: "/Applications/App\($0).app", label: nil) }
        let max: CGFloat = 1512 - 16
        let fitted = DockFit.iconSize(items: apps + [.runningAppsZone], iconSize: 64, maxLength: max, rows: 1, padding: 6, vertical: false)
        let used = 25 * fitted + 24 * DockContentView.gap + 2 * (6 + 2)
        let roomy = DockFit.iconSize(items: Array(apps.prefix(5)), iconSize: 64, maxLength: max, rows: 1, padding: 6, vertical: false)
        let tiny = DockFit.iconSize(items: apps + apps + apps, iconSize: 64, maxLength: 600, rows: 1, padding: 6, vertical: false)
        let tail = DockFit.tailLength([.folder(path: "/tmp", label: nil, style: FolderStyle(view: .automatic)), .separator, .widget(.trash)], cellLen: 48)
        let skips = DockFit.tailLength([.widget(.trash), .runningAppsZone, .widget(.clock)], cellLen: 48)
        return [
            Check("DockFit.iconSize 25 apps shrink to fit 1512", fitted < 64 && used <= max, "icon \(fitted), length \(used) of \(max)"),
            Check("DockFit.iconSize few apps keep the set size", roomy == 64, "icon \(roomy)"),
            Check("DockFit.iconSize never below the minimum", tiny == 16, "icon \(tiny)"),
            Check("DockFit.tailLength folder + separator + trash", tail == 3 * DockContentView.gap + 2 * 48 + DockGapCell.separatorLength, "\(tail)"),
            Check("DockFit.tailLength skips a second zone", skips == 2 * (DockContentView.gap + 48), "\(skips)"),
        ]
    }

    // MARK: Window drag

    static func windowDrag() -> [Check] {
        let segments = [0, 29, 30, 45, 89.9, 90].map { WindowDrag.segment(x: $0, width: 90, count: 3) }
        let outside = [WindowDrag.segment(x: -1, width: 90, count: 3), WindowDrag.segment(x: 91, width: 90, count: 3),
                       WindowDrag.segment(x: 10, width: 90, count: 0), WindowDrag.segment(x: 0, width: 0, count: 3)]
        let parsed = WindowDrag.parse(WindowDrag.token(pid: 412, windowID: 9001))
        let bad = [WindowDrag.parse("x:1"), WindowDrag.parse("0:5"), WindowDrag.parse("5:0"), WindowDrag.parse("1:2:3")]
        return [
            Check("WindowDrag.segment maps x to desktop segments", segments == [0, 0, 1, 1, 2, 2], "\(segments)"),
            Check("WindowDrag.segment outside or empty -> nil", outside.allSatisfy { $0 == nil }, "\(outside)"),
            Check("WindowDrag token round-trips", parsed?.pid == 412 && parsed?.windowID == 9001, "\(String(describing: parsed))"),
            Check("WindowDrag.parse rejects malformed tokens", bad.allSatisfy { $0 == nil }, ""),
        ]
    }

    // MARK: Notch

    static func notch() -> [Check] {
        typealias L = NotchShelfLogic
        let notched = L.notchRect(frame: displayA, topInset: 32, leftWidth: 662, rightWidth: 662)
        let flat = L.notchRect(frame: displayA, topInset: 0, leftWidth: nil, rightWidth: nil)
        let fake = L.hotspot(frame: displayB, visibleFrame: NSRect(x: 1512, y: 0, width: 1920, height: 1055), notch: nil, allowFake: true)
        let noFake = L.hotspot(frame: displayB, visibleFrame: NSRect(x: 1512, y: 0, width: 1920, height: 1055), notch: nil, allowFake: false)
        let open = notched.map { L.expandedFrame(around: $0, in: displayA) }
        return [
            Check("NotchShelfLogic.notchRect notched 1512x982", notched == NSRect(x: 662, y: 950, width: 188, height: 32), "\(String(describing: notched))"),
            Check("NotchShelfLogic.notchRect no notch -> nil", flat == nil, "\(String(describing: flat))"),
            Check("NotchShelfLogic.hotspot fake notch is menu-bar tall", fake == NSRect(x: 1512 + 860, y: 1055, width: 200, height: 25), "\(String(describing: fake))"),
            Check("NotchShelfLogic.hotspot fake notch off -> nil", noFake == nil, "\(String(describing: noFake))"),
            Check("NotchShelfLogic.expandedFrame hangs centred from the top",
                  open == NSRect(x: 546, y: 982 - 260, width: 420, height: 260), "\(String(describing: open))"),
        ]
    }
}
