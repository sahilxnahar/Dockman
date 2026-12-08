import Foundation

/// When a Dock item shows (Bartender-style "show only when"). Absent = always.
/// Wi-Fi network name is left out: macOS 14+ only reveals the SSID with Location access.
public enum ItemCondition: String, Codable, CaseIterable, Sendable {
    case onBattery, onPower, vpnOn, inMeeting

    public var title: String {
        switch self {
        case .onBattery: return "On Battery"
        case .onPower:   return "On Power Adapter"
        case .vpnOn:     return "VPN Connected"
        case .inMeeting: return "In a Meeting"
        }
    }
}

extension DockItem {
    /// Stable key for per-item settings; nil for items that can't carry one.
    /// Actions include label and arguments so two copies of one app/URL stay apart.
    /// Identical widgets, and groups with the same name, share one condition (acceptable:
    /// they look the same, so showing/hiding them together is what the user expects).
    /// Older "action:<value>" keys no longer match and are pruned on the next edit.
    public var conditionKey: String? {
        switch self {
        case .app(let p, _), .file(let p, _), .folder(let p, _, _): return p
        case .action(let a):
            return "action:" + ([a.value, a.label ?? ""] + (a.arguments ?? [])).joined(separator: "\u{1F}")
        case .widget(let w): return "widget:" + w.rawValue
        case .appGroup(let name, _): return "group:" + name
        case .spacer, .separator, .runningAppsZone: return nil
        }
    }
}

extension ItemCondition {
    /// Lenient read: conditions this build doesn't know (from a newer one) are kept raw,
    /// so saving doesn't delete them (like `DockModel.unreadItems`).
    static func split(_ raw: [String: String]??) -> (known: [String: ItemCondition], unknown: [String: String]) {
        let all = (raw ?? nil) ?? [:]
        return (all.compactMapValues(ItemCondition.init(rawValue:)),
                all.filter { ItemCondition(rawValue: $0.value) == nil })
    }

    static func merged(_ known: [String: ItemCondition], _ unknown: [String: String]) -> [String: String] {
        unknown.merging(known.mapValues(\.rawValue)) { _, new in new }
    }
}

extension DockModel {
    /// Drops conditions whose item is gone, so re-adding it later doesn't make it vanish.
    public mutating func pruneItemConditions() {
        let keys = Set(items.compactMap(\.conditionKey))
        itemConditions = itemConditions.filter { keys.contains($0.key) }
    }
}
