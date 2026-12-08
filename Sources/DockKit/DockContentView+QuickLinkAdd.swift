import AppKit
import ConfigKit

/// "Add Quicklink After…": a link with a blank, e.g. https://github.com/search?q={query}.
extension DockContentView {
    func addCreateItems(to menu: NSMenu, cell: DockItemCell) {
        addCopyItem(to: menu, cell: cell)
        if let app = Self.runningApp(for: cell.item), let item = WindowToDesktop.menuItem(app: app) { menu.addItem(item) }
        guard cell.modelIndex != nil, !locked else { return }
        addConditionMenu(to: menu, cell: cell)
        addHiddenItemsMenu(to: menu)
        menu.addItem(withTitle: "Add Quicklink After…", action: #selector(ctxAddQuickLink(_:)), keyEquivalent: "")
            .representedObject = cell
    }

    /// nil when `template` can't become a web link with a blank in it.
    static func quickLink(label: String, template: String) -> DockAction? {
        let t = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("{query}"), let probe = QuickLink.fill(t, query: "test"),
              ["http", "https"].contains(probe.scheme?.lowercased() ?? "") else { return nil }
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return DockAction(kind: .openURL, value: t, label: String((name.isEmpty ? probe.host ?? "Search" : name).prefix(60)),
                          symbol: "magnifyingglass")
    }

    @objc func ctxAddQuickLink(_ sender: NSMenuItem) {
        guard let cell = sender.representedObject as? DockItemCell, let index = cell.modelIndex else { return }
        let alert = NSAlert()
        alert.messageText = "Add Quicklink"
        alert.informativeText = "Clicking it asks for text and opens the link with {query} replaced.\n"
            + "Example: https://github.com/search?q={query}"
        let name = NSTextField(frame: NSRect(x: 0, y: 30, width: 300, height: 24))
        name.placeholderString = "Label, e.g. Search GitHub"
        let link = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        link.placeholderString = "https://…{query}…"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 54))
        box.addSubview(name)
        box.addSubview(link)
        alert.accessoryView = box
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let action = Self.quickLink(label: name.stringValue, template: link.stringValue) else {
            NSSound.beep()
            let bad = NSAlert()
            bad.messageText = "That link can't be a Quicklink"
            bad.informativeText = "Use a web link (http or https) with {query} where the text goes."
            bad.runModal()
            return
        }
        // The Dock may have changed while the dialog was up: insert after the same item.
        let at = items.firstIndex(of: cell.item) ?? index
        onItemsChanged?(DockItemOps.insert(items, [.action(action)], at: at + 1))
    }
}
