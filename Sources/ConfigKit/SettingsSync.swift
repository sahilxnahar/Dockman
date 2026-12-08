import Foundation
import CryptoKit

/// Folder sync preferences (iCloud Drive, Dropbox, any synced folder). One per Mac, so
/// kept in UserDefaults like `TrayPrefs`, never in the synced config itself.
public struct SyncPrefs: Codable, Equatable, Sendable {
    public var enabled = false
    /// URL bookmark of the chosen folder (the app isn't sandboxed, so a plain bookmark).
    public var folderBookmark: Data?
    public var lastSync: Date?
    /// Hash of the shared part of the last copy we applied or wrote, so our own writes never loop.
    public var lastHash: String?
    public var status: String?

    public init() {}

    public static let defaultsKey = "settingsSync"
    public static let changed = Notification.Name("xyz.waqas.dockman.syncPrefsChanged")

    public static func load(from defaults: UserDefaults = .standard) -> SyncPrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(SyncPrefs.self, from: $0) } ?? SyncPrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    public var folderURL: URL? { resolvedFolder()?.url }

    /// The bookmarked folder and whether its bookmark should be refreshed.
    public func resolvedFolder() -> (url: URL, stale: Bool)? {
        guard let data = folderBookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], bookmarkDataIsStale: &stale) else { return nil }
        return (url, stale)
    }
}

/// The file written into the sync folder.
public struct SyncEnvelope: Codable, Equatable, Sendable {
    public struct Meta: Codable, Equatable, Sendable {
        /// Per-install UUID; nil in files from older versions (treated as another Mac).
        public var deviceID: String?
        /// For display only: two Macs can share a name.
        public var deviceName: String
        public var modified: Date
        public var schemaVersion: Int
        public init(deviceID: String?, deviceName: String, modified: Date, schemaVersion: Int = Config.currentSchemaVersion) {
            self.deviceID = deviceID; self.deviceName = deviceName; self.modified = modified; self.schemaVersion = schemaVersion
        }
    }
    public var meta: Meta
    public var config: Config
    public init(meta: Meta, config: Config) { self.meta = meta; self.config = config }
}

/// The pure parts of settings sync: what is shared, what to do on a change, and backups.
public enum SettingsSync {
    public static let fileName = "Dockman-settings.json"
    public static let keepBackups = 5

    public enum Decision: Equatable, Sendable { case ignore, apply, write }

    /// Only the shared part: display/Space bindings and this Mac's own global switches are left out.
    public static func shared(_ config: Config) -> Config {
        var c = config
        let strip = { (d: DockModel) -> DockModel in var d = d; d.binding = Binding(); d.enabled = true; return d }   // on/off is per Mac (Replace/Keep mode)
        c.docks = c.docks.map(strip)
        // A saved profile's on/off is part of what was saved: only its bindings are per Mac.
        c.profiles = c.profiles.map { Profile(name: $0.name, docks: $0.docks.map { var d = $0; d.binding = Binding(); return d }) }
        var g = GlobalSettings()
        g.access = config.global.access
        g.access.dwellClick = AccessPrefs().dwellClick   // per Mac: synced dwell-click could open items on hover
        g.shortcuts = config.global.shortcuts
        c.global = g
        return c
    }

    public static func hash(_ config: Config) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(shared(config))) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// What to do with the folder's copy. `localModified` is when the shared settings last
    /// changed on this Mac; `lastHash` is the copy we last applied or wrote (nil: never synced).
    public static func decide(localHash: String, localModified: Date, remote: SyncEnvelope.Meta?,
                              remoteHash: String?, lastHash: String?, deviceID: String) -> Decision {
        guard let remote, let remoteHash else { return .write }
        if remoteHash == localHash { return .ignore }
        // Already seen (or our own write): only local changes are new, so publish them.
        if remoteHash == lastHash || remote.deviceID == deviceID { return .write }
        if remote.schemaVersion > Config.currentSchemaVersion { return .ignore }   // newer app; don't clobber either way
        // A Mac joining sync takes the folder copy; so does one with no edits since its last sync.
        if lastHash == nil || localHash == lastHash { return .apply }
        return remote.modified > localModified ? .apply : .write
    }

    /// A folder copy with no Docks never replaces a Mac that has some (a wiped or broken install).
    public static func isSafeToApply(remote: Config, over local: Config) -> Bool {
        !(remote.docks.isEmpty && !local.docks.isEmpty)
    }

    /// The remote settings merged into this Mac's config.
    public static func merge(remote: Config, into local: Config) -> Config {
        var merged = remote
        // Space/display UUIDs differ per Mac: a Dock both Macs know keeps this Mac's binding,
        // a new one starts unbound here.
        let all = local.docks + local.profiles.flatMap(\.docks)
        let localByID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // On/off comes only from Docks live here; a copy saved in a profile says nothing about this Mac's mode.
        let liveByID = Dictionary(local.docks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Only a mirror that stays live and on counts: a remote live Dock whose `enabled` comes from this Mac.
        let hasMirror = remote.docks.contains { r in liveByID[r.id].map { $0.mirrorsSystemDock && $0.enabled } ?? false }
        let keep = { (d: DockModel, live: Bool) -> DockModel in
            var d = d
            d.binding = localByID[d.id]?.binding ?? Binding()
            guard live else { return d }   // profile Docks stay as synced until switched to
            if let l = liveByID[d.id] { d.enabled = l.enabled }   // per Mac: Replace/Keep decides which live Docks are on
            else if d.mirrorsSystemDock { d.enabled = local.global.mode == .replace && !hasMirror }
            else if local.global.mode == .replace { d.enabled = false }   // Replace shows one Dock; Keep brings it back
            return d
        }
        merged.docks = remote.docks.map { keep($0, true) }
        // Replace needs a Dock on: keep this Mac's own mirror when the folder's Docks leave none.
        if local.global.mode == .replace, !merged.docks.contains(where: \.enabled),
           let own = local.docks.first(where: { $0.mirrorsSystemDock && $0.enabled }) {
            merged.docks.insert(own, at: 0)
        }
        merged.profiles = remote.profiles.map { Profile(name: $0.name, docks: $0.docks.map { keep($0, false) }) }
        merged.global = local.global
        if local.global.mode == .replace {   // setMode(.addOn) turns these back on, as for Docks Replace paused here
            merged.global.pausedByReplace += merged.docks.filter { liveByID[$0.id] == nil && !$0.mirrorsSystemDock }.map(\.id)
        }
        merged.global.access = remote.global.access
        merged.global.access.dwellClick = local.global.access.dwellClick
        merged.global.shortcuts = remote.global.shortcuts
        return merged
    }

    // MARK: Backups

    public static func backupName(device: String, date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss"
        let safe = device.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return "Dockman-settings-\(safe)-\(f.string(from: date)).json"
    }

    /// Backup file names to delete so only the newest `keep` remain (newest by the name's timestamp).
    public static func backupsToPrune(_ names: [String], keep: Int = keepBackups) -> [String] {
        let backups = names.filter { $0.hasPrefix("Dockman-settings-") && $0.hasSuffix(".json") }
        let stamp = { (n: String) in String(n.dropLast(5).split(separator: "-").last ?? "") }
        return Array(backups.sorted { stamp($0) > stamp($1) }.dropFirst(keep))
    }
}
