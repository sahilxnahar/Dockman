import Foundation
import ConfigKit

/// App copies with arguments that this Mac made or approved. Kept in UserDefaults, not
/// config.json, so a shared or imported Dock can't mark its own launches as trusted.
public enum TrustedLaunches {
    static var defaults = UserDefaults.standard
    static let key = "trustedLaunches"

    static func fingerprint(_ action: DockAction) -> String {
        ([action.value] + (action.arguments ?? [])).joined(separator: "\u{0}")
    }
    public static func contains(_ action: DockAction) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(fingerprint(action))
    }
    public static func add(_ action: DockAction) {
        var all = defaults.stringArray(forKey: key) ?? []
        guard !all.contains(fingerprint(action)) else { return }
        all.append(fingerprint(action))
        defaults.set(Array(all.suffix(200)), forKey: key)
    }
}
