import Foundation
import CoreGraphics

/// Window-management options that belong to the Mac, not to a Dock: kept in UserDefaults like `TrayPrefs`.
public struct WorkspacePrefs: Codable, Equatable, Sendable {
    /// Put windows back where they were when a display arrangement seen before returns.
    public var restoreLayouts: Bool

    public init(restoreLayouts: Bool = false) { self.restoreLayouts = restoreLayouts }

    private enum CodingKeys: String, CodingKey { case restoreLayouts }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(restoreLayouts: (try? c.decodeIfPresent(Bool.self, forKey: .restoreLayouts)) ?? false)
    }

    public static let defaultsKey = "workspace"
    public static let changed = Notification.Name("xyz.waqas.dockman.workspacePrefsChanged")

    public static func load(from defaults: UserDefaults = .standard) -> WorkspacePrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(WorkspacePrefs.self, from: $0) } ?? WorkspacePrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}


/// Display-change counter shared by the main thread and the snapshot queue. A snapshot read under an
/// older generation, or whose display arrangement no longer matches, is dropped, so windows piled up by a
/// display change never land in a layout.
public final class LayoutGeneration: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()

    public init() {}

    public var current: Int { lock.lock(); defer { lock.unlock() }; return value }
    public func bump() { lock.lock(); value += 1; lock.unlock() }

    public func accepts(_ generation: Int, fingerprint: String, now: String) -> Bool {
        generation == current && fingerprint == now
    }
}

/// Window frames saved per display arrangement, most recent first and capped. Frames are in
/// Accessibility coordinates (origin top-left of the primary display), the same space as `CGDisplayBounds`.
/// A save merges into the arrangement's layout, so a window that could not be read that time (hung app,
/// app briefly quit, minimised) keeps its last good place until it goes unseen for `maxAge`.
public struct WindowLayouts: Codable, Equatable, Sendable {
    /// One window's place. `index` is its position among its app's windows (front to back); `windowID`
    /// (the window server's id) tells same-titled windows apart but does not survive an app relaunch.
    public struct Entry: Codable, Equatable, Sendable {
        public var bundleID: String
        public var title: String
        public var index: Int
        public var windowID: UInt32?
        public var frame: CGRect
        public var lastSeen: Date

        public init(bundleID: String, title: String, index: Int, windowID: UInt32? = nil,
                    frame: CGRect, lastSeen: Date = Date()) {
            self.bundleID = bundleID; self.title = title; self.index = index
            self.windowID = windowID; self.frame = frame; self.lastSeen = lastSeen
        }

        private enum CodingKeys: String, CodingKey { case bundleID, title, index, windowID, frame, lastSeen }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(bundleID: try c.decode(String.self, forKey: .bundleID),
                      title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
                      index: try c.decodeIfPresent(Int.self, forKey: .index) ?? 0,
                      windowID: try? c.decodeIfPresent(UInt32.self, forKey: .windowID),
                      frame: try c.decode(CGRect.self, forKey: .frame),
                      lastSeen: (try? c.decodeIfPresent(Date.self, forKey: .lastSeen)) ?? Date())
        }
    }

    public struct Layout: Codable, Equatable, Sendable {
        public var fingerprint: String
        public var entries: [Entry]

        public init(fingerprint: String, entries: [Entry]) { self.fingerprint = fingerprint; self.entries = entries }

        private enum CodingKeys: String, CodingKey { case fingerprint, entries, frames }

        /// Also reads the old format: `frames` keyed "bundle|title|n", with no last-seen time.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            fingerprint = try c.decode(String.self, forKey: .fingerprint)
            if let entries = try c.decodeIfPresent([Entry].self, forKey: .entries) {
                self.entries = entries
            } else {
                let frames = try c.decodeIfPresent([String: CGRect].self, forKey: .frames) ?? [:]
                entries = frames.compactMap { WindowLayouts.legacyEntry(key: $0.key, frame: $0.value) }
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(fingerprint, forKey: .fingerprint)
            try c.encode(entries, forKey: .entries)
        }
    }

    public static let cap = 5
    public static let entryCap = 200
    public static let maxAge: TimeInterval = 7 * 24 * 3600
    public private(set) var layouts: [Layout] = []

    public init() {}

    /// Merge the windows just read into `fingerprint`'s layout and move it to the front. Entries unseen
    /// for `maxAge` go, and past `entryCap` the least recently seen go first.
    public mutating func save(_ seen: [Entry], for fingerprint: String, now: Date = Date()) {
        var entries = (self.entries(for: fingerprint) ?? []).filter { now.timeIntervalSince($0.lastSeen) < Self.maxAge }
        for (window, match) in zip(seen, Self.match(seen, to: entries)) {
            var e = window
            e.lastSeen = now
            if let match { entries[match] = e } else { entries.append(e) }
        }
        if entries.count > Self.entryCap {
            entries = Array(entries.sorted { $0.lastSeen > $1.lastSeen }.prefix(Self.entryCap))
        }
        layouts.removeAll { $0.fingerprint == fingerprint }
        layouts.insert(Layout(fingerprint: fingerprint, entries: entries), at: 0)
        if layouts.count > Self.cap { layouts.removeLast(layouts.count - Self.cap) }
    }

    public func entries(for fingerprint: String) -> [Entry]? {
        layouts.first { $0.fingerprint == fingerprint }?.entries
    }

    /// The same set of displays in the same places gives the same string, in any order.
    public static func fingerprint(_ displays: [(uuid: String, frame: CGRect)]) -> String {
        displays.map { d in
            let f = d.frame.integral
            return "\(d.uuid)@\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))"
        }.sorted().joined(separator: "|")
    }

    /// For each window, the index of its entry in `saved`: same window id first, then same app and
    /// title (nearest index wins), then same app and index. Each saved entry is used at most once.
    public static func match(_ windows: [Entry], to saved: [Entry]) -> [Int?] {
        var result = [Int?](repeating: nil, count: windows.count)
        var used = Set<Int>()
        func pass(_ fits: (Entry, Entry) -> Bool, rank: (Entry, Entry) -> Int = { _, _ in 0 }) {
            for (i, w) in windows.enumerated() where result[i] == nil {
                let best = saved.indices.filter { !used.contains($0) && fits(w, saved[$0]) }
                    .min { rank(w, saved[$0]) < rank(w, saved[$1]) }
                if let best { result[i] = best; used.insert(best) }
            }
        }
        pass { $0.windowID != nil && $0.windowID == $1.windowID && $0.bundleID == $1.bundleID }
        pass({ $0.bundleID == $1.bundleID && $0.title == $1.title }, rank: { abs($0.index - $1.index) })
        pass { $0.bundleID == $1.bundleID && $0.index == $1.index }
        return result
    }

    /// Frames to put back, by index into `now`: windows still open, not already in place, and still where
    /// they were when the displays changed (a window the user has moved since then is left alone).
    public static func restorePlan(saved: [Entry], atChange: [Entry], now: [Entry],
                                   tolerance: CGFloat = 2) -> [Int: CGRect] {
        func near(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
                && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
        }
        let targets = match(now, to: saved), befores = match(now, to: atChange)
        var plan: [Int: CGRect] = [:]
        for (i, current) in now.enumerated() {
            guard let t = targets[i], let b = befores[i],
                  near(current.frame, atChange[b].frame), !near(current.frame, saved[t].frame) else { continue }
            plan[i] = saved[t].frame
        }
        return plan
    }

    /// An old "bundle|title|n" key (n counted same-titled windows), seen now so it ages out normally.
    static func legacyEntry(key: String, frame: CGRect) -> Entry? {
        guard let first = key.firstIndex(of: "|"), let last = key.lastIndex(of: "|"), first < last,
              let n = Int(key[key.index(after: last)...]) else { return nil }
        return Entry(bundleID: String(key[..<first]), title: String(key[key.index(after: first)..<last]),
                     index: n, frame: frame)
    }

    public static func load(from url: URL) -> WindowLayouts {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(WindowLayouts.self, from: $0) } ?? WindowLayouts()
    }

    public func write(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
