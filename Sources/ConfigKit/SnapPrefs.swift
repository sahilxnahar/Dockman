import Foundation

/// Snap layouts: drag a window's title bar to the top edge of a display to pick a layout.
/// One per Mac, kept in UserDefaults like `TrayPrefs`. Off by default.
public struct SnapPrefs: Codable, Equatable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool = false) { self.enabled = enabled }

    private enum CodingKeys: String, CodingKey { case enabled }

    // Lenient: a missing or broken value falls back to off.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false)
    }

    public static let defaultsKey = "snapLayouts"
    /// Posted after `save`, so the drag watcher can start or stop.
    public static let changed = Notification.Name("xyz.waqas.dockman.snapPrefsChanged")

    public static func load(from defaults: UserDefaults = .standard) -> SnapPrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(SnapPrefs.self, from: $0) } ?? SnapPrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
