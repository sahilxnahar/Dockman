import AppKit

/// A Launchpad-style grid of installed apps (macOS 26 dropped Launchpad). Full-screen blurred
/// panel on the display under the pointer; type to filter, arrows to move, Return to open.
/// Key-capable but non-activating, the same approach as SearchPanel.
public final class LaunchGrid: NSObject, NSSearchFieldDelegate {
    public static let shared = LaunchGrid()

    private typealias Model = LaunchGridModel
    private let cellSize = CGSize(width: 132, height: 128)
    private let iconSide: CGFloat = 80

    private let panel: NSPanel
    private let backdrop = Backdrop()
    private let field = NSSearchField()
    private let pageHost = NSView()
    private let dots = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "No Results")
    private var pageView: NSView?
    private var cells: [Int: NSButton] = [:]       // filtered index → cell on the current page

    private var apps: [Model.App] = []             // cached; refreshed in the background on each open
    private var filtered: [Model.App] = []
    private var layout = Model.Layout(columns: 7, rows: 5)
    private var page = 0
    private var selected: Int?
    private var running = Set<String>()
    private var icons: [String: NSImage] = [:]
    private var resignToken: NSObjectProtocol?

    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    /// Blurred background: a click on empty space closes, scrolls and swipes change page.
    private final class Backdrop: NSVisualEffectView {
        var onClick: () -> Void = {}
        var onPage: (Int) -> Void = { _ in }
        private var accumulated: CGFloat = 0
        private var fired = false
        private var lastWheel: TimeInterval = 0

        override func mouseDown(with event: NSEvent) { onClick() }

        override func scrollWheel(with e: NSEvent) {
            let dominant = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            if e.hasPreciseScrollingDeltas {
                guard !e.phase.isEmpty else { return }          // ignore momentum after the swipe
                if e.phase == .began { accumulated = 0; fired = false }
                accumulated += dominant
                if !fired, abs(accumulated) > 60 { fired = true; onPage(accumulated < 0 ? 1 : -1) }
            } else if dominant != 0, e.timestamp - lastWheel > 0.25 {
                lastWheel = e.timestamp
                onPage(dominant < 0 ? 1 : -1)
            }
        }
    }

    private override init() {
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.setAccessibilityLabel("Applications")

        backdrop.material = .fullScreenUI
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.onClick = { [weak self] in self?.close() }
        backdrop.onPage = { [weak self] delta in self?.turn(by: delta) }

        field.placeholderString = "Search"
        field.font = .systemFont(ofSize: 15)
        field.focusRingType = .none
        field.delegate = self
        field.setAccessibilityLabel("Search applications")
        dots.orientation = .horizontal
        dots.spacing = 10
        emptyLabel.font = .systemFont(ofSize: 22, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        pageHost.wantsLayer = true
        [field, pageHost, dots, emptyLabel].forEach(backdrop.addSubview)
        panel.contentView = backdrop
    }

    public var isVisible: Bool { panel.isVisible }

    public func toggle() { panel.isVisible ? close() : show() }

    public func show() {
        guard !panel.isVisible else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let frame = screen?.frame else { return }
        panel.setFrame(frame, display: false)
        layoutChrome(in: NSRect(origin: .zero, size: frame.size))
        running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })
        field.stringValue = ""
        refilter()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
            zoomIn()
        }
        resignToken = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in self?.close() }
        refreshApps()
    }

    public func close() {
        if let resignToken { NotificationCenter.default.removeObserver(resignToken) }
        resignToken = nil
        panel.orderOut(nil)
    }

    // MARK: Data

    /// Read the app list in the background now, so the first open isn't empty.
    public func warmUp() { if apps.isEmpty { refreshApps() } }

    private func refreshApps() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fresh = Model.discover()
            DispatchQueue.main.async {
                guard let self, fresh != self.apps else { return }
                self.apps = fresh
                if self.panel.isVisible { self.refilter(keepPage: true) }
            }
        }
    }

    private func refilter(keepPage: Bool = false) {
        filtered = Model.filter(apps, query: field.stringValue)
        let hasQuery = !field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        selected = hasQuery && !filtered.isEmpty ? 0 : nil
        page = keepPage ? min(page, layout.pageCount(filtered.count) - 1) : 0
        renderPage(slide: 0)
    }

    private func icon(for url: URL) -> NSImage {
        if let cached = icons[url.path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: iconSide, height: iconSide)
        icons[url.path] = image
        return image
    }

    // MARK: Layout & rendering

    private func layoutChrome(in bounds: NSRect) {
        field.frame = NSRect(x: bounds.midX - 140, y: bounds.maxY - 90, width: 280, height: 28)
        dots.frame = NSRect(x: 0, y: 36, width: bounds.width, height: 16)
        pageHost.frame = NSRect(x: 60, y: 70, width: bounds.width - 120, height: bounds.height - 190)
        emptyLabel.frame = NSRect(x: 0, y: bounds.midY - 15, width: bounds.width, height: 30)
        layout = Model.Layout(area: pageHost.bounds.size, cell: cellSize)
    }

    /// Builds the current page; `slide` −1/+1 animates it in from the left/right.
    private func renderPage(slide: Int) {
        let view = NSView(frame: pageHost.bounds)
        cells = [:]
        let range = layout.range(page: page, count: filtered.count)
        let gridWidth = CGFloat(layout.columns) * cellSize.width
        let gridHeight = CGFloat(layout.rows) * cellSize.height
        let originX = (view.bounds.width - gridWidth) / 2
        let topY = view.bounds.midY + gridHeight / 2
        for index in range {
            let slot = index - range.lowerBound
            let frame = NSRect(x: originX + CGFloat(slot % layout.columns) * cellSize.width,
                               y: topY - CGFloat(slot / layout.columns + 1) * cellSize.height,
                               width: cellSize.width, height: cellSize.height)
            let cell = makeCell(filtered[index], index: index, frame: frame)
            view.addSubview(cell)
            cells[index] = cell
        }
        emptyLabel.isHidden = !filtered.isEmpty
        renderDots()
        updateSelection()

        let old = pageView
        pageView = view
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard slide != 0, let old, !reduceMotion else {
            old?.removeFromSuperview()
            pageHost.addSubview(view)
            return
        }
        let width = pageHost.bounds.width
        view.setFrameOrigin(NSPoint(x: CGFloat(slide) * width, y: 0))
        pageHost.addSubview(view)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            old.animator().setFrameOrigin(NSPoint(x: -CGFloat(slide) * width, y: 0))
            view.animator().setFrameOrigin(.zero)
        }, completionHandler: { old.removeFromSuperview() })
    }

    private func makeCell(_ app: Model.App, index: Int, frame: NSRect) -> NSButton {
        let cell = NSButton(frame: frame.insetBy(dx: 6, dy: 4))
        cell.image = icon(for: app.url)
        cell.imagePosition = .imageAbove
        cell.isBordered = false
        cell.attributedTitle = NSAttributedString(string: app.name, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor,
            .paragraphStyle: { let p = NSMutableParagraphStyle(); p.alignment = .center
                               p.lineBreakMode = .byTruncatingTail; return p }(),
        ])
        cell.lineBreakMode = .byTruncatingTail
        cell.tag = index
        cell.target = self
        cell.action = #selector(pick(_:))
        cell.wantsLayer = true
        cell.layer?.cornerRadius = 14
        cell.setAccessibilityLabel(app.name)
        if running.contains(app.url.resolvingSymlinksInPath().path) {
            let dot = NSView(frame: NSRect(x: cell.bounds.midX - 2.5, y: 1, width: 5, height: 5))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 2.5
            dot.layer?.backgroundColor = NSColor.labelColor.cgColor
            dot.setAccessibilityElement(false)
            cell.addSubview(dot)
            cell.setAccessibilityHelp("Running")
        }
        return cell
    }

    private func renderDots() {
        dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let pages = layout.pageCount(filtered.count)
        dots.isHidden = pages < 2
        guard pages > 1 else { return }
        let views: [NSView] = (0..<pages).map { i in
            let dot = NSButton(image: NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil) ?? NSImage(),
                               target: self, action: #selector(pickPage(_:)))
            dot.isBordered = false
            dot.symbolConfiguration = .init(pointSize: 8, weight: .regular)
            dot.contentTintColor = i == page ? .labelColor : .tertiaryLabelColor
            dot.tag = i
            dot.setAccessibilityLabel("Page \(i + 1) of \(pages)")
            return dot
        }
        dots.setViews(views, in: .center)
    }

    private func updateSelection() {
        for (index, cell) in cells {
            cell.layer?.backgroundColor = index == selected
                ? NSColor.labelColor.withAlphaComponent(0.15).cgColor : nil
        }
    }

    private func zoomIn() {
        guard let layer = pageHost.layer else { return }
        let b = pageHost.bounds
        var from = CATransform3DMakeTranslation(b.midX, b.midY, 0)       // scale about the centre
        from = CATransform3DScale(from, 1.06, 1.06, 1)
        from = CATransform3DTranslate(from, -b.midX, -b.midY, 0)
        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = from
        anim.toValue = CATransform3DIdentity
        anim.duration = 0.18
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(anim, forKey: "zoomIn")
    }

    // MARK: Actions

    private func turn(by delta: Int) {
        let target = page + delta
        guard (0..<layout.pageCount(filtered.count)).contains(target) else { return }
        page = target
        if let s = selected, layout.page(of: s) != page { selected = layout.range(page: page, count: filtered.count).first }
        renderPage(slide: delta)
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: "Page \(page + 1) of \(layout.pageCount(filtered.count))",
            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func moveSelection(_ direction: Model.Direction) {
        guard !filtered.isEmpty else { return }
        guard let current = selected else {
            selected = layout.range(page: page, count: filtered.count).first
            updateSelection()
            return
        }
        let next = Model.move(current, direction, count: filtered.count, layout: layout)
        selected = next
        let newPage = layout.page(of: next)
        if newPage != page { let delta = newPage - page; page = newPage; renderPage(slide: delta) } else { updateSelection() }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: filtered[next].name, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    @objc private func pick(_ sender: NSButton) { launch(sender.tag) }
    @objc private func pickPage(_ sender: NSButton) { turn(by: sender.tag - page) }

    private func launch(_ index: Int?) {
        guard let index, filtered.indices.contains(index) else { NSSound.beep(); return }
        close()
        NSWorkspace.shared.open(filtered[index].url)
    }

    // MARK: Field delegate

    public func controlTextDidChange(_ obj: Notification) { refilter() }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveLeft(_:)): moveSelection(.left)
        case #selector(NSResponder.moveRight(_:)): moveSelection(.right)
        case #selector(NSResponder.moveUp(_:)): moveSelection(.up)
        case #selector(NSResponder.moveDown(_:)): moveSelection(.down)
        case #selector(NSResponder.insertNewline(_:)): launch(selected)
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
}
