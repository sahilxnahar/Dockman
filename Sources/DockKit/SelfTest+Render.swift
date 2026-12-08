import AppKit
import ConfigKit

/// Off-screen renders for the self-test. Views live in borderless windows that are never ordered
/// on screen (deferred, so no window-server window exists) and are captured with `cacheDisplay`.
@MainActor
extension DockSelfTest {
    public struct RenderResult {
        public var images: [String] = []
        public var checks: [Check] = []
        public var skipped: [String] = []
    }

    /// Writes `<name>.png` for `view` laid out at `size`. `windowFrame` places the (never shown)
    /// window for views that read their window's frame. Light or dark appearance.
    @discardableResult
    public static func snapshot(_ view: NSView, size: NSSize, dark: Bool, name: String, in dir: URL,
                                windowFrame: NSRect? = nil, result: inout RenderResult) -> Bool {
        let frame = windowFrame ?? NSRect(origin: NSPoint(x: -30000, y: -30000), size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // A backdrop like a desktop, so translucent and clear views read in the picture.
        let backdrop = Backdrop(frame: NSRect(origin: .zero, size: size))
        view.frame = backdrop.bounds
        view.autoresizingMask = [.width, .height]
        backdrop.addSubview(view)
        window.contentView = backdrop
        for _ in 0..<2 {
            backdrop.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))   // let SwiftUI/AppKit settle
        }
        backdrop.display()
        guard let rep = backdrop.bitmapImageRepForCachingDisplay(in: backdrop.bounds) else {
            result.skipped.append("\(name): no bitmap"); return false
        }
        backdrop.cacheDisplay(in: backdrop.bounds, to: rep)
        let file = "\(name).png"
        guard let png = rep.representation(using: .png, properties: [:]),
              (try? png.write(to: dir.appendingPathComponent(file))) != nil else {
            result.skipped.append("\(name): write failed"); return false
        }
        result.images.append(file)
        window.contentView = nil
        return true
    }

    /// Every DockKit view the self-test draws, plus the checks that need a laid-out view.
    public static func renderAll(into dir: URL) -> RenderResult {
        var r = RenderResult()
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            renderDock(vertical: false, dark: dark, suffix: suffix, dir: dir, &r)
            renderDock(vertical: true, dark: dark, suffix: suffix, dir: dir, &r)
            renderTray(items: true, dark: dark, suffix: suffix, dir: dir, &r)
            renderTray(items: false, dark: dark, suffix: suffix, dir: dir, &r)
            snapshot(SnapPickerView.hovering(), size: SnapZones.pickerSize, dark: dark, name: "snap-picker-\(suffix)", in: dir, result: &r)
            renderDesktopTile(dark: dark, suffix: suffix, dir: dir, &r)
            renderPreview(needsPermission: false, dark: dark, name: "window-preview-\(suffix)", dir: dir, &r)
        }
        snapshot(SnapDiagram(), size: SnapDiagram.size, dark: false, name: "snap-zones-1512x982", in: dir, result: &r)
        renderPreview(needsPermission: true, dark: false, name: "window-preview-permission-light", dir: dir, &r)
        renderNotch(dir: dir, &r)
        return r
    }

    // MARK: Dock

    static let systemApps = ["Calculator", "Calendar", "Chess", "Clock", "Contacts", "Dictionary", "FaceTime",
                             "Find My", "Font Book", "Freeform", "Home", "Image Capture", "Mail", "Maps", "Messages",
                             "Music", "News", "Notes", "Photo Booth", "Photos", "Podcasts", "Preview",
                             "Reminders", "Shortcuts", "Stickies"].map { "/System/Applications/\($0).app" }
    static let utilityApps = ["Activity Monitor", "Console", "Disk Utility", "Terminal", "Screenshot", "Script Editor",
                              "System Information", "VoiceOver Utility", "Grapher", "Keychain Access",
                              "Migration Assistant", "Bluetooth File Exchange"].map { "/System/Applications/Utilities/\($0).app" }

    private static func renderDock(vertical: Bool, dark: Bool, suffix: String, dir: URL, _ r: inout RenderResult) {
        let screen = vertical ? displayA.height : displayA.width
        let maxLen = screen - 2 * max(CGFloat(Appearance.defaultEdgeGap), 8)   // as DockController.maxLength
        let appearance = Appearance(edge: vertical ? .left : .bottom)
        let items = systemApps.map { DockItem.app(bundlePath: $0, label: nil) } + [
            .runningAppsZone,
            .folder(path: "/System/Applications/Utilities", label: "Utilities", style: FolderStyle(view: .automatic)),
            .widget(vertical ? .desktops : .trash),
        ]
        let running = systemApps.prefix(6).enumerated().map { i, p in
            RunningAppInfo(bundleID: nil, bundlePath: p, name: (p as NSString).lastPathComponent, isActive: i == 0)
        } + utilityApps.map { RunningAppInfo(bundleID: nil, bundlePath: $0, name: ($0 as NSString).lastPathComponent, isActive: false) }
        let padding = CGFloat(appearance.padding)
        let size = DockFit.iconSize(items: items, iconSize: CGFloat(appearance.iconSize), maxLength: maxLen,
                                    rows: 1, padding: padding, vertical: vertical)
        let view = DockContentView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        view.windowPreviews = false
        view.configure(items: items, iconSize: size, running: running, vertical: vertical, maxLength: maxLen,
                       style: appearance.style, edge: appearance.edge, padding: padding,
                       cornerRadius: CGFloat(appearance.cornerRadius))
        let fit = view.fittingSize()
        let length = vertical ? fit.height : fit.width
        let cells = view.allCells.compactMap { $0 as? DockItemCell }
        let tailShown = cells.contains { $0.item == items.last } && cells.contains { if case .folder = $0.item { return true }; return false }
        let zone = cells.filter { $0.modelIndex == nil }.count
        if !dark {
            let kind = vertical ? "vertical (left, 982 tall)" : "bottom 1512 wide"
            r.checks.append(Check("Dock \(kind): 25 apps + zone + folder + \(vertical ? "desktops" : "trash") fit",
                                  length <= maxLen && tailShown,
                                  "icon \(size), length \(length) of \(maxLen), zone apps shown \(zone) of \(utilityApps.count), tail shown \(tailShown)"))
        }
        let name = vertical ? "dock-vertical" : "dock-1512"
        snapshot(view, size: fit, dark: dark, name: "\(name)-\(suffix)", in: dir, result: &r)
    }

    // MARK: Tray, notch

    private static func shelfFixture(in dir: URL) -> URL {
        let shelf = dir.appendingPathComponent(".fixture-shelf", isDirectory: true)
        try? FileManager.default.removeItem(at: shelf)
        try? FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        for target in ["/System/Applications/TextEdit.app", "/System/Applications/Utilities/Terminal.app",
                       "/etc/hosts", "/System/Library/Fonts"] {
            let url = URL(fileURLWithPath: target)
            try? FileManager.default.createSymbolicLink(at: shelf.appendingPathComponent(url.lastPathComponent), withDestinationURL: url)
        }
        return shelf
    }

    private static func renderTray(items: Bool, dark: Bool, suffix: String, dir: URL, _ r: inout RenderResult) {
        let tray = EdgeTrayView()
        tray.shelfDirectory = items ? shelfFixture(in: dir) : dir.appendingPathComponent(".fixture-empty-shelf")
        tray.reload()
        if !dark {
            r.checks.append(Check("EdgeTrayView lists the fixture shelf (\(items ? 4 : 0) items)",
                                  tray.itemCount == (items ? 4 : 0), "items \(tray.itemCount)"))
        }
        snapshot(tray, size: NSSize(width: EdgeTrayLogic.width, height: 360), dark: dark,
                 name: "edge-tray-\(items ? "items" : "empty")-\(suffix)", in: dir, result: &r)
    }

    private static func renderNotch(dir: URL, _ r: inout RenderResult) {
        guard let spot = NotchShelfLogic.notchRect(frame: displayA, topInset: 32, leftWidth: 662, rightWidth: 662) else {
            r.skipped.append("notch-shelf: no notch rect"); return
        }
        let frame = NotchShelfLogic.expandedFrame(around: spot, in: displayA)
        let view = NotchShelfView()
        view.spot = spot
        if let tray = firstSubview(of: EdgeTrayView.self, in: view) { tray.shelfDirectory = shelfFixture(in: dir) }
        view.reload(event: "11:00  Standup")
        snapshot(view, size: frame.size, dark: true, name: "notch-shelf", in: dir, windowFrame: frame, result: &r)
    }

    static func firstSubview<T: NSView>(of type: T.Type, in view: NSView) -> T? {
        for sub in view.subviews {
            if let hit = sub as? T ?? firstSubview(of: type, in: sub) { return hit }
        }
        return nil
    }

    // MARK: Desktops, previews

    private static func renderDesktopTile(dark: Bool, suffix: String, dir: URL, _ r: inout RenderResult) {
        let image = NSImageView(image: DesktopSwitcher.tile(size: 96, screen: nil))
        image.imageScaling = .scaleNone
        snapshot(image, size: NSSize(width: 120, height: 120), dark: dark, name: "desktop-switcher-\(suffix)", in: dir, result: &r)
    }

    private static func renderPreview(needsPermission: Bool, dark: Bool, name: String, dir: URL, _ r: inout RenderResult) {
        let titles = ["Quarterly report — Pages", "Inbox (3)", "A very long window title that should truncate nicely in the tile"]
        let paths = ["/System/Applications/TextEdit.app", "/System/Applications/Mail.app", "/System/Applications/Notes.app"]
        let entries = zip(titles, paths).enumerated().map { i, pair in
            WindowPreview.Entry(title: pair.0, minimized: i == 2, window: nil,
                                image: needsPermission || i == 2 ? nil
                                    : NSWorkspace.shared.icon(forFile: pair.1).cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        let content = PreviewContent(entries: entries, app: .current, vertical: false, needsPermission: needsPermission,
                                     onPick: { _ in }, onAllow: {})
        snapshot(content, size: content.fittingSize, dark: dark, name: name, in: dir, result: &r)
    }
}

/// Plain desktop-like backdrop behind every render.
private final class Backdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSGradient(starting: dark ? NSColor(white: 0.22, alpha: 1) : NSColor(white: 0.93, alpha: 1),
                   ending: dark ? NSColor(red: 0.12, green: 0.14, blue: 0.24, alpha: 1) : NSColor(red: 0.78, green: 0.84, blue: 0.95, alpha: 1))?
            .draw(in: bounds, angle: -60)
    }
}

extension SnapPickerView {
    static func hovering() -> SnapPickerView {
        let view = SnapPickerView(frame: NSRect(origin: .zero, size: SnapZones.pickerSize))
        view.hovered = (layout: 3, zone: 0)
        return view
    }
}

/// The four snap layouts on a 1512x982 display with a bottom Dock reserved, at quarter scale.
private final class SnapDiagram: NSView {
    static let scale: CGFloat = 0.25
    static let size = NSSize(width: 2 * (1512 * scale) + 30, height: 2 * (982 * scale) + 30)

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let area = WindowSnap.usable(screenVisible: DockSelfTest.snapVisible, dockFrames: [DockSelfTest.snapDock])
        let s = Self.scale
        func scaled(_ r: NSRect, _ o: NSPoint) -> NSRect { NSRect(x: o.x + r.minX * s, y: o.y + r.minY * s, width: r.width * s, height: r.height * s) }
        for (i, layout) in SnapZones.Layout.allCases.enumerated() {
            let o = NSPoint(x: 10 + CGFloat(i % 2) * (1512 * s + 10), y: 10 + CGFloat(1 - i / 2) * (982 * s + 10))
            NSColor.black.withAlphaComponent(0.75).setFill()
            scaled(DockSelfTest.displayA, o).fill()
            NSColor.systemGray.setFill()
            scaled(DockSelfTest.snapDock, o).fill()
            for zone in layout.zones {
                let r = scaled(SnapZones.frame(of: zone, in: area), o).insetBy(dx: 1.5, dy: 1.5)
                NSColor.controlAccentColor.withAlphaComponent(0.35).setFill()
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
                NSColor.controlAccentColor.setStroke()
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).stroke()
            }
            ("\(layout)" as NSString).draw(at: NSPoint(x: o.x + 6, y: o.y + 982 * s - 20),
                                           withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.boldSystemFont(ofSize: 12)])
        }
    }
}
