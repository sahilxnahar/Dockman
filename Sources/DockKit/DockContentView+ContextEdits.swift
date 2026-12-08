import AppKit
import ConfigKit

/// Context-menu edits that act on one item. The menu can stay open while a sync reshapes the Dock,
/// so each re-finds its item instead of trusting the index saved when the menu opened.
extension DockContentView {
    /// The item's current index: `index` if it still holds the item, else wherever it moved to if that is unambiguous.
    func liveIndex(of item: DockItem, was index: Int?) -> Int? {
        if let i = index, items.indices.contains(i), items[i] == item { return i }
        let hits = items.indices.filter { items[$0] == item }
        return hits.count == 1 ? hits[0] : nil   // repeated separators/spacers: can't tell which was clicked
    }

    @objc func ctxRemove(_ sender: NSMenuItem) {
        guard let cell = sender.representedObject as? DockItemCell,
              let index = liveIndex(of: cell.item, was: cell.modelIndex) else { return }
        DockSound.play(.remove)
        onItemsChanged?(DockItemOps.removeAt(items, index))
    }
    @objc func ctxAddSeparator(_ sender: NSMenuItem) {
        guard let cell = sender.representedObject as? DockItemCell,
              let index = liveIndex(of: cell.item, was: cell.modelIndex) else { return }
        onItemsChanged?(DockItemOps.insert(items, [.separator], at: index + 1))
    }
    @objc func ctxAddSpacer(_ sender: NSMenuItem) {
        guard let cell = sender.representedObject as? DockItemCell,
              let index = liveIndex(of: cell.item, was: cell.modelIndex) else { return }
        onItemsChanged?(DockItemOps.insert(items, [.spacer(points: 24)], at: index + 1))
    }
    @objc func ctxRemoveGap(_ sender: NSMenuItem) {
        guard let cell = sender.representedObject as? DockGapCell,
              let index = liveIndex(of: cell.item, was: cell.modelIndex) else { return }
        onItemsChanged?(DockItemOps.removeAt(items, index))
    }
}
