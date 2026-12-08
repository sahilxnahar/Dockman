import AppKit
import Combine
import ConfigKit
import DockKit
import IOKit

/// Syncs the shared settings through a folder the user picks (iCloud Drive, Dropbox, …):
/// writes `Dockman-settings.json` 2 s after a local change and applies newer copies from other Macs.
final class SettingsSyncController: ObservableObject {
    static let shared = SettingsSyncController()

    @Published private(set) var prefs = SyncPrefs.load()
    private weak var controller: DockmanController?
    private var changes: AnyCancellable?
    private var debounced: AnyCancellable?
    private var watcher: DispatchSourceFileSystemObject?
    private var pendingCheck: DispatchWorkItem?
    /// When the shared settings last changed on this Mac (newest wins on a conflict).
    private var localModified = Date.distantPast
    /// Hash of the shared settings as last seen, so non-synced changes don't count as edits.
    private var localHash = ""
    /// Last local config change of any kind: a sign the user is mid-edit.
    private var lastEdit = Date.distantPast
    private var applying = false
    private lazy var device = Host.current().localizedName ?? "Mac"
    /// Per-install ID: names can repeat across Macs, this can't.
    private lazy var deviceID: String = {
        let key = "settingsSyncDeviceID", hwKey = "settingsSyncDeviceHW", d = UserDefaults.standard
        // A migrated or restored home folder brings these prefs to another Mac: re-mint the ID there.
        let hw = Self.hardwareUUID
        if let id = d.string(forKey: key), d.string(forKey: hwKey) == hw { return id }
        let id = UUID().uuidString
        d.set(id, forKey: key); d.set(hw, forKey: hwKey)
        return id
    }()

    /// This Mac's hardware UUID; stays in local defaults, never goes into the shared folder.
    private static var hardwareUUID: String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String ?? ""
    }

    private var backupDir: URL? {
        controller?.store.directory.appendingPathComponent("Sync Backups", isDirectory: true)
    }

    /// Call after launch-time config changes, so they aren't mistaken for user edits.
    func start(controller: DockmanController) {
        self.controller = controller
        let attrs = try? FileManager.default.attributesOfItem(atPath: controller.store.fileURL.resolvingSymlinksInPath().path)   // the target's mtime, not a symlink's
        localModified = attrs?[.modificationDate] as? Date ?? .distantPast
        localHash = SettingsSync.hash(controller.config)
        changes = controller.$config.dropFirst().sink { [weak self] config in
            guard let self, !self.applying else { return }
            self.lastEdit = Date()
            let hash = SettingsSync.hash(config)
            if hash != self.localHash { self.localHash = hash; self.localModified = Date() }
        }
        debounced = controller.$config.dropFirst()
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.syncNow() }
        restart()
    }

    /// Re-reads the folder choice, re-arms the watcher and syncs once.
    func restart() {
        watcher?.cancel()
        watcher = nil
        guard prefs.enabled else { return }
        guard let resolved = prefs.resolvedFolder(), FileManager.default.fileExists(atPath: resolved.url.path) else {
            return disable("The sync folder can't be found. Choose it again to resume syncing.")
        }
        let folder = resolved.url
        if resolved.stale {
            guard let fresh = try? folder.bookmarkData() else {
                return disable("Couldn't keep access to the sync folder. Choose it again to resume syncing.")
            }
            prefs.folderBookmark = fresh
            prefs.save()
        }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return disable("Couldn't watch the sync folder. Choose it again to resume syncing.") }
        // Atomic writes and iCloud downloads replace the file, which shows up as a folder write.
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            // The folder itself moved or vanished: re-resolve the bookmark rather than watch a dead fd.
            let moved = source.map { !$0.data.isDisjoint(with: [.rename, .delete]) } ?? false
            if moved { DispatchQueue.main.async { self?.restart() } } else { self?.scheduleCheck() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
        syncNow()
    }

    func setEnabled(_ on: Bool) { update { $0.enabled = on; $0.status = nil } }

    func setFolder(_ url: URL) {
        do {
            let bookmark = try url.bookmarkData()
            update { $0.folderBookmark = bookmark; $0.lastHash = nil; $0.enabled = true; $0.status = nil }
        } catch {
            update { $0.enabled = false; $0.status = "Couldn't use that folder: \(error.localizedDescription)" }
        }
    }

    private func update(_ change: (inout SyncPrefs) -> Void) {
        change(&prefs)
        prefs.save()
        restart()
    }

    private func disable(_ status: String) {
        prefs.enabled = false
        finish(status, synced: false)
    }

    private func scheduleCheck(after delay: TimeInterval = 0.5) {
        pendingCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.syncNow() }
        pendingCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Mid-edit: a change in the last 2 s or a mouse button held (dragging an icon or a slider).
    private var userIsEditing: Bool {
        Date().timeIntervalSince(lastEdit) < 2 || NSEvent.pressedMouseButtons != 0
    }

    /// `keepingBackup: false` (Restore) skips backing up the folder copy, so a second Restore doesn't flip back.
    func syncNow(keepingBackup: Bool = true) {
        guard prefs.enabled, let folder = prefs.folderURL, let controller else { return }
        let fm = FileManager.default
        let file = folder.appendingPathComponent(SettingsSync.fileName)
        let placeholder = folder.appendingPathComponent(".\(SettingsSync.fileName).icloud")
        if !fm.fileExists(atPath: file.path), fm.fileExists(atPath: placeholder.path) {
            // iCloud hasn't downloaded it yet; the folder watcher retries once it lands.
            try? fm.startDownloadingUbiquitousItem(at: file)
            return finish("Waiting for iCloud to download the settings…", synced: false)
        }
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey])
        if values?.ubiquitousItemDownloadingStatus == .notDownloaded {   // only dataless files block a read
            // Dataless iCloud file (macOS 14+): reading it would download on the main thread.
            try? fm.startDownloadingUbiquitousItem(at: file)
            return finish("Waiting for iCloud to download the settings…", synced: false)
        }
        // Resource values don't follow links: a symlink or named pipe is refused unopened.
        if let values, values.isRegularFile != true {
            return finish("\(SettingsSync.fileName) isn't a regular file; it was left unchanged.", synced: false)
        }
        // Oversized or unreadable is not "missing": leave it alone rather than overwrite it.
        if fm.fileExists(atPath: file.path), (values?.fileSize ?? .max) > Self.maxFileSize {
            return finish("\(SettingsSync.fileName) is too large or unreadable; it was left unchanged.", synced: false)
        }
        var remote: SyncEnvelope?
        if let data = try? Data(contentsOf: file) {
            remote = try? JSONDecoder.sync.decode(SyncEnvelope.self, from: data)
            if remote == nil { return finish("Couldn't read \(SettingsSync.fileName); it was left unchanged.", synced: false) }
        }
        let local = controller.config
        let localHash = SettingsSync.hash(local)
        let remoteHash = remote.map { SettingsSync.hash($0.config) }
        switch SettingsSync.decide(localHash: localHash, localModified: localModified, remote: remote?.meta,
                                   remoteHash: remoteHash, lastHash: prefs.lastHash, deviceID: deviceID) {
        case .ignore:
            guard remoteHash == localHash else {
                return finish("The folder copy is from a newer Dockman; update this Mac to sync.", synced: false)
            }
            prefs.lastHash = localHash
            finish("Up to date", synced: true)
        case .write:
            if keepingBackup, fm.fileExists(atPath: file.path) { keepBackup { try fm.copyItem(at: file, to: $0) } }
            let meta = SyncEnvelope.Meta(deviceID: deviceID, deviceName: device,
                                         modified: localModified == .distantPast ? Date() : localModified)
            do {
                try JSONEncoder.sync.encode(SyncEnvelope(meta: meta, config: SettingsSync.shared(local))).write(to: file, options: .atomic)
                prefs.lastHash = localHash
                finish("Saved from this Mac", synced: true)
            } catch {
                finish("Couldn't write to the folder: \(error.localizedDescription)", synced: false)
            }
        case .apply:
            guard let remote, let remoteHash else { return }
            guard SettingsSync.isSafeToApply(remote: remote.config, over: local) else {
                return finish("The folder copy from \(remote.meta.deviceName) has no Docks, so it wasn't applied. Delete \(SettingsSync.fileName) from the folder to share this Mac's Docks.", synced: false)
            }
            guard !userIsEditing else {
                scheduleCheck(after: 2)
                return finish("Waiting for you to finish editing…", synced: false)
            }
            apply(remote.config)
            localModified = remote.meta.modified
            prefs.lastHash = remoteHash
            finish("Applied settings from \(remote.meta.deviceName)", synced: true)
        }
    }

    /// Replaces the shared settings with `config`, keeping this Mac's bindings and switches.
    /// The replaced copy goes to Sync Backups first; the Docks also go on the undo stack.
    private func apply(_ config: Config) {
        guard let controller else { return }
        let local = controller.config
        let meta = SyncEnvelope.Meta(deviceID: deviceID, deviceName: device, modified: localModified)
        keepBackup { try JSONEncoder.sync.encode(SyncEnvelope(meta: meta, config: local)).write(to: $0, options: .atomic) }
        let items = { (c: Config) in (c.docks + c.profiles.flatMap(\.docks)).flatMap(\.items) }
        SyncedFiles.markNew(incoming: items(config), local: items(local))   // backups may hold another Mac's folder copy
        applying = true
        controller.recordUndo()
        controller.config = SettingsSync.merge(remote: config, into: local)
        controller.persistAndReconcile()
        controller.syncMirroredDocks()   // mirror Docks show this Mac's own Dock, never another Mac's list
        applying = false
        localHash = SettingsSync.hash(controller.config)
    }

    /// A settings file is a few kilobytes; anything far bigger is not ours (or is broken).
    static let maxFileSize = 5 << 20

    var hasBackup: Bool { newestBackup != nil }

    private var newestBackup: URL? {
        guard let dir = backupDir, let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        let all = names.filter { $0.hasPrefix("Dockman-settings-") && $0.hasSuffix(".json") }
        let older = Set(SettingsSync.backupsToPrune(all, keep: 1))
        return all.first { !older.contains($0) }.map { dir.appendingPathComponent($0) }
    }

    /// Applies the newest Sync Backups copy, then shares it like any local edit.
    func restorePrevious() {
        guard let url = newestBackup, let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder.sync.decode(SyncEnvelope.self, from: data) else {
            return finish("No previous settings to restore.", synced: false)
        }
        // What it replaces becomes the newest backup, so a second Restore puts it back; nothing is lost.
        apply(envelope.config)
        localModified = Date()
        finish("Restored previous settings", synced: false)
        syncNow(keepingBackup: false)
    }

    private func finish(_ status: String, synced: Bool) {
        prefs.status = status
        if synced { prefs.lastSync = Date() }
        prefs.save()
    }

    /// Writes one copy into Application Support's Sync Backups, keeping the newest 5.
    private func keepBackup(_ write: (URL) throws -> Void) {
        guard let dir = backupDir else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? write(dir.appendingPathComponent(SettingsSync.backupName(device: device, date: Date())))
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in SettingsSync.backupsToPrune(names) { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
    }
}

private extension JSONEncoder {
    static var sync: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

private extension JSONDecoder {
    static var sync: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
