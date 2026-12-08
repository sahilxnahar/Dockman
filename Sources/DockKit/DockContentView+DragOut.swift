import AppKit

/// Dragging an item off the Dock removes it, the way the macOS Dock does: drop it anywhere
/// nothing takes it, far enough from the Dock, and it goes (the cursor shows the puff).
extension DockContentView: NSDraggingSource {
    /// How far past the Dock's window a drop must land to count as "off the Dock".
    static let dragOffMargin: CGFloat = 40

    /// True when a drop nothing accepted at `point` should remove the item.
    static func dropsOff(at point: NSPoint, dockFrame: NSRect, accepted: NSDragOperation, locked: Bool,
                         overDock: Bool = false) -> Bool {
        accepted.isEmpty && !locked && !overDock && !dockFrame.insetBy(dx: -dragOffMargin, dy: -dragOffMargin).contains(point)
    }

    /// A drop another Dock refused (duplicate, locked) is not "dragged off": the source keeps the item.
    /// Auto-hidden Docks stay ordered in at alpha 0 but ignore mouse events, so they don't count.
    static func isOverDock(_ point: NSPoint) -> Bool {
        NSApp.windows.contains { $0 is DockPanel && $0.isVisible && $0.isOnActiveSpace && !$0.ignoresMouseEvents && $0.frame.contains(point) }
    }

    public func draggingSession(_ session: NSDraggingSession,
                                sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // .delete: the Trash asks for it. .copy: another Dock takes a copy, never the original.
        [.move, .copy, .delete]
    }

    public func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard Self.activeDrag?.view === self, let frame = window?.frame else { return }
        let off = Self.dropsOff(at: screenPoint, dockFrame: frame, accepted: [], locked: locked,
                                overDock: Self.isOverDock(screenPoint))
        session.animatesToStartingPositionsOnCancelOrFail = !off
        (off ? NSCursor.disappearingItem : NSCursor.arrow).set()
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                                operation: NSDragOperation) {
        guard let drag = Self.activeDrag, drag.view === self else { return }
        Self.activeDrag = nil
        NSCursor.arrow.set()
        guard let frame = window?.frame,
              Self.dropsOff(at: screenPoint, dockFrame: frame, accepted: operation, locked: locked,
                            overDock: Self.isOverDock(screenPoint)) else { return }
        // A sync may have shifted the Dock mid-drag: remove what was dragged, not its neighbour.
        let index = items.indices.contains(drag.index) && (drag.item == nil || items[drag.index] == drag.item)
            ? drag.index : drag.item.flatMap { items.firstIndex(of: $0) }
        guard let index else { return }
        DockSound.play(.remove)
        onItemsChanged?(DockItemOps.removeAt(items, index))
    }
}
