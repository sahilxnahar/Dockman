import AppKit
import ConfigKit
import DockKit
import SpacesKit

// Dock editing used by the menu bar and Settings (split out to keep files small).
extension DockmanController {
    // MARK: - Status-item actions

    /// A SpaceRef for the Space currently shown on the display the user is on.
    func currentSpaceRef() -> SpaceRef? {
        guard let display = activeManagedDisplay(), let current = display.currentSpace else { return nil }
        // Same user-desktop list BindingResolver resolves ordinals against.
        let ordinal = display.spaces.filter { $0.type == .user }.firstIndex(where: { $0.id == current.id })
        return SpaceRef(spaceUUID: current.uuid,
                        spaceID: current.id,
                        displayUUID: display.displayIdentifier,
                        ordinalIndex: ordinal)
    }

    /// Managed display the user is on (the screen under the mouse); falls back to the first.
    func activeManagedDisplay() -> ManagedDisplay? {
        let topology = monitor.topology
        if topology.spansDisplays { return topology.displays.first }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
           let uuid = DockController.uuid(for: screen),
           let match = topology.displays.first(where: { $0.displayIdentifier == uuid }) { return match }
        return topology.displays.first
    }

    func dock(_ id: UUID) -> DockModel? { config.docks.first { $0.id == id } }

    /// Mutate a single Dock then persist + reconcile.
    func mutate(_ id: UUID, _ change: (inout DockModel) -> Void) {
        guard let index = config.docks.firstIndex(where: { $0.id == id }) else { return }
        var edited = config.docks[index]
        change(&edited)
        guard edited != config.docks[index] else { return }
        // Turned on/off by hand: a later double tap shouldn't bring it back or hide it again.
        if edited.enabled != config.docks[index].enabled { ModifierTapMonitor.shared.forget(id) }
        recordUndo(coalescing: true)        // every dock edit is undoable; a slider drag is one step
        pushMirrorEdits(from: config.docks[index], to: edited)
        config.docks[index] = edited
        persistAndReconcile()
    }

    func toggleDock(_ id: UUID) { mutate(id) { $0.enabled.toggle() } }
    func renameDock(_ id: UUID, _ name: String) { mutate(id) { $0.name = name } }

    // Item management (Settings "Items" editor + dock context menus).
    func moveItems(_ id: UUID, from: IndexSet, to: Int) {
        mutate(id) { $0.items.move(fromOffsets: from, toOffset: to) }
    }
    func removeItems(_ id: UUID, at offsets: IndexSet) {
        mutate(id) { $0.items.remove(atOffsets: offsets) }
    }
    func appendItem(_ id: UUID, _ item: ConfigKit.DockItem) {
        mutate(id) {
            // At most one running-apps zone per dock — a second would render every
            // running app twice.
            if item == .runningAppsZone, $0.items.contains(.runningAppsZone) { return }
            $0.items.append(item)
        }
    }

    func pinDockHere(_ id: UUID) {
        guard let ref = currentSpaceRef() else { return }
        mutate(id) { $0.binding = Binding(mode: .spaces, spaces: [ref]) }
    }

    func setSummonWindows(_ id: UUID, _ on: Bool) {
        mutate(id) { $0.behavior.summonWindows = on }
        if on, !AXWindowControl.isTrusted { AXWindowControl.requestTrust() }
    }

    /// A small floating Dock where the pointer is, on every desktop: drag it anywhere afterwards.
    /// `template` starts it from a ready-made set of apps and widgets instead of the default five apps.
    func newDockHere(template: DockTemplate? = nil) {
        var dock = makeDefaultDock(name: template?.title ?? "Dock \(config.docks.count + 1)")
        if let template { dock.items = template.items() }
        dock.appearance.floating = true
        dock.appearance.iconSize = 40
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        // Only on this display; dragging it to another display moves it there.
        dock.binding = Binding(mode: .allSpaces, displayUUIDs: screen.flatMap(DockController.uuid(for:)).map { [$0] } ?? [])
        if let f = screen?.visibleFrame, f.width > 0, f.height > 0 {
            dock.appearance.floatX = min(max((mouse.x - f.minX) / f.width, 0), 1)
            dock.appearance.floatY = min(max((mouse.y - f.minY) / f.height, 0), 1)
        }
        recordUndo()
        config.docks.append(dock)
        persistAndReconcile()
    }

    /// A vertical (or any-edge) Dock on every desktop, in one step.
    func newDock(on edge: Appearance.Edge) {
        let names: [Appearance.Edge: String] = [.left: "Left Dock", .right: "Right Dock", .top: "Top Dock", .bottom: "Bottom Dock"]
        var dock = makeDefaultDock(name: names[edge] ?? "Dock \(config.docks.count + 1)")
        dock.appearance.edge = edge
        dock.binding = .allSpaces
        recordUndo()
        config.docks.append(dock)
        persistAndReconcile()
    }

    func applyTheme(_ id: UUID, _ theme: Appearance.Theme) { mutate(id) { $0.appearance.apply(theme) } }

    /// Copy a dock (items, look, behaviour, placement) under a new id, right after the original.
    @discardableResult
    func duplicateDock(_ id: UUID) -> UUID? {
        guard let i = index(of: id) else { return nil }
        recordUndo()
        var copy = config.docks[i]
        copy.id = UUID()
        copy.name = config.docks[i].name + " Copy"
        config.docks.insert(copy, at: i + 1)
        persistAndReconcile()
        return copy.id
    }

    /// Write all docks to a JSON file the user picked.
    func exportDocks(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
    }

    /// Replace the docks with those in an exported file. Machine-specific global
    /// settings (login item, system Dock) are kept. Throws if the file isn't a Dockman export.
    func importDocks(from url: URL) throws {
        let imported = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
        guard !imported.docks.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var docks = imported.docks
        var seen = Set<UUID>()
        for i in docks.indices where !seen.insert(docks[i].id).inserted { docks[i].id = UUID() }   // repeated ids would share one DockController
        // Imported scripts ask before their first run, like synced ones.
        SyncedFiles.markNew(incoming: docks.flatMap(\.items), local: (config.docks + config.profiles.flatMap(\.docks)).flatMap(\.items))
        recordUndo()
        config.docks = docks
        persistAndReconcile()
    }

    func deleteDock(_ id: UUID) {
        recordUndo()
        config.docks.removeAll { $0.id == id }
        persistAndReconcile()
    }
}
