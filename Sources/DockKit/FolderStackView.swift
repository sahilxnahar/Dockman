import AppKit
import ConfigKit

/// Popover contents for a folder stack (or any list of files): a grid of entries;
/// clicking one opens it, dragging one out drops the real file elsewhere (docs/04 §4.2).
public final class FolderStackView: NSView {
    public var onOpen: ((URL) -> Void)?
    /// An entry was dragged out and dropped somewhere (the shelf uses this to un-park it).
    public var onDraggedOut: ((URL) -> Void)?
    /// Shelf mode: entries are links to files parked elsewhere. Drags offer only copy and
    /// link, and the Trash removes the link, so the original never moves or gets deleted.
    public var protectsOriginals = false
    /// What an entry may do when dropped elsewhere (nil = the usual set). App folders
    /// allow only copy/link, so a stray drop can never move or trash the app itself.
    public var dragOperations: NSDragOperation?
    /// Pasteboard type carrying a shelf link's own path, so the Trash can remove just the link.
    public static let shelfLinkType = NSPasteboard.PasteboardType("xyz.waqas.dockman.shelf-link")
    private let emptyText: String
    private let fan: Fan

    public convenience init(path: String, style: FolderStyle, emptyText: String = "Empty folder",
                            edge: Appearance.Edge = .bottom) {
        self.init(urls: FolderContents.entries(at: path, limit: 60, sort: style.sort), style: style,
                  emptyText: emptyText, edge: edge)
    }

    public init(urls: [URL], style: FolderStyle, emptyText: String = "Empty folder", edge: Appearance.Edge = .bottom) {
        self.emptyText = emptyText
        self.fan = Self.fan(for: edge)
        super.init(frame: .zero)
        build(entries: urls, style: style)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// What "Automatic" opens as: a fan when it is short enough, like the macOS Dock.
    static func resolvedView(_ view: FolderStyle.View, count: Int) -> FolderStyle.View {
        view == .automatic ? (count <= fanLimit ? .fan : .grid) : view
    }
    static let fanLimit = 12
    static let fanCurve: CGFloat = 56

    /// How a fan sits for the Dock's edge. On a bottom Dock it is the macOS Dock's: first entry at the
    /// bottom, rows bowing right as they rise, name then icon. Other edges mirror it so the first entry
    /// starts at the Dock and the icons face the Dock.
    struct Fan: Equatable {
        /// First entry in the top row (a top Dock) instead of the bottom row.
        var firstAtTop = false
        /// Rows bow left (a right Dock, so they bow away from the screen edge).
        var curvesLeft = false
        /// Icon after the name (towards the right); a left Dock puts it first, next to the Dock.
        var iconTrailing = true
    }

    static func fan(for edge: Appearance.Edge) -> Fan {
        switch edge {
        case .bottom: return Fan()
        case .top: return Fan(firstAtTop: true)
        case .left: return Fan(iconTrailing: false)
        case .right: return Fan(curvesLeft: true)
        }
    }

    /// How far each fan row is pushed sideways, top row first: the row holding the first entry is
    /// flush and rows bow out more the further they get from it.
    static func fanOffsets(count: Int, flushAtTop: Bool = false) -> [CGFloat] {
        guard count > 1 else { return Array(repeating: 0, count: count) }
        let offsets = (0..<count).map { row -> CGFloat in
            let distance = CGFloat(count - 1 - row) / CGFloat(count - 1)
            return (fanCurve * distance * distance).rounded()
        }
        return flushAtTop ? offsets.reversed() : offsets
    }

    private func build(entries: [URL], style: FolderStyle) {
        let view = Self.resolvedView(style.view, count: entries.count)
        // A fan starts at the Dock: its first entry sits in the row nearest it.
        let fanned = Array(entries.prefix(Self.fanLimit))
        let entries = view == .fan ? (fan.firstAtTop ? fanned : fanned.reversed()) : entries
        let offsets = view == .fan ? Self.fanOffsets(count: entries.count, flushAtTop: fan.firstAtTop) : []
        let isColumn = view != .grid
        let cols = isColumn ? 1 : min(6, max(1, Int(Double(entries.count).squareRootRoundedUp())))
        let iconSize: CGFloat = view == .fan ? 36 : view == .list ? 24 : 44
        let cellW: CGFloat = isColumn ? 220 : 72
        let cellH: CGFloat = view == .fan ? 44 : view == .list ? 30 : 72
        let pad: CGFloat = 12

        let grid = NSGridView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 6
        grid.columnSpacing = 6

        var row: [NSView] = []
        func flushRow() {
            while row.count < cols { row.append(NSView()) }
            grid.addRow(with: row)
            row.removeAll()
        }
        if entries.isEmpty {
            let empty = NSTextField(labelWithString: emptyText)
            empty.textColor = .secondaryLabelColor
            grid.addRow(with: [empty])
        } else {
            for (i, url) in entries.enumerated() {
                let entry = makeEntry(url: url, iconSize: iconSize, w: cellW, h: cellH, list: isColumn, fan: view == .fan)
                row.append(view == .fan ? indented(entry, by: offsets[i], w: cellW, h: cellH) : entry)
                if row.count == cols { flushRow() }
            }
            if !row.isEmpty { flushRow() }
        }

        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
        ])
    }

    /// A fan row: the entry pushed right by `offset` inside a fixed-width slot, so rows line up into an arc.
    private func indented(_ entry: NSView, by offset: CGFloat, w: CGFloat, h: CGFloat) -> NSView {
        let slot = NSView()
        slot.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(entry)
        NSLayoutConstraint.activate([
            slot.widthAnchor.constraint(equalToConstant: w + Self.fanCurve),
            slot.heightAnchor.constraint(equalToConstant: h),
            fan.curvesLeft ? entry.trailingAnchor.constraint(equalTo: slot.trailingAnchor, constant: -offset)
                           : entry.leadingAnchor.constraint(equalTo: slot.leadingAnchor, constant: offset),
            entry.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
        ])
        return slot
    }

    private func makeEntry(url: URL, iconSize: CGFloat, w: CGFloat, h: CGFloat, list: Bool, fan: Bool = false) -> NSView {
        let button = StackEntryButton(title: url.lastPathComponent, target: self, action: #selector(open(_:)))
        button.onDraggedOut = { [weak self] in self?.onDraggedOut?(url) }
        button.protectsOriginal = { [weak self] in self?.protectsOriginals ?? false }
        button.allowedOperations = { [weak self] in self?.dragOperations }
        button.identifier = NSUserInterfaceItemIdentifier(url.path)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: iconSize, height: iconSize)
        button.image = icon
        // A fan reads like the macOS Dock's: name, then the icon on the Dock's side.
        button.imagePosition = fan ? (self.fan.iconTrailing ? .imageTrailing : .imageLeading)
                                   : list ? .imageLeading : .imageAbove
        if fan { button.alignment = self.fan.iconTrailing ? .right : .left }
        button.bezelStyle = .smallSquare
        button.isBordered = false
        button.lineBreakMode = .byTruncatingTail
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: w).isActive = true
        button.heightAnchor.constraint(equalToConstant: h).isActive = true
        return button
    }

    @objc private func open(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        onOpen?(URL(fileURLWithPath: path))
    }
}

/// A stack entry that opens on click and can be dragged out as the real file.
private final class StackEntryButton: NSButton, NSDraggingSource {
    var onDraggedOut: (() -> Void)?
    var protectsOriginal: () -> Bool = { false }
    var allowedOperations: () -> NSDragOperation? = { nil }

    override func mouseDown(with event: NSEvent) {
        guard let window, let path = identifier?.rawValue,
              let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) else { return }
        guard next.type == .leftMouseDragged else { sendAction(action, to: target); return }
        // Links (shelf entries) drag their original file; anywhere else a symlink drags as itself.
        let raw = URL(fileURLWithPath: path)
        let url = protectsOriginal() ? raw.resolvingSymlinksInPath() : raw
        let writer: NSPasteboardWriting
        if protectsOriginal() {
            let pbItem = NSPasteboardItem()
            pbItem.setString(url.absoluteString, forType: .fileURL)
            pbItem.setString(path, forType: FolderStackView.shelfLinkType)
            writer = pbItem
        } else {
            writer = url as NSURL
        }
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Inside Dockman too, so an entry can go straight onto the Dock or its Trash
        // (the Trash asks for .delete, which must be offered or AppKit refuses the drop).
        if let ops = allowedOperations() { return ops }
        // A shelf entry carries its original's URL; only Dockman's own Trash knows to remove just
        // the link, so .delete is never offered outside Dockman (the macOS Trash would take the original).
        if protectsOriginal() { return context == .withinApplication ? [.copy, .link, .delete] : [.copy, .link] }
        return [.copy, .move, .link, .generic, .delete]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onDraggedOut?() }
    }
}

private extension Double {
    func squareRootRoundedUp() -> Int { Int(self.squareRoot().rounded(.up)) }
}
