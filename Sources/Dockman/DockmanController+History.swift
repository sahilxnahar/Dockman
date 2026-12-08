import AppKit
import ConfigKit
import DockKit

/// One undo step: the Docks plus the mode they were shown in, since Replace with no Dock left
/// falls back to Keep (persistAndReconcile) and undo must put Replace back with them.
struct UndoSnapshot {
    var docks: [DockModel]
    var mode: DockmanMode?
    var pausedByReplace: [UUID]
}

// Undo/redo of dock edits and saved profiles.
extension DockmanController {
    private var snapshot: UndoSnapshot {
        UndoSnapshot(docks: config.docks, mode: config.global.mode, pausedByReplace: config.global.pausedByReplace)
    }

    // MARK: - Undo / redo

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Snapshot the docks before an edit. `coalescing` folds rapid edits (a slider drag)
    /// into the snapshot taken at the start of the burst.
    func recordUndo(coalescing: Bool = false) {
        let now = Date()
        defer { lastUndoRecord = now }
        if coalescing, now.timeIntervalSince(lastUndoRecord) < 1, !undoStack.isEmpty { return }
        undoStack.append(snapshot)
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
        publishUndo()
    }
    func undo() {
        guard let previous = undoStack.popLast() else { NSSound.beep(); return }
        redoStack.append(snapshot)
        restore(previous)
    }
    func redo() {
        guard let next = redoStack.popLast() else { NSSound.beep(); return }
        undoStack.append(snapshot)
        restore(next)
    }
    /// Apply a snapshot, keeping view state that is never recorded (collapsed, float position).
    private func restore(_ snapshot: UndoSnapshot) {
        let before = config.docks
        let current = Dictionary(config.docks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        config.docks = snapshot.docks.map { dock in
            guard let now = current[dock.id] else { return dock }
            var d = dock
            d.behavior.collapsed = now.behavior.collapsed
            d.appearance.floatX = now.appearance.floatX
            d.appearance.floatY = now.appearance.floatY
            return d
        }
        config.global.mode = snapshot.mode
        config.global.pausedByReplace = snapshot.pausedByReplace
        lastUndoRecord = .distantPast
        publishUndo()
        pushMirrorEdits(from: before)
        persistAndReconcile()
        // Without this a Replace-mode snapshot would leave the restored mirror beside the macOS Dock.
        if config.global.mode == snapshot.mode { setHideSystemDock(snapshot.mode == .replace) }
        onStateChanged?()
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
        undoStack = undoStack.map { var s = $0; s.docks = fold(s.docks); return s }
        redoStack = redoStack.map { var s = $0; s.docks = fold(s.docks); return s }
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
