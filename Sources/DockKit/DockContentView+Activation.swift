import AppKit
import ConfigKit

// Clicking items: apps (per-app click actions), folders, widgets and their popovers.
extension DockContentView {
    // MARK: Activation

    func activate(item: DockItem, from cell: DockItemCell) {
        cell.playPress()
        if let window = minimizedByCell[ObjectIdentifier(cell)] {
            MacDockExtras.restore(window)
            return
        }
        switch item {
        case .folder(let path, _, let style):
            showFolderPopover(path: path, style: style, from: cell)
        case .appGroup(_, let apps):
            showAppGroup(apps: apps, from: cell)
        case .action(let action) where QuickLink.isQuickLink(action):
            promptQuickLink(action, from: cell)
        case .action(let action):
            runAction(action)
        case .widget(.shelf):
            let stack = FolderStackView(path: DockWidgets.shelfDirectory.path, style: .grid,
                                        emptyText: "Drop files here to park them")
            stack.protectsOriginals = true
            stack.onDraggedOut = { [weak self] link in
                // Un-park removes the link only, never a real file someone put in the Shelf folder.
                // unpark checks isShelfLink; the dragged copy may still need its .kept original.
                DockWidgets.unpark(link, discardKept: false)
                self?.folderPopover?.performClose(nil)
            }
            showStack(stack, from: cell)
        case .widget(.recents):
            DockWidgets.recentItems { [weak self, weak cell] urls in
                guard let self, let cell, cell.window != nil else { return }
                self.showStack(FolderStackView(urls: urls, style: .list, emptyText: "Nothing opened recently"), from: cell)
            }
        case .widget(.clipboard):
            showPopover(WidgetPopovers.clipboard { [weak self] in self?.folderPopover?.performClose(nil) }, from: cell)
        case .widget(.notes):
            showPopover(WidgetPopovers.notes(), from: cell)
        case .widget(.calendar):
            showPopover(WidgetPopovers.calendar { [weak self] in self?.folderPopover?.performClose(nil) }, from: cell)
        case .widget(.systemStats):
            showPopover(WidgetPopovers.systemStats { [weak self] in self?.folderPopover?.performClose(nil) }, from: cell)
        case .widget(.fileActions):
            FileActions.clicked(from: cell)
        case .widget(.desktops):
            DesktopSwitcher.clicked(from: cell)
        case .widget(let kind) where WidgetTools.kinds.contains(kind):
            if !WidgetTools.click(kind) { showWidgetCard(kind, from: cell) }
        case .widget(let kind):
            DockWidgets.open(kind)
        case .app(let path, _):
            let running = Self.runningApp(for: item)
            if let app = running, WindowStash.unstash(app) { return }   // a stashed window comes back first
            switch (appPrefs[path]?.clickAction ?? .open, running) {
            case (.windowList, let app?):
                let menu = NSMenu()
                for w in AppControl.windows(of: app) {
                    let mi = menu.addItem(withTitle: w.title, action: #selector(ctxRaiseWindow(_:)), keyEquivalent: "")
                    mi.representedObject = (app, w.element) as (NSRunningApplication, AXUIElement)
                    mi.target = self
                }
                if menu.items.isEmpty { onActivateItem?(item); return }
                menu.popUp(positioning: nil, at: NSPoint(x: cell.bounds.midX, y: cell.bounds.maxY), in: cell)
            case (.screenshot, let app?):
                AppControl.screenshotFrontWindow(of: app)
            case (.summon, _):
                if running == nil { cell.playLaunch() }
                onSummonApp?(path)
            case (.hideOthers, _):
                if running == nil { cell.playLaunch() }
                onActivateItem?(item)
                for other in NSWorkspace.shared.runningApplications
                where other.activationPolicy == .regular && other.bundleURL?.path != path {
                    other.hide()
                }
            default:
                if running == nil { cell.playLaunch() }
                DockSound.play(.launch)
                onActivateItem?(item)
            }
        default:
            onActivateItem?(item)
        }
    }

    func runAction(_ action: DockAction) {
        if DockmanURL.actionNeedsConfirmation(action) {
            guard Self.confirmOpen(DockmanURL.describe(action)) else { return }
            if action.kind == .launchApp { TrustedLaunches.add(action) }
        }
        onRunAction?(action)
    }

    /// Asks for the text above the icon; the filled URL then goes through the usual safety check.
    func promptQuickLink(_ action: DockAction, from cell: NSView) {
        let prompt = QuickLinkPrompt(title: action.label ?? "Search", onSubmit: { [weak self] text in
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self?.folderPopover?.performClose(nil)
            guard let url = QuickLink.fill(action.value, query: text) else { NSSound.beep(); return }
            var filled = action
            filled.value = url.absoluteString
            self?.runAction(filled)
        }, onCancel: { [weak self] in self?.folderPopover?.performClose(nil) })
        showPopover(prompt, from: cell)
    }

    /// Cancel is the default button, so a stray Return never runs an imported script.
    static func confirmOpen(_ target: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Open this from your Dock?"
        alert.informativeText = "This Dock item will open:\n\n\(target)\n\nIt can run a program or script. "
            + "Only continue if you made this item or trust whoever shared the Dock."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Bumped by every popover request; shared across Docks (extensions can't add stored instance vars).
    private static var popoverRequest = 0

    func showFolderPopover(path: String, style: FolderStyle, from cell: NSView) {
        let edge = edge
        Self.popoverRequest &+= 1
        let request = Self.popoverRequest
        folderLoad = request
        // A dead mount must not pin an auto-hiding Dock open for good.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.folderLoad == request { self?.folderLoad = nil } }
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak cell] in
            let urls = FolderContents.entries(at: path, limit: 60, sort: style.sort)   // can stall on a dead network mount
            DispatchQueue.main.async {
                guard let self else { return }
                let pending = self.folderLoad == request
                if pending { self.folderLoad = nil }
                guard request == Self.popoverRequest else { return }   // a newer popover won
                guard pending || (self.window?.alphaValue ?? 0) > 0 else { return }   // the hold ran out and the Dock hid: don't steal focus
                // configure() rebuilds every cell, so re-find this folder's live icon if ours was replaced.
                let live = cell.flatMap { $0.window != nil ? $0 : nil } ?? self.allCells.lazy.compactMap { $0 as? DockItemCell }.first {
                    if case .folder(let p, _, _) = $0.item { return p == path } else { return false }
                }
                guard let anchor = live else { NSSound.beep(); return }   // the folder left the Dock meanwhile
                self.showStack(FolderStackView(urls: urls, style: style, edge: edge), from: anchor)
            }
        }
    }

    func showStack(_ content: FolderStackView, from cell: NSView) {
        content.onOpen = { [weak self] url in
            NSWorkspace.shared.open(url)
            self?.folderPopover?.performClose(nil)
        }
        showPopover(content, from: cell)
    }

    /// A tool widget's card (press and hold, or a click on Calculator and Mic & Camera).
    @discardableResult
    func showWidgetCard(_ kind: WidgetKind, from cell: NSView) -> Bool {
        guard let card = WidgetTools.card(for: kind, close: { [weak self] in self?.folderPopover?.performClose(nil) }) else { return false }
        showPopover(card, from: cell)
        return true
    }

    /// Any popover anchored to a Dock cell, opening toward the screen on every edge.
    func showPopover(_ content: NSView, from cell: NSView) {
        Self.popoverRequest &+= 1   // any newer popover makes a pending folder load stale
        folderLoad = nil
        folderPopover?.performClose(nil)
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = NSViewController()
        vc.view = content
        popover.contentViewController = vc
        content.layoutSubtreeIfNeeded()
        popover.contentSize = content.fittingSize
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: cell.bounds, of: cell, preferredEdge: Self.inwardEdge(edge))
        folderPopover = popover
    }
}
