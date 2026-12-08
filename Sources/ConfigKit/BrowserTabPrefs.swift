import Foundation

/// Browser tabs listed under each window in the window preview. Off by default, since the first
/// use asks for Automation permission per browser. Kept in UserDefaults: one setting per Mac.
public struct BrowserTabPrefs: Codable, Equatable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool = false) { self.enabled = enabled }

    public static let defaultsKey = "browserTabsInPreviews"

    public static func load(from defaults: UserDefaults = .standard) -> BrowserTabPrefs {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(BrowserTabPrefs.self, from: $0) } ?? BrowserTabPrefs()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
