import AppKit

/// The tray's blurred, rounded content: a header with Clear, and the shelf as a vertical list.
/// Files dropped here are parked on the shelf (links, never copies).
final class EdgeTrayView: NSVisualEffectView {
    var onPointerChange: (() -> Void)?
    var shelfDirectory = DockWidgets.shelfDirectory
    private(set) var itemCount = 0
    private let list = NSStackView()
    private let empty = NSTextField(labelWithString: "Drop files here to park them")
    private let clear = FirstClickButton(title: "Clear", target: nil, action: nil)
    private var shelfObserver: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        maskImage = Self.roundedMask(radius: 14)
        registerForDraggedTypes([.fileURL])

        let title = NSTextField(labelWithString: "File Tray")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.setAccessibilityElement(false)   // the list itself is labelled "File tray"
        clear.bezelStyle = .inline
        clear.target = self
        clear.action = #selector(clearAll)
        clear.setAccessibilityLabel("Clear file tray")
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center

        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 2
        list.setAccessibilityElement(true)
        list.setAccessibilityRole(.list)
        list.setAccessibilityLabel("File tray")
        let document = FlippedView()
        document.addSubview(list)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document

        for v in [title, clear, scroll, empty, list, document] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        [title, clear, scroll, empty].forEach(addSubview)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            clear.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            clear.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            list.topAnchor.constraint(equalTo: document.topAnchor),
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        shelfObserver = DockWidgets.observe(.shelf) { [weak self] in self?.reload() }
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { shelfObserver.map(NotificationCenter.default.removeObserver) }

    func reload() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let items = DockWidgets.shelfItems(in: shelfDirectory)
        for item in items {
            let row = TrayItemView(link: item.link, original: item.original)
            row.onRemove = { [weak self] in self?.remove(item.link, discardKept: true) }
            // Un-park, like the Shelf widget; the receiver may still read the kept copy, so Clear disposes of it.
            row.onDraggedOut = { [weak self] in self?.remove(item.link, discardKept: false) }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        itemCount = items.count
        empty.isHidden = !items.isEmpty
        clear.isEnabled = !items.isEmpty
        // The tray never becomes key, so the inline style's inactive grey would read as disabled.
        clear.attributedTitle = NSAttributedString(string: "Clear", attributes: [
            .foregroundColor: items.isEmpty ? NSColor.tertiaryLabelColor : NSColor.labelColor,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)])
    }

    private func remove(_ link: URL, discardKept: Bool) {
        DockWidgets.unpark(link, in: shelfDirectory, discardKept: discardKept)
        reload()
        onPointerChange?()
    }

    @objc private func clearAll() { DockWidgets.clearShelf(in: shelfDirectory) }

    // MARK: Drop

    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        guard !(info.draggingSource is TrayItemView) else { return [] }   // our own rows, dragged out
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(sender).isEmpty else { return [] }
        return sender.draggingSourceOperationMask.contains(.link) ? .link : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return false }
        DockWidgets.addToShelf(urls, in: shelfDirectory)   // posts the shelf change, which reloads
        return true
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onPointerChange?() }
    override func mouseExited(with event: NSEvent) { onPointerChange?() }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// One parked file: icon and name. Drag it out to use the file, double-click to open it.
/// The tray and notch panels never activate Dockman, so their controls must act on the first click.
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class TrayItemView: NSView, NSDraggingSource {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // drag a row out without a wake-up click
    let link: URL
    let original: URL
    var onRemove: (() -> Void)?
    var onDraggedOut: (() -> Void)?
    private let icon = NSImageView()

    init(link: URL, original: URL) {
        self.link = link
        self.original = original
        super.init(frame: .zero)
        let name = link.lastPathComponent
        icon.image = NSWorkspace.shared.icon(forFile: original.path)
        let label = NSTextField(labelWithString: name)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let remove = FirstClickButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil) ?? NSImage(),
                              target: self, action: #selector(removeTapped))
        remove.isBordered = false
        remove.contentTintColor = .tertiaryLabelColor
        remove.setAccessibilityLabel("Remove \(name)")
        for v in [icon, label, remove] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26), icon.heightAnchor.constraint(equalToConstant: 26),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 6),
            remove.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            remove.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
        toolTip = original.path
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func removeTapped() { onRemove?() }
    private func open() { NSWorkspace.shared.open(original) }
    override func accessibilityPerformPress() -> Bool { open(); return true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { open(); return }
        guard let window, let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]),
              next.type == .leftMouseDragged else { return }
        // Carry the original's URL, plus the link's path so Dockman's own Trash removes just the link.
        let pbItem = NSPasteboardItem()
        pbItem.setString(original.absoluteString, forType: .fileURL)
        pbItem.setString(link.path, forType: FolderStackView.shelfLinkType)
        let item = NSDraggingItem(pasteboardWriter: pbItem)
        item.setDraggingFrame(icon.frame, contents: icon.image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Never .delete outside Dockman: the macOS Trash would take the original.
        context == .withinApplication ? [.copy, .link, .delete] : [.copy, .link]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onDraggedOut?() }
    }
}
