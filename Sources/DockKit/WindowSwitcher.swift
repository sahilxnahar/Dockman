import AppKit
import ApplicationServices
import ScreenCaptureKit

/// ⌥Tab window switcher: hold Option, Tab / Shift-Tab to move, Esc to cancel, release Option
/// to bring the chosen window forward. Lists every standard, non-minimised window of the running
/// regular apps, most recently used app first. Needs Accessibility; thumbnails need Screen
/// Recording (app icons stand in without it). The panel never takes focus from the front app.
@MainActor
public final class WindowSwitcher {
    public static let shared = WindowSwitcher()

    struct Item {
        let app: NSRunningApplication
        let entry: WindowPreview.Entry
    }

    /// A sanity cap on windows read (the grid scrolls, so this is only a guard against runaway apps).
    nonisolated static let maxItems = 300

    /// True on open, false on close, so the host can claim ⌥Esc only while the switcher is up.
    public var onActiveChange: ((Bool) -> Void)?

    private var items: [Item] = []
    private var selected = 0
    private var panel: NSPanel?
    private var tiles: [SwitcherTile] = []
    private var monitors: [Any] = []
    /// Backstop for a missed Option release (macOS withholds key events in secure text fields).
    private var releaseWatch: Timer?
    /// Bumped on close so late thumbnails can't land on a newer switcher.
    private var generation = 0
    /// Tab presses that arrive while the window list is still being read (net steps forward).
    private var pendingSteps: Int?

    public var isActive: Bool { panel?.isVisible == true }

    // MARK: Pure ordering and selection

    /// Frontmost app first, then apps in the order their windows sit on screen (front to back),
    /// then the rest as given. `stacking` may repeat pids; first appearance wins.
    nonisolated static func appOrder(_ pids: [pid_t], stacking: [pid_t], frontmost: pid_t?) -> [pid_t] {
        var rank: [pid_t: Int] = [:]
        for pid in ([frontmost].compactMap { $0 } + stacking) where rank[pid] == nil { rank[pid] = rank.count }
        return pids.enumerated()
            .sorted { (rank[$0.element] ?? Int.max, $0.offset) < (rank[$1.element] ?? Int.max, $1.offset) }
            .map(\.element)
    }

    /// Like ⌘Tab: Tab starts on the window behind the current one, Shift-Tab on the last.
    nonisolated static func initialSelection(count: Int, forward: Bool) -> Int {
        guard count > 1 else { return 0 }
        return forward ? 1 : count - 1
    }

    nonisolated static func step(_ index: Int, count: Int, forward: Bool) -> Int {
        guard count > 0 else { return 0 }
        return ((index + (forward ? 1 : -1)) % count + count) % count
    }

    nonisolated static func columns(count: Int, fitting width: CGFloat, tile: CGFloat, spacing: CGFloat) -> Int {
        max(1, min(count, Int((width + spacing) / (tile + spacing))))
    }

    /// The grid's visible height: all of it when it fits in 85% of the screen, else that much (it scrolls).
    nonisolated static func viewportHeight(grid: CGFloat, screen: CGFloat, inset: CGFloat) -> CGFloat {
        min(grid, max(screen * 0.85 - inset * 2, 1))
    }

    // MARK: Keys

    /// ⌥Tab (forward) or ⌥⇧Tab (back): open the switcher, or move the selection if it is up.
    public func step(forward: Bool) {
        guard AXIsProcessTrusted() else { return }
        if isActive { select(Self.step(selected, count: items.count, forward: forward)); return }
        if let steps = pendingSteps { pendingSteps = steps + (forward ? 1 : -1); return }
        pendingSteps = 0
        // Accessibility calls can stall on a hung app, so the list is read off the main thread.
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid()
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.gather(apps, frontmost: front) }.value
            let extra = pendingSteps ?? 0
            pendingSteps = nil
            guard !found.isEmpty else { return }
            var first = Self.initialSelection(count: found.count, forward: forward)
            for _ in 0..<abs(extra) { first = Self.step(first, count: found.count, forward: extra > 0) }
            // A quick tap released before we got here switches straight away, like ⌘Tab.
            guard Self.optionHeld else { pick(found[first]); return }
            items = found
            open(selecting: first)
        }
    }

    /// ⌥Esc: close without switching.
    public func cancel() { close() }

    /// The switcher shortcut's modifiers (⌥ by default): the switcher stays open while they're held.
    /// None (a bare function key) switches on the first press.
    public static var holdModifiers: NSEvent.ModifierFlags = .option

    private static var optionHeld: Bool {
        guard !holdModifiers.isEmpty else { return false }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let pairs: [(NSEvent.ModifierFlags, CGEventFlags)] = [(.option, .maskAlternate), (.control, .maskControl),
                                                               (.command, .maskCommand), (.shift, .maskShift)]
        return pairs.allSatisfy { !holdModifiers.contains($0.0) || flags.contains($0.1) }
    }

    // MARK: Gathering

    nonisolated private static func gather(_ apps: [NSRunningApplication], frontmost: pid_t?) -> [Item] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let stacking = info.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }
            .compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }
        let byPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        let order = Self.appOrder(apps.map(\.processIdentifier), stacking: stacking, frontmost: frontmost)
        var result: [Item] = []
        for pid in order {
            guard let app = byPID[pid] else { continue }
            for entry in WindowPreview.accessibilityWindows(of: app) where !entry.minimized {
                result.append(Item(app: app, entry: entry))
            }
            if result.count >= Self.maxItems { break }
        }
        return Array(result.prefix(Self.maxItems))
    }

    // MARK: Panel

    private func open(selecting first: Int) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let spacing: CGFloat = 8, inset: CGFloat = 14
        let cols = Self.columns(count: items.count, fitting: visible.width * 0.9 - inset * 2,
                                tile: SwitcherTile.size.width, spacing: spacing)
        tiles = items.enumerated().map { index, item in
            SwitcherTile(item: item, position: index + 1, of: items.count) { [weak self] in
                guard let self, self.isActive else { return }
                self.selected = index
                self.commit()
            }
        }
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = spacing
        for start in stride(from: 0, to: tiles.count, by: cols) {
            let row = NSStackView(views: Array(tiles[start..<min(start + cols, tiles.count)]))
            row.orientation = .horizontal
            row.spacing = spacing
            rows.addArrangedSubview(row)
        }

        let content = NSVisualEffectView()
        content.material = .hudWindow
        content.blendingMode = .behindWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 18
        content.layer?.masksToBounds = true
        // More rows than fit on screen scroll; the selection is kept in view (see `select`).
        let gridSize = rows.fittingSize
        rows.frame = NSRect(origin: .zero, size: gridSize)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = rows
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: inset),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -inset),
            scroll.widthAnchor.constraint(equalToConstant: gridSize.width),
            scroll.heightAnchor.constraint(equalToConstant: Self.viewportHeight(grid: gridSize.height,
                                                                                 screen: visible.height, inset: inset)),
        ])
        content.setAccessibilityElement(true)
        content.setAccessibilityRole(.list)
        content.setAccessibilityLabel("Window switcher")
        panel.contentView = content

        let size = content.fittingSize
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = still ? 1 : 0
        panel.orderFrontRegardless()
        if !still {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }

        // Releasing Option ends the switch. Global covers other apps; local covers ours.
        let released: (NSEvent) -> Void = { [weak self] event in
            guard Self.holdModifiers.isEmpty || !event.modifierFlags.contains(Self.holdModifiers) else { return }
            MainActor.assumeIsolated { self?.commit() }
        }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: released),
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { released($0); return $0 },
        ].compactMap { $0 }
        releaseWatch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if !Self.optionHeld { self?.commit() } }
        }
        onActiveChange?(true)
        select(first)
        // Option may have been let go while we were building the panel, before the monitor existed.
        if !Self.optionHeld { commit(); return }
        if CGPreflightScreenCaptureAccess() { loadThumbnails() }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }

    private func select(_ index: Int) {
        guard tiles.indices.contains(index) else { return }
        selected = index
        for (i, tile) in tiles.enumerated() { tile.isSelected = i == index }
        tiles[index].scrollToVisible(tiles[index].bounds)
        // The panel never becomes key, so VoiceOver can't follow focus; speak the choice instead.
        NSAccessibility.post(element: tiles[index], notification: .announcementRequested, userInfo: [
            .announcement: tiles[index].accessibilityLabel() ?? "",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// One window list for every app, then thumbnails filled in app by app as they arrive.
    private func loadThumbnails() {
        let token = generation
        Task { @MainActor in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            else { return }
            var start = 0
            while start < items.count, token == generation {
                let app = items[start].app
                let end = items[start...].firstIndex { $0.app.processIdentifier != app.processIdentifier } ?? items.count
                let shots = await WindowPreview.capture(app: app, matching: items[start..<end].map(\.entry), in: content, limit: .max)
                guard token == generation else { return }
                for (offset, shot) in shots.enumerated() { tiles[start + offset].setThumbnail(shot.image) }
                start = end
            }
        }
    }

    private func commit() {
        guard isActive, items.indices.contains(selected) else { close(); return }
        let item = items[selected]
        close()
        pick(item)
    }

    private func pick(_ item: Item) {
        if let window = item.entry.window { AppControl.raise(window, in: item.app) } else { item.app.activate() }
    }

    private func close() {
        let wasActive = isActive
        generation += 1
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        releaseWatch?.invalidate()
        releaseWatch = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        tiles.removeAll()
        items.removeAll()
        if wasActive { onActiveChange?(false) }
    }
}

// MARK: - Tile

/// One window: thumbnail (app icon until it arrives), then app icon and title beneath.
final class SwitcherTile: NSView {
    static let size = NSSize(width: 196, height: 150)
    private static let thumb = NSSize(width: 180, height: 112)

    private let preview = NSImageView()
    private let onPick: () -> Void

    var isSelected = false {
        didSet {
            layer?.backgroundColor = isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor : nil
            layer?.borderWidth = isSelected ? 2 : 0
            setAccessibilitySelected(isSelected)
        }
    }

    init(item: WindowSwitcher.Item, position: Int, of total: Int, onPick: @escaping () -> Void) {
        self.onPick = onPick
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderColor = NSColor.controlAccentColor.cgColor

        let icon = item.app.icon ?? NSWorkspace.shared.icon(for: .application)
        preview.image = icon
        preview.imageScaling = .scaleProportionallyDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 6
        preview.layer?.masksToBounds = true

        let badge = NSImageView(image: icon)
        badge.imageScaling = .scaleProportionallyUpOrDown
        let label = NSTextField(labelWithString: item.entry.title)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let caption = NSStackView(views: [badge, label])
        caption.orientation = .horizontal
        caption.spacing = 5

        let stack = NSStackView(views: [preview, caption])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.size.width),
            heightAnchor.constraint(equalToConstant: Self.size.height),
            preview.widthAnchor.constraint(equalToConstant: Self.thumb.width),
            preview.heightAnchor.constraint(equalToConstant: Self.thumb.height),
            badge.widthAnchor.constraint(equalToConstant: 16),
            badge.heightAnchor.constraint(equalToConstant: 16),
            caption.widthAnchor.constraint(lessThanOrEqualToConstant: Self.thumb.width),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
        ])

        let appName = item.app.localizedName ?? "App"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(item.entry.title), \(appName), \(position) of \(total)")
        toolTip = item.entry.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setThumbnail(_ image: CGImage?) {
        guard let image else { return }
        preview.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        preview.imageScaling = .scaleProportionallyUpOrDown
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPick() }
    }
    override func accessibilityPerformPress() -> Bool { onPick(); return true }
}
