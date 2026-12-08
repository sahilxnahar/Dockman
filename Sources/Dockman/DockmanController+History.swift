import AppKit
import ConfigKit
import DockKit

// Undo/redo of dock edits and saved profiles.
extension DockmanController {
    // MARK: - Undo / redo

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Snapshot the docks before an edit. `coalescing` folds rapid edits (a slider drag)
    /// into the snapshot taken at the start of the burst.
    func recordUndo(coalescing: Bool = false) {
        let now = Date()
        defer { lastUndoRecord = now }
        if coalescing, now.timeIntervalSince(lastUndoRecord) < 1, !undoStack.isEmpty { return }
        undoStack.append(config.docks)
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
        publishUndo()
    }
    func undo() {
        guard let previous = undoStack.popLast() else { NSSound.beep(); return }
        redoStack.append(config.docks)
        restore(previous)
    }
    func redo() {
        guard let next = redoStack.popLast() else { NSSound.beep(); return }
        undoStack.append(config.docks)
        restore(next)
    }
    /// Apply a snapshot, keeping view state that is never recorded (collapsed, float position).
    private func restore(_ snapshot: [DockModel]) {
        let before = config.docks
        let current = Dictionary(config.docks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        config.docks = snapshot.map { dock in
            guard let now = current[dock.id] else { return dock }
            var d = dock
            d.behavior.collapsed = now.behavior.collapsed
            d.appearance.floatX = now.appearance.floatX
            d.appearance.floatY = now.appearance.floatY
            return d
        }
        lastUndoRecord = .distantPast
        publishUndo()
        pushMirrorEdits(from: before)
        persistAndReconcile()
    }
    func publishUndo() {
        DockUndo.canUndo = canUndo
        DockUndo.canRedo = canRedo
        DockUndo.undo = { [weak self] in self?.undo() }
        DockUndo.redo = { [weak self] in self?.redo() }
    }

    /// Bring every saved synced Dock (undo, redo, profiles) up to date with apps pinned or
    /// unpinned in the macOS Dock outside Dockman. True when profiles changed (they are saved).
    func foldOutsideAppChanges(added: [String], removed: Set<String>) -> Bool {
        guard !added.isEmpty || !removed.isEmpty else { return false }
        func fold(_ docks: [DockModel]) -> [DockModel] {
            docks.map { dock in
                guard dock.mirrorsSystemDock else { return dock }
                var d = dock
                d.items = MacDockPrefs.applyExternal(d.items, added: added, removed: removed)
                return d
            }
        }
        undoStack = undoStack.map(fold)
        redoStack = redoStack.map(fold)
        let profiles = config.profiles.map { Profile(name: $0.name, docks: fold($0.docks)) }
        guard profiles != config.profiles else { return false }
        config.profiles = profiles
        return true
    }

    // MARK: - Profiles

    func saveProfile(named name: String) {
        let name = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
        guard !name.isEmpty else { return }
        config.profiles.removeAll { $0.name == name }
        config.profiles.append(Profile(name: name, docks: config.docks))
        try? store.save(config)
        onStateChanged?()
    }
    func switchToProfile(_ name: String) {
        guard let profile = config.profiles.first(where: { $0.name == name }) else { return }
        recordUndo()                        // switching is undoable
        let before = config.docks
        config.docks = profile.docks
        pushMirrorEdits(from: before)
        persistAndReconcile()
    }
    func deleteProfile(_ name: String) {
        config.profiles.removeAll { $0.name == name }
        try? store.save(config)
        onStateChanged?()
    }
}
