import AppKit
import ScreenCaptureKit
import ConfigKit

/// Live window previews: rest the pointer on a running app's icon and its windows
/// appear as thumbnails beside the Dock; click one to bring that window forward.
/// Thumbnails need Screen Recording permission. Without it the panel lists window
/// titles (via Accessibility) and offers to turn previews on; it never prompts on its own.
@MainActor
public final class WindowPreview {
    public static let shared = WindowPreview()

    struct Entry {
        let title: String
        let minimized: Bool
        let window: AXUIElement?
        var image: CGImage?
        /// The captured window, so a live refresh can re-shoot the same one.
        var windowID: CGWindowID? = nil
    }

    static let openDelay: TimeInterval = 0.45
    static let switchDelay: TimeInterval = 0.06
    static let closeDelay: TimeInterval = 0.25
    nonisolated static let maxTiles = 8

    var panel: NSPanel?
    weak var owner: NSView?
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    /// Bumped on every show/dismiss so a slow capture can't open a stale panel.
    var generation = 0
    var pointerInPanel = false
    /// True while a tile is being dragged out, so the panel (the drag's source) stays up.
    var draggingTile = false
    var liveTimer: Timer?
    var liveGate = LiveRefreshGate()

    public var isShowing: Bool { panel?.isVisible == true }

    /// True while a preview opened from an icon inside `view` is up (or the pointer is on it).
    public func isShowing(from view: NSView?) -> Bool {
        guard let view, let owner, isShowing || pointerInPanel else { return false }
        return owner.isDescendant(of: view)
    }

    /// Called by a Dock icon as the pointer enters (`inside`) or leaves it.
    public func hover(_ cell: NSView, appPath: String, edge: Appearance.Edge, inside: Bool, delay: TimeInterval? = nil) {
        guard inside else { showWork?.cancel(); scheduleHide(); return }
        hideWork?.cancel()
        if owner === cell, isShowing { return }
        showWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak cell] in
            guard let self, let cell, cell.window != nil else { return }
            self.present(for: cell, appPath: appPath, edge: edge)
        }
        showWork = work
        // Once a preview is open, moving along the Dock switches it almost instantly.
        DispatchQueue.main.asyncAfter(deadline: .now() + (delay ?? (isShowing ? Self.switchDelay : Self.openDelay)), execute: work)
    }

    public func dismiss() {
        showWork?.cancel()
        hideWork?.cancel()
        generation += 1
        stopLive()
        pointerInPanel = false
        panel?.orderOut(nil)
        owner = nil
    }

    func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.pointerInPanel, !self.draggingTile else { return }
            self.dismiss()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeDelay, execute: work)
    }

    // MARK: Gathering windows

    private func present(for cell: NSView, appPath: String, edge: Appearance.Edge) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == appPath }) else {
            dismiss(); return
        }
        generation += 1
        stopLive()
        let token = generation
        let canCapture = CGPreflightScreenCaptureAccess()
        Task { @MainActor in
            // Accessibility can stall on a slow or hung app; keep it off the main thread.
            let axEntries = await Task.detached(priority: .userInitiated) { Self.accessibilityWindows(of: app) }.value
            guard token == self.generation, cell.window != nil else { return }
            guard canCapture else {
                // Titles only, plus a way to turn thumbnails on.
                guard !axEntries.isEmpty || !AXIsProcessTrusted() else { self.dismiss(); return }
                self.show(entries: axEntries, app: app, cell: cell, edge: edge, needsPermission: true)
                return
            }
            let entries = await Self.capture(app: app, matching: axEntries)
            for entry in entries {
                if let image = entry.image, let window = entry.window { MacDockExtras.remember(image, appPath: appPath, window: window) }
            }
            guard token == self.generation, cell.window != nil else { return }
            guard !entries.isEmpty else { self.dismiss(); return }
            self.show(entries: entries, app: app, cell: cell, edge: edge, needsPermission: false)
        }
    }

    /// The app's standard windows, front to back, as Accessibility reports them. Safe off the main thread.
    nonisolated static func accessibilityWindows(of app: NSRunningApplication) -> [Entry] {
        guard AXIsProcessTrusted() else { return [] }
        let list = (AppControl.value(AppControl.element(for: app), kAXWindowsAttribute) as? [AXUIElement]) ?? []
        return list.compactMap { w in
            guard (AppControl.value(w, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole as String else { return nil }
            let minimized = (AppControl.value(w, kAXMinimizedAttribute) as? Bool) ?? false
            let title = AppControl.title(w).flatMap { $0.isEmpty ? nil : $0 } ?? app.localizedName ?? "Window"
            return Entry(title: title, minimized: minimized, window: w, image: nil)
        }
    }

    /// Thumbnails from ScreenCaptureKit, paired with the Accessibility windows by title so
    /// a click can raise the exact window. Without Accessibility, the captured windows stand alone.
    static func capture(app: NSRunningApplication, matching axEntries: [Entry]) async -> [Entry] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else {
            return axEntries
        }
        return await capture(app: app, matching: axEntries, in: content)
    }

    /// Same as above against an already-fetched window list, so a caller covering many apps fetches it once.
    static func capture(app: NSRunningApplication, matching axEntries: [Entry], in content: SCShareableContent,
                        limit: Int = maxTiles) async -> [Entry] {
        var candidates = content.windows.filter {
            $0.owningApplication?.processID == app.processIdentifier
                && $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60
        }
        var entries: [(Entry, SCWindow?)] = []
        if axEntries.isEmpty {
            entries = candidates
                .filter { $0.isOnScreen || !($0.title ?? "").isEmpty }
                .map { (Entry(title: ($0.title ?? "").isEmpty ? (app.localizedName ?? "Window") : $0.title!,
                              minimized: false, window: nil, image: nil), $0) }
        } else {
            for entry in axEntries {
                // Window-server id first: same-titled windows ("zsh", "Untitled") must not swap thumbnails.
                let wid = entry.window.flatMap(WindowToDesktop.windowID(of:))
                let index = candidates.firstIndex { wid != nil && $0.windowID == wid }
                    ?? candidates.firstIndex { ($0.title ?? "") == entry.title }
                    ?? (axEntries.count == 1 ? candidates.firstIndex { $0.isOnScreen } : nil)
                entries.append((entry, index.map { candidates.remove(at: $0) }))
            }
        }
        var result: [Entry] = []
        for (entry, scWindow) in entries.prefix(limit) {
            var entry = entry
            if let scWindow, !entry.minimized {
                entry.image = await thumbnail(of: scWindow)
                if entry.image != nil { entry.windowID = scWindow.windowID }
            }
            result.append(entry)
        }
        return result
    }

    static func thumbnail(of window: SCWindow) async -> CGImage? {
        let config = SCStreamConfiguration()
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let fit = min(PreviewTile.maxThumb.width / window.frame.width, PreviewTile.maxThumb.height / window.frame.height, 1)
        config.width = max(Int(window.frame.width * fit * scale), 1)
        config.height = max(Int(window.frame.height * fit * scale), 1)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
    }

    // MARK: Panel

    private func show(entries: [Entry], app: NSRunningApplication, cell: NSView, edge: Appearance.Edge, needsPermission: Bool) {
        HoverLabel.shared.hide()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let wasVisible = panel.isVisible
        var shown = Array(entries.prefix(Self.maxTiles))
        let build = { [weak self] (shown: [Entry]) in
            PreviewContent(entries: shown, app: app, vertical: edge.isVertical, needsPermission: needsPermission,
                           onPick: { entry in
                               if let w = entry.window { AppControl.raise(w, in: app) } else { app.activate() }
                               self?.dismiss()
                           },
                           onAllow: {
                               self?.dismiss()
                               CGRequestScreenCaptureAccess()
                           })
        }
        var content = build(shown)
        // Drop the backmost windows until the panel fits the screen, so no tile lands off screen.
        if let visible = (cell.window?.screen ?? NSScreen.main)?.visibleFrame {
            while shown.count > 1, edge.isVertical ? content.fittingSize.height > visible.height - 12
                                                   : content.fittingSize.width > visible.width - 12 {
                shown.removeLast()
                content = build(shown)
            }
        }
        panel.contentView = content
        let size = content.fittingSize
        panel.setFrame(Self.frame(size: size, beside: cell, edge: edge), display: true)
        owner = cell
        if !wasVisible {
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            panel.alphaValue = still ? 1 : 0
            panel.orderFrontRegardless()
            if !still {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1
                }
            }
        }
        NSAccessibility.post(element: content, notification: .layoutChanged)
        if !needsPermission { startLive() }
        loadTabs(entries: shown, app: app, content: content, cell: cell, edge: edge)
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

    /// Beside the icon, toward the middle of the screen, kept fully on screen.
    static func frame(size: NSSize, beside cell: NSView, edge: Appearance.Edge) -> NSRect {
        guard let window = cell.window else { return NSRect(origin: .zero, size: size) }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame
        var size = size
        if let visible {   // tabs loaded later can still grow it; cut them off inside rather than go off screen
            size = NSSize(width: min(size.width, visible.width - 12), height: min(size.height, visible.height - 12))
        }
        let icon = window.convertToScreen(cell.convert(cell.bounds, to: nil))
        let gap: CGFloat = 8
        var origin: NSPoint
        switch edge {
        case .bottom: origin = NSPoint(x: icon.midX - size.width / 2, y: icon.maxY + gap)
        case .top:    origin = NSPoint(x: icon.midX - size.width / 2, y: icon.minY - gap - size.height)
        case .left:   origin = NSPoint(x: icon.maxX + gap, y: icon.midY - size.height / 2)
        case .right:  origin = NSPoint(x: icon.minX - gap - size.width, y: icon.midY - size.height / 2)
        }
        if let visible {
            origin.x = min(max(origin.x, visible.minX + 6), visible.maxX - size.width - 6)
            origin.y = min(max(origin.y, visible.minY + 6), visible.maxY - size.height - 6)
        }
        return NSRect(origin: origin, size: size)
    }
}

// MARK: - Views

/// The panel's content: a row (or column, for side Docks) of window tiles on popover material.
final class PreviewContent: NSVisualEffectView {
    private var tracking: NSTrackingArea?
    private(set) var tiles: [PreviewTile] = []

    init(entries: [WindowPreview.Entry], app: NSRunningApplication, vertical: Bool, needsPermission: Bool,
         onPick: @escaping (WindowPreview.Entry) -> Void, onAllow: @escaping () -> Void) {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        let stack = NSStackView()
        stack.orientation = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .leading : .top
        stack.spacing = 6
        let icon = app.icon ?? NSWorkspace.shared.icon(for: .application)
        for entry in entries {
            let tile = PreviewTile(entry: entry, appIcon: icon) { onPick(entry) }
            tile.contextMenu = { [weak tile] in
                var items = entry.window.flatMap { WindowToDesktop.menuItem(app: app, window: $0) }.map { [$0] } ?? []
                if let tile { items += (items.isEmpty ? [] : [.separator()]) + WindowShare.menuItems(for: tile, title: entry.title) }
                return items
            }
            if !entry.minimized, let w = entry.window, let wid = WindowToDesktop.windowID(of: w) {
                tile.dragPayload = WindowDrag.token(pid: app.processIdentifier, windowID: wid)
            }
            tiles.append(tile)
            stack.addArrangedSubview(tile)
        }

        let column = NSStackView()
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        if !entries.isEmpty { column.addArrangedSubview(stack) }
        if needsPermission {
            let note = NSTextField(wrappingLabelWithString: "Window thumbnails need Screen Recording permission.")
            note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            note.textColor = .secondaryLabelColor
            note.preferredMaxLayoutWidth = 240
            let allow = NSButton(title: "Turn On Previews…", target: nil, action: nil)
            allow.bezelStyle = .rounded
            allow.controlSize = .small
            let handler = ClosureTarget(onAllow)
            allow.target = handler
            allow.action = #selector(ClosureTarget.fire)
            objc_setAssociatedObject(allow, &ClosureTarget.key, handler, .OBJC_ASSOCIATION_RETAIN)
            column.addArrangedSubview(note)
            column.addArrangedSubview(allow)
        }
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(app.localizedName ?? "App") windows")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { WindowPreview.shared.pointerInPanel = true }
    override func mouseExited(with event: NSEvent) {
        WindowPreview.shared.pointerInPanel = false
        WindowPreview.shared.scheduleHide()
    }
}

/// One window: its thumbnail (or the app icon when minimized or not capturable) over its title.
final class PreviewTile: NSView {
    static let maxThumb = NSSize(width: 220, height: 132)
    private let onPick: () -> Void
    private var tracking: NSTrackingArea?
    private let highlight = CALayer()
    private let imageView = NSImageView()
    private var thumbSize = NSSize.zero
    /// Set only for tiles showing a real thumbnail; those are the ones a live refresh updates.
    let windowID: CGWindowID?
    /// Built on right-click so opening the preview stays cheap.
    var contextMenu: (() -> [NSMenuItem])?
    /// WindowDrag token (pid + window id); nil for windows that can't be moved (minimized).
    var dragPayload: String?
    var dragOrigin: NSPoint?
    /// The picture shown now, for Diagnostics' memory count.
    private(set) var thumbnailImage: CGImage?

    init(entry: WindowPreview.Entry, appIcon: NSImage, onPick: @escaping () -> Void) {
        self.onPick = onPick
        windowID = entry.image == nil ? nil : entry.windowID
        super.init(frame: .zero)
        wantsLayer = true
        highlight.cornerRadius = 9
        highlight.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        highlight.opacity = 0
        layer?.addSublayer(highlight)

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        if let cg = entry.image {
            thumbnailImage = cg
            let aspect = CGFloat(cg.width) / max(CGFloat(cg.height), 1)
            let h = Self.maxThumb.height
            thumbSize = NSSize(width: min(max(h * aspect, 96), Self.maxThumb.width), height: h)
            imageView.image = NSImage(cgImage: cg, size: thumbSize)
        } else {
            thumbSize = NSSize(width: 132, height: Self.maxThumb.height)
            imageView.image = appIcon
            imageView.imageScaling = .scaleProportionallyDown
            imageView.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        }

        let label = NSTextField(labelWithString: entry.minimized ? "\(entry.title) — Minimized" : entry.title)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1

        let stack = NSStackView(views: [imageView, label])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: thumbSize.width),
            imageView.heightAnchor.constraint(equalToConstant: thumbSize.height),
            label.widthAnchor.constraint(equalTo: imageView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(entry.minimized ? "\(entry.title), minimized" : entry.title)
        toolTip = entry.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Swaps in a fresh capture at the tile's existing size, so the layout never moves.
    func setThumbnail(_ cg: CGImage) {
        thumbnailImage = cg
        imageView.image = NSImage(cgImage: cg, size: thumbSize)
    }

    override func layout() {
        super.layout()
        highlight.frame = bounds
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { highlight.opacity = 1 }
    override func mouseExited(with event: NSEvent) { highlight.opacity = 0 }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPick() }
    }
    override func accessibilityPerformPress() -> Bool { onPick(); return true }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let items = contextMenu?(), !items.isEmpty else { return nil }
        let menu = NSMenu()
        items.forEach(menu.addItem)
        return menu
    }
}

/// Lets an NSButton call a Swift closure.
final class ClosureTarget: NSObject {
    static var key = 0
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}
