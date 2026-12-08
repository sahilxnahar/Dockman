import Foundation

/// The file tray that slides in at a screen edge while files are dragged. Kept in UserDefaults
/// (not the Dock config) since it is one per Mac, not per Dock.
public struct TrayPrefs: Codable, Equatable, Sendable {
    public enum Edge: String, Codable, Sendable, CaseIterable { case left, right }
    public var enabled: Bool
    public var edge: Edge
    /// Also open when the pointer rests at the edge for a second, without a drag.
    public var showOnHover: Bool

    public init(enabled: Bool = false, edge: Edge = .right, showOnHover: Bool = false) {
        self.enabled = enabled
        self.edge = edge
        self.showOnHover = showOnHover
    }

    private enum CodingKeys: String, CodingKey { case enabled, edge, showOnHover }

    // Lenient, like the rest of the config: unknown or missing values fall back.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false,
                  edge: (try? c.decodeIfPresent(Edge.self, forKey: .edge)) ?? .right,
                  showOnHover: (try? c.decodeIfPresent(Bool.self, forKey: .showOnHover)) ?? false)
    }

    public static let defaultsKey = "fileTray"
    /// Posted after `save`, so the app can restart the tray with the new settings.
    public static let changed = Notification.Name("xyz.waqas.dockman.trayPrefsChanged")

    public static func load(from defaults: UserDefaults = .standard) -> TrayPrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(TrayPrefs.self, from: $0) } ?? TrayPrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
