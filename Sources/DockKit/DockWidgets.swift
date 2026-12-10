import AppKit
import IOKit.ps
import ConfigKit

/// Live widgets (clock, battery, shelf, recent items). Updates are event-driven:
/// the clock ticks once a minute on the minute, the battery redraws only when the
/// system posts a power-source change. Nothing runs until a widget is on a Dock.
public enum DockWidgets {
    public static let changed = Notification.Name("xyz.waqas.dockman.widgetsChanged")
    /// The app's Profiles menu (switch, save), shown by the Profile widget; the active profile is checked.
    public static var profilesMenu: (() -> NSMenu)?
    /// The saved profile matching the current Docks, if any; cheap enough for hover.
    public static var activeProfileName: (() -> String?)?

    // MARK: Ticker

    private static var minuteTimer: Timer?
    private static var powerSource: CFRunLoopSource?
    private final class Weak { weak var value: AnyObject?; init(_ v: AnyObject) { value = v } }
    /// Observer tokens per kind; a cell's token dies with the cell, so an empty list means no widget is shown.
    private static var cells: [WidgetKind: [Weak]] = [:]

    /// True while any of `kinds` still has a live observer (dead ones are pruned).
    private static func live(_ kinds: [WidgetKind]) -> Bool {
        kinds.contains { k in cells[k]?.removeAll { $0.value == nil }; return !(cells[k]?.isEmpty ?? true) }
    }

    /// True while a cell showing `kind` is on a Dock.
    static func isLive(_ kind: WidgetKind) -> Bool { live([kind]) }

    /// Start the shared minute tick / power notifications (idempotent).
    static func startUpdates(for kind: WidgetKind) {
        switch kind {
        case .clock where minuteTimer == nil:
            // Fire on the next minute boundary, then every 60 s.
            let next = ceil(Date().timeIntervalSinceReferenceDate / 60) * 60
            let timer = Timer(fire: Date(timeIntervalSinceReferenceDate: next + 0.05), interval: 60, repeats: true) { _ in
                guard live([.clock, .calendar]) else { minuteTimer?.invalidate(); minuteTimer = nil; return }   // widget removed
                NotificationCenter.default.post(name: changed, object: WidgetKind.clock)
                NotificationCenter.default.post(name: changed, object: WidgetKind.calendar)
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            minuteTimer = timer
        case .battery where powerSource == nil:
            guard let source = IOPSNotificationCreateRunLoopSource({ _ in
                guard DockWidgets.live([.battery]) else {   // widget removed; C callback, so no implicit self
                    if let s = DockWidgets.powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .defaultMode) }
                    DockWidgets.powerSource = nil
                    return
                }
                NotificationCenter.default.post(name: DockWidgets.changed, object: WidgetKind.battery)
            }, nil)?.takeRetainedValue() else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSource = source
        case .clipboard:
            startClipboardWatch()
        case .calendar:
            startCalendar(); startUpdates(for: .clock)   // restarts the tick if it stopped meanwhile
        case .desktops:
            DesktopSwitcher.startWatching()
        default:
            WidgetTools.startUpdates(for: kind)
        }
    }

    /// Run `handler` on the main queue when `kind` changes. Filters in the closure: a Swift enum
    /// as the `object:` filter is boxed afresh on each call, so NotificationCenter never matches it.
    static func observe(_ kind: WidgetKind, _ handler: @escaping () -> Void) -> NSObjectProtocol {
        let token = NotificationCenter.default.addObserver(forName: changed, object: nil, queue: .main) { note in
            if (note.object as? WidgetKind) == kind { handler() }
        }
        cells[kind, default: []].removeAll { $0.value == nil }
        cells[kind, default: []].append(Weak(token))
        return token
    }

    static func tileImage(size: CGFloat, top: String, main: String) -> NSImage {
        tile(size: size, top: top, main: main, mainColor: .labelColor)
    }

    // MARK: Icons

    static func image(for kind: WidgetKind, size: CGFloat) -> NSImage? {
        switch kind {
        case .clock:   return tile(size: size, top: dayText(), main: timeText(), mainColor: .labelColor)
        case .battery: return batteryImage(size: size)
        case .calendar: return calendarTile(size: size)
        case .systemStats: return SystemStats.image(size: size)
        default:       return WidgetTools.image(for: kind, size: size)
        }
    }

    /// Spoken description for VoiceOver.
    static func accessibilityText(for kind: WidgetKind) -> String {
        switch kind {
        case .clock:
            return "Clock, " + DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .short)
        case .battery:
            guard let b = battery() else { return "Battery, on power adapter" }
            return "Battery \(b.percent)%" + (b.charging ? ", charging" : "")
        case .calendar:
            return calendarAccessibilityText()
        case .systemStats:
            return SystemStats.accessibilityText()
        case .desktops:
            return DesktopSwitcher.label(screen: nil)
        case .profiles:
            let active = activeProfileName?()
            return active.map { "Profile: \($0)" } ?? "Profile: none active"
        default:
            return WidgetTools.accessibilityText(for: kind) ?? kind.displayName
        }
    }

    private static func timeText() -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f.string(from: Date()).replacingOccurrences(of: " AM", with: "").replacingOccurrences(of: " PM", with: "")
    }
    private static func dayText() -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d")
        return f.string(from: Date()).uppercased()
    }

    /// A rounded tile with a small caption over a large value; drawn lazily so it
    /// follows light/dark mode.
    private static func tile(size: CGFloat, top: String, main: String, mainColor: NSColor) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = rect.insetBy(dx: size * 0.06, dy: size * 0.06)
            let path = NSBezierPath(roundedRect: inset, xRadius: size * 0.22, yRadius: size * 0.22)
            NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.stroke()
            let center = NSMutableParagraphStyle()
            center.alignment = .center
            let small: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size * 0.15, weight: .semibold),
                .foregroundColor: NSColor.systemRed, .paragraphStyle: center]
            let big: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size * 0.3, weight: .medium),
                .foregroundColor: mainColor, .paragraphStyle: center]
            (top as NSString).draw(in: NSRect(x: inset.minX, y: inset.maxY - size * 0.3, width: inset.width, height: size * 0.2), withAttributes: small)
            (main as NSString).draw(in: NSRect(x: inset.minX, y: inset.minY + size * 0.14, width: inset.width, height: size * 0.4), withAttributes: big)
            return true
        }
    }

    struct BatteryState { let percent: Int; let charging: Bool }

    static func battery() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            let charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
            return BatteryState(percent: Int((Double(cur) / Double(max) * 100).rounded()), charging: charging)
        }
        return nil
    }

    private static func batteryImage(size: CGFloat) -> NSImage {
        guard let b = battery() else { return tile(size: size, top: "POWER", main: "AC", mainColor: .labelColor) }
        let color: NSColor = b.charging ? .systemGreen : (b.percent <= 20 ? .systemRed : .labelColor)
        return tile(size: size, top: b.charging ? "⚡︎ CHARGING" : "BATTERY", main: "\(b.percent)%", mainColor: color)
    }

    // MARK: Shelf (a folder of links to parked files)

    public static var shelfDirectory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("xyz.waqas.dockman/Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Park files on the shelf as symlinks (the originals never move). A file already parked is skipped.
    static func addToShelf(_ urls: [URL], in dir: URL = shelfDirectory) {
        var parked = Set(shelfItems(in: dir).map(\.original.path))
        for var url in urls where parked.insert(url.path).inserted {
            // Temporary files (screenshot thumbnails, some browser/Mail drags) vanish later: keep a copy instead.
            if isTemporary(url) {
                let keptDir = dir.appendingPathComponent(".kept").resolvingSymlinksInPath().path
                let same = parked.contains { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.hasPrefix(keptDir) && ($0 as NSString).lastPathComponent == url.lastPathComponent
                    && sameFileStamp($0, url.path) }
                if same { continue }   // this file was parked already
                if let kept = keepCopy(url, in: dir) { url = kept }
            }
            var dest = dir.appendingPathComponent(url.lastPathComponent)
            var n = 2
            while (try? dest.checkResourceIsReachable()) == true || FileManager.default.destinationOfSymbolicLinkSafe(dest) != nil {
                dest = dir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(n)")
                    .appendingPathExtension(url.pathExtension)
                n += 1
            }
            try? FileManager.default.createSymbolicLink(at: dest, withDestinationURL: url)
        }
        NotificationCenter.default.post(name: changed, object: WidgetKind.shelf)
    }

    /// The parked links and the files they point to, sorted by name. Shared by the Shelf widget and the edge tray.
    static func shelfItems(in dir: URL = shelfDirectory) -> [(link: URL, original: URL)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.compactMap { name in
            let link = dir.appendingPathComponent(name)
            return FileManager.default.destinationOfSymbolicLinkSafe(link).map { (link, URL(fileURLWithPath: $0)) }
        }
    }

    /// True for files in the per-user temporary folders (/var/folders, NSTemporaryDirectory()), which macOS may delete later.
    static func isTemporary(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
        return path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/") || path.hasPrefix(tmp)
    }

    /// Copies `url` into the shelf's hidden ".kept" folder under a fresh name; nil if the copy fails.
    private static func keepCopy(_ url: URL, in dir: URL) -> URL? {
        let kept = dir.appendingPathComponent(".kept").appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
            let dest = kept.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch { return nil }
    }

    // shortcut: size+mtime, not bytes; a different file with identical name, size and mtime is treated as already parked
    private static func sameFileStamp(_ a: String, _ b: String) -> Bool {
        let fm = FileManager.default
        guard let x = try? fm.attributesOfItem(atPath: a), let y = try? fm.attributesOfItem(atPath: b) else { return false }
        return (x[.size] as? NSNumber) == (y[.size] as? NSNumber)
            && (x[.modificationDate] as? Date) == (y[.modificationDate] as? Date)
    }

    /// True only for a shelf link itself: a symlink directly inside the shelf folder. Anything
    /// else named by a drag (another app can put any path there) must never be removed.
    static func isShelfLink(_ path: String, in dir: URL = shelfDirectory) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path,
              !url.lastPathComponent.isEmpty, url.lastPathComponent != ".." else { return false }
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        return type == .typeSymbolicLink
    }

    /// Where discarded .kept copies go; tests swap in removeItem so nothing reaches ~/.Trash.
    static var trash: (URL) -> Void = { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    static func clearShelf(in dir: URL = shelfDirectory) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        where isShelfLink(dir.appendingPathComponent(name).path, in: dir) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))   // removes the link only
        }
        // Copies kept for temporary files go to the Trash, not away for good.
        let kept = dir.appendingPathComponent(".kept")
        if FileManager.default.fileExists(atPath: kept.path) { trash(kept) }
        NotificationCenter.default.post(name: changed, object: WidgetKind.shelf)
    }

    /// Un-parks one entry. If `discardKept`, the copy kept for a temporary file goes to the Trash too.
    static func unpark(_ link: URL, in dir: URL = shelfDirectory, discardKept: Bool) {
        guard isShelfLink(link.path, in: dir) else { return }
        let target = FileManager.default.destinationOfSymbolicLinkSafe(link).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }
        try? FileManager.default.removeItem(at: link)   // the link only
        let kept = dir.appendingPathComponent(".kept").resolvingSymlinksInPath()
        if discardKept, let folder = target?.deletingLastPathComponent(),
           folder.deletingLastPathComponent().path == kept.path {   // exactly .kept/<UUID>/
            trash(folder)
        }
        NotificationCenter.default.post(name: changed, object: WidgetKind.shelf)
    }

    // MARK: Recent items (Spotlight's last-used dates; no extra permission)

    private static var query: NSMetadataQuery?
    private static var queryToken: NSObjectProtocol?

    static func recentItems(limit: Int = 24, completion: @escaping ([URL]) -> Void) {
        query?.stop()
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemLastUsedDate >= %@", Date().addingTimeInterval(-7 * 86_400) as NSDate)
        q.searchScopes = [NSMetadataQueryLocalComputerScope]
        q.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        if let queryToken { NotificationCenter.default.removeObserver(queryToken) }
        queryToken = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { _ in
            q.stop()
            var urls: [URL] = []
            for i in 0..<q.resultCount where urls.count < limit {
                guard let item = q.result(at: i) as? NSMetadataItem,
                      let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                      !path.contains("/Library/"), !path.contains("/."),
                      FileManager.default.fileExists(atPath: path) else { continue }
                urls.append(URL(fileURLWithPath: path))
            }
            completion(urls)
        }
        query = q
        q.start()
    }

    /// Empty the user's Trash after a confirmation, as Finder does. Deletion runs off the main thread.
    static func emptyTrash() {
        guard let dir = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first else { NSSound.beep(); return }
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard !items.isEmpty else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.messageText = "Are you sure you want to permanently erase the \(items.count) item\(items.count == 1 ? "" : "s") in the Trash?"
        alert.informativeText = "You can't undo this action."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            items.forEach { try? FileManager.default.removeItem(at: $0) }
            DispatchQueue.main.async { DockSound.play(.remove) }
        }
    }

    // MARK: Click actions

    static func open(_ kind: WidgetKind) {
        switch kind {
        case .clock:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
        case .battery:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        case .trash:
            NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
        case .profiles:
            let menu = profilesMenu?() ?? NSMenu()
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        case .showDesktop:
            ShowDesktop.toggle()
        case .apps:
            LaunchGrid.shared.toggle()
        case .systemStats:
            SystemStats.openActivityMonitor()   // normally a popover (DockContentView)
        case .fileActions, .desktops:
            break   // needs the cell to anchor its menu; DockContentView handles the click
        case .shelf, .recents, .clipboard, .notes, .calendar:
            break   // shown as popovers by DockContentView
        case .nowPlaying, .timer, .calculator, .colorPicker, .keepAwake, .micCamera:
            _ = WidgetTools.click(kind)   // DockContentView opens the card when there is no quick job
        }
    }
}

private extension FileManager {
    /// Non-nil when `url` is a symlink (even a dangling one).
    func destinationOfSymbolicLinkSafe(_ url: URL) -> String? { try? destinationOfSymbolicLink(atPath: url.path) }
}
