import Foundation

/// "Resize side-by-side windows together". One per Mac, so kept in UserDefaults like `TrayPrefs`.
public struct TiledResizePrefs: Codable, Equatable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool = false) { self.enabled = enabled }

    private enum CodingKeys: String, CodingKey { case enabled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false)
    }

    public static let defaultsKey = "tiledResize"
    public static let changed = Notification.Name("xyz.waqas.dockman.tiledResizePrefsChanged")

    public static func load(from defaults: UserDefaults = .standard) -> TiledResizePrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(TiledResizePrefs.self, from: $0) } ?? TiledResizePrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
