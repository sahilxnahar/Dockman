import AppKit
import ConfigKit
import DockKit

// Dock editing used by the menu bar and Settings (split out to keep files small).
extension DockmanController {
    // MARK: - Status-item actions

    /// A SpaceRef for the Space currently shown on the primary display.
    func currentSpaceRef() -> SpaceRef? {
        let topology = monitor.topology
        guard let display = topology.displays.first, let current = display.currentSpace else { return nil }
        let ordinal = display.spaces.firstIndex(where: { $0.id == current.id })
        return SpaceRef(spaceUUID: current.uuid,
                        spaceID: current.id,
                        displayUUID: display.displayIdentifier,
                        ordinalIndex: ordinal)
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

    func newDockHere() {
        var dock = makeDefaultDock(name: "Dock \(config.docks.count + 1)")
        if let ref = currentSpaceRef() {
            dock.binding = Binding(mode: .spaces, spaces: [ref])
        }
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
        recordUndo()
        config.docks = imported.docks
        persistAndReconcile()
    }

    func deleteDock(_ id: UUID) {
        recordUndo()
        config.docks.removeAll { $0.id == id }
        persistAndReconcile()
    }
}
