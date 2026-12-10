import AppKit
import ConfigKit
import DockKit

/// The menu-bar item — Dockman's only always-visible system UI in Phase 1.
/// Drives all Dock management until the SwiftUI settings window arrives (Phase 4).
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let controller: DockmanController
    private let targeting = DockTargetingController()
    private let settingsWindow = SettingsWindowController()
    private let welcomeWindow = WelcomeWindowController()

    init(controller: DockmanController) {
        self.controller = controller
        super.init()
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "rectangle.stack.fill", accessibilityDescription: "Dockman")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { LaunchGrid.shared.warmUp() }
        DockWidgets.profilesMenu = { [weak self] in self?.makeProfilesMenu() ?? NSMenu() }
        DockWidgets.activeProfileName = { [weak self] in
            guard let config = self?.controller.config else { return nil }
            return config.profiles.first { $0.docks == config.docks }?.name
        }
    }

    // Rebuilt each time the menu opens so it always reflects current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let currentSpace = controller.activeManagedDisplay()?.currentSpace?.id ?? 0
        let header = NSMenuItem(title: "Current desktop: Space \(currentSpace)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        if controller.config.docks.isEmpty {
            let empty = NSMenuItem(title: "No docks yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }

        for dock in controller.config.docks {
            let orphaned = controller.orphanedDockIDs.contains(dock.id)
            let suffix = !dock.enabled ? "  (disabled)"
                       : orphaned ? "  ⚠ desktop removed"
                       : ""
            let title = "\(orphaned ? "⚠ " : "")\(dock.name)  —  \(Self.describe(dock.binding))\(suffix)"
            let dockItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            dockItem.submenu = makeDockSubmenu(for: dock, orphaned: orphaned)
            menu.addItem(dockItem)
        }

        menu.addItem(.separator())
        let undo = NSMenuItem(title: "Undo Dock Change", action: controller.canUndo ? #selector(undoChange) : nil, keyEquivalent: "z")
        undo.target = self
        menu.addItem(undo)
        let redo = NSMenuItem(title: "Redo Dock Change", action: controller.canRedo ? #selector(redoChange) : nil, keyEquivalent: "Z")
        redo.target = self
        menu.addItem(redo)
        let profiles = NSMenuItem(title: "Profiles", action: nil, keyEquivalent: "")
        profiles.submenu = makeProfilesMenu()
        menu.addItem(profiles)
        addItem(to: menu, title: "Applications Grid", key: "", action: #selector(openAppsGrid))
        menu.addItem(.separator())
        addItem(to: menu, title: "Settings…", key: ",", action: #selector(openSettings))
        addItem(to: menu, title: "Welcome Guide", key: "", action: #selector(showWelcome))
        addItem(to: menu, title: "New Floating Dock", key: "n", action: #selector(newDock))
        let from = NSMenuItem(title: "New Floating Dock From", action: nil, keyEquivalent: "")
        from.submenu = NSMenu()
        for template in DockTemplate.allCases {
            let item = NSMenuItem(title: template.title, action: #selector(newDockFromTemplate(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = template.rawValue
            from.submenu?.addItem(item)
        }
        menu.addItem(from)
        addItem(to: menu, title: "New Copy of the macOS Dock", key: "", action: #selector(newSystemDockCopy))
        let login = NSMenuItem(title: "Start at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = controller.isLoginItemEnabled ? .on : .off
        menu.addItem(login)
        menu.addItem(BackgroundDimmer.shared.menuItem())
        menu.addItem(.separator())
        if controller.config.global.mode == .replace {
            // Always one click away from the normal Dock (switches to Keep my Dock).
            addItem(to: menu, title: "Bring Back the macOS Dock", key: "", action: #selector(bringBackMacDock))
        }
        addItem(to: menu, title: "Copy Diagnostics", key: "", action: #selector(copyDiagnostics))
        addItem(to: menu, title: "Quit Dockman", key: "q", action: #selector(quit))
    }

    private func makeProfilesMenu() -> NSMenu {
        let sub = NSMenu()
        for profile in controller.config.profiles {
            let item = NSMenuItem(title: profile.name, action: #selector(switchProfile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = profile.name
            item.state = profile.docks == controller.config.docks ? .on : .off
            sub.addItem(item)
            let del = NSMenuItem(title: "Delete “\(profile.name)”", action: #selector(deleteProfile(_:)), keyEquivalent: "")
            del.target = self
            del.representedObject = profile.name
            del.isAlternate = true
            del.keyEquivalentModifierMask = .option
            sub.addItem(del)
        }
        if controller.config.profiles.isEmpty {
            let none = NSMenuItem(title: "No saved profiles", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sub.addItem(none)
        }
        sub.addItem(.separator())
        let save = NSMenuItem(title: "Save Current Docks as Profile…", action: #selector(saveProfile), keyEquivalent: "")
        save.target = self
        sub.addItem(save)
        if !controller.config.profiles.isEmpty {
            let hint = NSMenuItem(title: "Hold ⌥ to delete a profile", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            sub.addItem(hint)
        }
        return sub
    }

    @objc private func undoChange() { controller.undo() }
    @objc private func redoChange() { controller.redo() }
    @objc private func switchProfile(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { controller.switchToProfile(name) }
    }
    @objc private func deleteProfile(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { controller.deleteProfile(name) }
    }
    @objc private func saveProfile() {
        let alert = NSAlert()
        alert.messageText = "Save Profile"
        alert.informativeText = "Saves all your docks as they are now. A profile with the same name is replaced."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        input.placeholderString = "e.g. Design, Coding"
        alert.accessoryView = input
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = input
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { controller.saveProfile(named: input.stringValue) }
    }

    private func makeDockSubmenu(for dock: DockModel, orphaned: Bool) -> NSMenu {
        let sub = NSMenu()

        if orphaned {
            let warn = NSMenuItem(title: "The desktop this dock was pinned to was removed.",
                                  action: nil, keyEquivalent: "")
            warn.isEnabled = false
            sub.addItem(warn)
            let fix = NSMenuItem(title: "Re-pin to This Desktop", action: #selector(pinDock(_:)), keyEquivalent: "")
            fix.target = self
            fix.representedObject = dock.id
            sub.addItem(fix)
            sub.addItem(.separator())
        }

        let toggle = NSMenuItem(title: dock.enabled ? "Enabled" : "Enable",
                                action: #selector(toggleDock(_:)), keyEquivalent: "")
        toggle.state = dock.enabled ? .on : .off
        toggle.target = self
        toggle.representedObject = dock.id
        sub.addItem(toggle)

        sub.addItem(.separator())

        // The rich spatial picker (docs/09) — move to any monitor/desktop.
        let move = NSMenuItem(title: "Move Dock…", action: #selector(moveDock(_:)), keyEquivalent: "")
        move.target = self
        move.representedObject = dock.id
        sub.addItem(move)

        let pin = NSMenuItem(title: "Quick: Pin to This Desktop", action: #selector(pinDock(_:)), keyEquivalent: "")
        pin.target = self
        pin.representedObject = dock.id
        sub.addItem(pin)

        let all = NSMenuItem(title: "Show on All Desktops", action: #selector(allSpaces(_:)), keyEquivalent: "")
        all.target = self
        all.representedObject = dock.id
        all.state = dock.binding.mode == .allSpaces ? .on : .off
        sub.addItem(all)

        sub.addItem(.separator())

        // Auto-hide toggle (docs/04 §4.5).
        let autoHide = NSMenuItem(title: "Auto-hide", action: #selector(toggleAutoHide(_:)), keyEquivalent: "")
        autoHide.target = self
        autoHide.representedObject = dock.id
        autoHide.state = dock.behavior.autoHide ? .on : .off
        sub.addItem(autoHide)

        // Summon clicked app windows onto this Dock's screen (needs Accessibility).
        let summon = NSMenuItem(title: "Summon Windows to This Screen", action: #selector(toggleSummon(_:)), keyEquivalent: "")
        summon.target = self
        summon.representedObject = dock.id
        summon.state = dock.behavior.summonWindows ? .on : .off
        sub.addItem(summon)

        // Style submenu (background treatment).
        let styleItem = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        for style in [Appearance.Style.liquidGlass, .classic, .solid, .minimal] {
            let option = NSMenuItem(title: style.displayName, action: #selector(setStyle(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = dock.id
            option.tag = styleOrder.firstIndex(of: style) ?? 0
            option.state = dock.appearance.style == style ? .on : .off
            styleMenu.addItem(option)
        }
        styleItem.submenu = styleMenu
        sub.addItem(styleItem)

        // Position submenu (which screen edge the Dock sits on).
        let posItem = NSMenuItem(title: "Position", action: nil, keyEquivalent: "")
        let posMenu = NSMenu()
        let edges: [(String, Appearance.Edge)] = [("Bottom", .bottom), ("Top", .top), ("Left", .left), ("Right", .right)]
        for (index, (label, edge)) in edges.enumerated() {
            let option = NSMenuItem(title: label, action: #selector(setEdge(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = dock.id
            option.tag = index
            option.state = dock.appearance.edge == edge ? .on : .off
            posMenu.addItem(option)
        }
        posItem.submenu = posMenu
        sub.addItem(posItem)

        // Icon size submenu.
        let sizeItem = NSMenuItem(title: "Icon Size", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for (label, value) in [("Small", 36.0), ("Medium", 52.0), ("Large", 72.0), ("Huge", 96.0)] {
            let option = NSMenuItem(title: label, action: #selector(setIconSize(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = dock.id
            option.tag = Int(value)
            option.state = abs(dock.appearance.iconSize - value) < 0.5 ? .on : .off
            sizeMenu.addItem(option)
        }
        sizeItem.submenu = sizeMenu
        sub.addItem(sizeItem)

        sub.addItem(.separator())

        let dup = NSMenuItem(title: "Duplicate Dock", action: #selector(duplicateDock(_:)), keyEquivalent: "")
        dup.target = self
        dup.representedObject = dock.id
        sub.addItem(dup)

        let del = NSMenuItem(title: "Delete Dock", action: #selector(deleteDock(_:)), keyEquivalent: "")
        del.target = self
        del.representedObject = dock.id
        sub.addItem(del)

        return sub
    }

    /// For bug reports: versions, permissions and Dock settings, without any file paths.
    @objc private func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(MainActor.assumeIsolated { Diagnostics.report(controller) }, forType: .string)
    }

    @objc private func openAppsGrid() {
        DispatchQueue.main.async { LaunchGrid.shared.show() }   // after the menu has closed
    }

    private func addItem(to menu: NSMenu, title: String, key: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    static func describe(_ binding: Binding) -> String {
        switch binding.mode {
        case .allSpaces:
            return "all desktops"
        case .spaces:
            if let id = binding.spaces.first?.spaceID { return "Space \(id)" }
            return "unpinned"
        }
    }

    // MARK: - Actions

    @objc private func moveDock(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let button = item.button else { return }
        // Show the popover just after the menu finishes closing.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.targeting.present(dockID: id, controller: self.controller, from: button)
        }
    }

    @objc private func toggleDock(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.toggleDock(id) }
    }
    @objc private func pinDock(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.pinDockHere(id) }
    }
    @objc private func allSpaces(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.setDockAllSpaces(id) }
    }
    @objc private func toggleAutoHide(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.setAutoHide(id, sender.state != .on) }
    }
    @objc private func toggleSummon(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.setSummonWindows(id, sender.state != .on) }
    }
    @objc private func setIconSize(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.setIconSize(id, Double(sender.tag)) }
    }
    private let edgeOrder: [Appearance.Edge] = [.bottom, .top, .left, .right]
    @objc private func setEdge(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, edgeOrder.indices.contains(sender.tag) else { return }
        controller.setEdge(id, edgeOrder[sender.tag])
    }
    private let styleOrder: [Appearance.Style] = [.liquidGlass, .classic, .solid, .minimal]
    @objc private func setStyle(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, styleOrder.indices.contains(sender.tag) else { return }
        controller.setStyle(id, styleOrder[sender.tag])
    }
    @objc private func deleteDock(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.deleteDock(id) }
    }
    @objc private func duplicateDock(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller.duplicateDock(id) }
    }
    @objc private func newSystemDockCopy() { controller.newSystemDockCopy() }
    @objc private func newDock() { controller.newDockHere() }
    @objc func bringBackMacDock() { controller.setMode(.addOn) }

    @objc func newDockFromTemplate(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let template = DockTemplate(rawValue: raw) else { return }
        controller.newDockHere(template: template)
    }

    @objc func showWelcome() {
        welcomeWindow.show(current: controller.config.global.mode,
                           choose: { [weak self] in self?.controller.setMode($0) },
                           openSettings: { [weak self] in self?.openSettings() })
    }
    @objc func openSettings() { showSettings(selecting: nil) }
    func showSettings(selecting dockID: UUID?) { settingsWindow.show(controller: controller, dockID: dockID) }
    @objc private func toggleLogin() { controller.toggleLaunchAtLogin() }
    @objc private func quit() { NSApp.terminate(nil) }
}
