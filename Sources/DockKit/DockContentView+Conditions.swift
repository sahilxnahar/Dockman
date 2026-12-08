import AppKit
import ConfigKit

/// "Show Only When": items that appear only while a condition holds (see `ConditionMonitor`).
extension DockContentView {
    /// Pure (unit-tested): whether `item` shows given its stored condition and those that hold.
    /// (`active` already fails open for "In a Meeting" without Calendar access.)
    static func isShown(_ item: DockItem, conditions: [String: ItemCondition], active: Set<ItemCondition>) -> Bool {
        guard let key = item.conditionKey, let condition = conditions[key] else { return true }
        return active.contains(condition)
    }

    /// Model indices that render. Hidden items keep their place in `items`, so the cells
    /// that do render carry their real model index (drag, drop and menus stay correct).
    static func visibleIndices(_ items: [DockItem], conditions: [String: ItemCondition], active: Set<ItemCondition>) -> [Int] {
        items.indices.filter { isShown(items[$0], conditions: conditions, active: active) }
    }

    /// Touches the monitor (and so starts it) only when this Dock has conditioned items.
    func hiddenByCondition(_ item: DockItem) -> Bool {
        !itemConditions.isEmpty && !Self.isShown(item, conditions: itemConditions, active: ConditionMonitor.shared.active)
    }

    func addConditionMenu(to menu: NSMenu, cell: DockItemCell) {
        guard let key = cell.item.conditionKey else { return }
        let current = itemConditions[key]
        let sub = NSMenu()
        let always = sub.addItem(withTitle: "Always", action: #selector(ctxSetCondition(_:)), keyEquivalent: "")
        always.state = current == nil ? .on : .off
        always.representedObject = [key]
        sub.addItem(.separator())
        for condition in ItemCondition.allCases {
            let item = sub.addItem(withTitle: condition.title, action: #selector(ctxSetCondition(_:)), keyEquivalent: "")
            item.representedObject = [key, condition.rawValue]
            item.state = current == condition ? .on : .off
            if condition == .inMeeting, !ConditionMonitor.calendarAuthorized {
                item.title = "In a Meeting (needs Calendar access: add the Next Event widget)"
                item.action = nil   // no action = disabled under autoenablesItems
            }
        }
        for item in sub.items { item.target = self }
        menu.addItem(withTitle: "Show Only When", action: nil, keyEquivalent: "").submenu = sub
    }

    /// Items hidden right now can't be right-clicked, so every item's menu lists them to bring back.
    func addHiddenItemsMenu(to menu: NSMenu) {
        let hidden = items.filter(hiddenByCondition)
        guard !hidden.isEmpty else { return }
        let sub = NSMenu()
        for item in hidden {
            guard let key = item.conditionKey else { continue }
            let name = item.label ?? item.path.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") } ?? key
            let entry = sub.addItem(withTitle: "\(name) — \(itemConditions[key]?.title ?? "")",
                                    action: #selector(ctxSetCondition(_:)), keyEquivalent: "")
            entry.representedObject = [key]   // no condition = Always
            entry.target = self
            entry.toolTip = "Show this item always"
        }
        menu.addItem(withTitle: "Hidden Items (\(hidden.count)) ▸ Show Always", action: nil, keyEquivalent: "").submenu = sub
    }

    @objc func ctxSetCondition(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], let key = pair.first else { return }
        onItemConditionChanged?(key, pair.dropFirst().first.flatMap(ItemCondition.init(rawValue:)))
    }
}
