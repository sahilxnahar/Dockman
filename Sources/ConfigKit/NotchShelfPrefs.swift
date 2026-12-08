import Foundation

/// The notch shelf: hovering (or dragging files onto) the camera notch grows it into a small
/// black panel with the Shelf and a clock/battery/next-event row. One per Mac, so UserDefaults.
public struct NotchShelfPrefs: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Also use a 200×32 hotspot at the top centre of displays that have no notch.
    public var showWithoutNotch: Bool

    public init(enabled: Bool = false, showWithoutNotch: Bool = false) {
        self.enabled = enabled
        self.showWithoutNotch = showWithoutNotch
    }

    private enum CodingKeys: String, CodingKey { case enabled, showWithoutNotch }

    // Lenient, like the rest of the config: unknown or missing values fall back.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false,
                  showWithoutNotch: (try? c.decodeIfPresent(Bool.self, forKey: .showWithoutNotch)) ?? false)
    }

    public static let defaultsKey = "notchShelf"
    /// Posted after `save`, so the app can restart the shelf with the new settings.
    public static let changed = Notification.Name("xyz.waqas.dockman.notchShelfPrefsChanged")

    public static func load(from defaults: UserDefaults = .standard) -> NotchShelfPrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(NotchShelfPrefs.self, from: $0) } ?? NotchShelfPrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
