import Foundation

/// "Dim background windows": a black haze over every window except the front one. Kept in
/// UserDefaults (not the Dock config) since it is one per Mac, not per Dock.
public struct DimPrefs: Codable, Equatable, Sendable {
    public static let opacityRange: ClosedRange<Double> = 0.05...0.7
    public var enabled: Bool
    /// Strength of the haze, 0.05–0.7.
    public var opacity: Double
    /// Also dim displays that don't hold the front window.
    public var dimOtherDisplays: Bool

    public init(enabled: Bool = false, opacity: Double = 0.3, dimOtherDisplays: Bool = true) {
        self.enabled = enabled
        self.opacity = min(max(opacity, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
        self.dimOtherDisplays = dimOtherDisplays
    }

    private enum CodingKeys: String, CodingKey { case enabled, opacity, dimOtherDisplays }

    // Lenient, like the rest of the config: unknown or missing values fall back.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false,
                  opacity: (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? 0.3,
                  dimOtherDisplays: (try? c.decodeIfPresent(Bool.self, forKey: .dimOtherDisplays)) ?? true)
    }

    public static let defaultsKey = "dimBackground"
    /// Posted after `save`, so the dimmer picks up the new settings.
    public static let changed = Notification.Name("xyz.waqas.dockman.dimPrefsChanged")

    public static func load(from defaults: UserDefaults = .standard) -> DimPrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(DimPrefs.self, from: $0) } ?? DimPrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
