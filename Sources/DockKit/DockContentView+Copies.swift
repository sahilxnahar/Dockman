import AppKit
import ConfigKit

/// "Add Another Copy…": pins an app a second time as a `.launchApp` action with its own arguments.
enum AppCopy {
    /// Splits like a shell without expansion: whitespace separates, '…' and "…" group, quotes are dropped.
    static func splitArguments(_ text: String) -> [String] {
        var args: [String] = [], current = "", quote: Character?, inArg = false
        for ch in text {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
                inArg = true
            } else if ch.isWhitespace {
                if inArg { args.append(current); current = ""; inArg = false }
            } else {
                current.append(ch)
                inArg = true
            }
        }
        if inArg { args.append(current) }
        return args
    }

    static func action(appPath: String, label: String, arguments: String) -> DockAction {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        let args = splitArguments(arguments)
        return DockAction(kind: .launchApp, value: appPath, label: String((name.isEmpty ? fallback : name).prefix(60)),
                          arguments: args.isEmpty ? nil : args)
    }

    /// The copy goes right after the app it was made from.
    static func inserting(_ action: DockAction, after index: Int, in items: [DockItem]) -> [DockItem] {
        DockItemOps.insert(items, [.action(action)], at: index + 1)
    }
}

extension DockContentView {
    func addCopyItem(to menu: NSMenu, cell: DockItemCell) {
        guard case .app = cell.item, cell.modelIndex != nil, !locked else { return }
        menu.addItem(withTitle: "Add Another Copy…", action: #selector(ctxAddCopy(_:)), keyEquivalent: "")
            .representedObject = cell
    }

    @objc func ctxAddCopy(_ sender: NSMenuItem) {
        guard let cell = sender.representedObject as? DockItemCell, let index = cell.modelIndex,
              case .app(let appPath, _) = cell.item else { return }
        let alert = NSAlert()
        alert.messageText = "Add Another Copy"
        alert.informativeText = "Pins this app again, opening with its own arguments.\n"
            + "Chrome profile: --profile-directory=\"Profile 1\"\nLeave arguments empty for a plain copy (e.g. Terminal)."
        let name = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        name.placeholderString = "Label"
        name.stringValue = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension + " 2"
        let args = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        args.placeholderString = "Arguments (optional)"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        box.addSubview(name)
        box.addSubview(args)
        alert.accessoryView = box
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let copy = AppCopy.action(appPath: appPath, label: name.stringValue, arguments: args.stringValue)
        TrustedLaunches.add(copy)   // made here, so clicking it never asks
        onItemsChanged?(AppCopy.inserting(copy, after: index, in: items))
    }
}
