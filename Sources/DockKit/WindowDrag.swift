import AppKit
import SpacesKit

/// Drag a window preview tile onto the Desktops widget to move that window to the desktop
/// under the drop point. The tile's width is split into one segment per ordinary desktop of
/// the Dock's display; the move itself is WindowToDesktop's title-bar carry.
enum WindowDrag {
    /// Private pasteboard type: "pid:windowID" of the dragged window.
    static let type = NSPasteboard.PasteboardType("xyz.waqas.dockman.window")

    static func token(pid: pid_t, windowID: CGWindowID) -> String { "\(pid):\(windowID)" }

    static func parse(_ s: String) -> (pid: pid_t, windowID: CGWindowID)? {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let pid = pid_t(parts[0]), pid > 0,
              let wid = CGWindowID(parts[1]), wid != 0 else { return nil }
        return (pid, wid)
    }

    /// Which of `count` equal side-by-side segments `x` falls in (0-based), nil when outside.
    static func segment(x: CGFloat, width: CGFloat, count: Int) -> Int? {
        guard count > 0, width > 0, x >= 0, x <= width else { return nil }
        return min(Int(x / width * CGFloat(count)), count - 1)
    }
}

// MARK: Drop side (the Dock)

@MainActor
extension DockContentView {
    private static let spacesService = SkyLightSpacesService()
    private static let overlayName = "dockman.windowDrop"

    /// nil when the drag isn't a window tile, so the other drop handling runs.
    func windowDropOperation(_ sender: NSDraggingInfo) -> NSDragOperation? {
        guard sender.draggingPasteboard.types?.contains(WindowDrag.type) == true else { return nil }
        guard sender.draggingSource != nil else { return [] }   // only Dockman's own preview tiles, never another app's drag
        let hit = windowDropTarget(sender)
        for case let cell as DockItemCell in allCells where cell.item == .widget(.desktops) {
            Self.showSegments(on: cell, count: hit?.cell === cell ? hit!.spaces.count : 0, hovered: hit?.index)
        }
        return hit == nil ? [] : .move
    }

    /// nil when the drag isn't a window tile.
    func performWindowDrop(_ sender: NSDraggingInfo) -> Bool? {
        guard sender.draggingPasteboard.types?.contains(WindowDrag.type) == true else { return nil }
        guard sender.draggingSource != nil else { return false }   // only Dockman's own preview tiles, never another app's drag
        let hit = windowDropTarget(sender)
        clearWindowDrop()
        guard let hit, let s = sender.draggingPasteboard.string(forType: WindowDrag.type),
              let (pid, wid) = WindowDrag.parse(s), let app = NSRunningApplication(processIdentifier: pid),
              let window = AppControl.windows(of: app).first(where: { WindowToDesktop.windowID(of: $0.element) == wid })?.element
        else { return false }
        let space = hit.spaces[hit.index]
        // After the drag session has ended, so the carry's synthetic press isn't part of it.
        DispatchQueue.main.async { WindowToDesktop.move(window: window, app: app, toSpace: space) }
        return true
    }

    func clearWindowDrop() {
        for case let cell as DockItemCell in allCells where cell.item == .widget(.desktops) {
            Self.showSegments(on: cell, count: 0, hovered: nil)
        }
    }

    /// The Desktops widget under the pointer, its display's ordinary desktops and the segment hovered.
    private func windowDropTarget(_ sender: NSDraggingInfo) -> (cell: DockItemCell, spaces: [UInt64], index: Int)? {
        let point = convert(sender.draggingLocation, from: nil)
        guard let cell = allCells.lazy.compactMap({ $0 as? DockItemCell }).first(where: {
            $0.item == .widget(.desktops) && $0.convert($0.bounds, to: self).contains(point)
        }) else { return nil }
        let uuid = (window?.screen ?? NSScreen.main).flatMap(DockController.uuid(for:))
        guard let display = DesktopSwitcher.display(in: Self.spacesService.managedDisplaySpaces(), uuid: uuid) else { return nil }
        let spaces = DesktopSwitcher.rows(display, tallies: [:]).filter { $0.desktopNumber != nil }.map(\.spaceID)
        let local = cell.convert(point, from: self)
        guard let index = WindowDrag.segment(x: local.x, width: cell.bounds.width, count: spaces.count) else { return nil }
        return (cell, spaces, index)
    }

    /// Draws `count` numbered columns over the tile with `hovered` filled; count 0 removes them.
    private static func showSegments(on cell: DockItemCell, count: Int, hovered: Int?) {
        cell.layer?.sublayers?.first(where: { $0.name == overlayName })?.removeFromSuperlayer()
        guard count > 0, let host = cell.layer else { return }
        let overlay = CALayer()
        overlay.name = overlayName
        overlay.frame = cell.bounds
        overlay.cornerRadius = 8
        overlay.masksToBounds = true
        overlay.borderWidth = 1
        overlay.borderColor = NSColor.controlAccentColor.cgColor
        let w = cell.bounds.width / CGFloat(count)
        let scale = cell.window?.backingScaleFactor ?? 2
        for i in 0..<count {
            let column = CATextLayer()
            column.frame = CGRect(x: CGFloat(i) * w, y: 0, width: w, height: cell.bounds.height)
            column.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(i == hovered ? 0.55 : 0.12).cgColor
            column.borderWidth = 0.5
            column.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.4).cgColor
            column.string = "\(i + 1)"
            column.fontSize = min(14, max(8, w * 0.6))
            column.alignmentMode = .center
            column.foregroundColor = NSColor.labelColor.cgColor
            column.contentsScale = scale
            overlay.addSublayer(column)
        }
        host.addSublayer(overlay)
    }
}

// MARK: Drag side (the preview tile)

extension PreviewTile: NSDraggingSource {
    override func mouseDown(with event: NSEvent) { dragOrigin = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin, let payload = dragPayload,
              hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) > 4 else { return }
        dragOrigin = nil
        let item = NSPasteboardItem()
        item.setString(payload, forType: WindowDrag.type)
        let dragItem = NSDraggingItem(pasteboardWriter: item)
        let image = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            image.addRepresentation(rep)
        }
        dragItem.setDraggingFrame(bounds, contents: image)
        WindowPreview.shared.draggingTile = true
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        WindowPreview.shared.draggingTile = false
        WindowPreview.shared.pointerInPanel = false
        WindowPreview.shared.scheduleHide()
    }
}
