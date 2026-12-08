import Foundation

/// Per-Dock options added after the first release. Kept in one tolerant struct so older
/// configs load and the main model file stays small.
public struct DockExtras: Codable, Equatable, Sendable {
    /// What a middle click (or a three-finger tap mapped to it) on a running app does.
    public enum MiddleClick: String, Codable, CaseIterable, Sendable { case newWindow, hide, quit, none }
    /// What opens an app's window previews.
    public enum PreviewTrigger: String, Codable, CaseIterable, Sendable { case hover, longPress, optionClick }

    public static let spreadRange: ClosedRange<Double> = 1...4

    /// How many icon widths either side of the pointer grow when magnifying.
    public var magnifySpread: Double = 2
    public var middleClick: MiddleClick = .newWindow
    /// One indicator dot per open window (up to three) instead of one per app.
    public var dotPerWindow = false
    /// Unpinned running apps fold into one "Open Apps" stack instead of one icon each.
    public var groupRunningApps = false
    public var previewTrigger: PreviewTrigger = .hover
    /// Corner marks for apps that need you: not responding, or a meeting starting soon.
    public var smartBadges = true
    /// A Dock floating above its edge drops flush (square corners) while a window touches it.
    public var attachWhenTouched = false
    /// Trackpad gestures: swipe on an app icon (up: its windows, down: hide), pinch the Dock for all apps.
    public var iconSwipes = false
    /// A floating Dock sits on the desktop, behind app windows, like a widget.
    public var behindWindows = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case magnifySpread, middleClick, dotPerWindow, groupRunningApps, previewTrigger, smartBadges
        case attachWhenTouched, iconSwipes, behindWindows
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let spread = (try? c.decodeIfPresent(Double.self, forKey: .magnifySpread)) ?? 2
        magnifySpread = min(max(spread, Self.spreadRange.lowerBound), Self.spreadRange.upperBound)
        middleClick = (try? c.decodeIfPresent(MiddleClick.self, forKey: .middleClick)) ?? .newWindow
        dotPerWindow = (try? c.decodeIfPresent(Bool.self, forKey: .dotPerWindow)) ?? false
        groupRunningApps = (try? c.decodeIfPresent(Bool.self, forKey: .groupRunningApps)) ?? false
        previewTrigger = (try? c.decodeIfPresent(PreviewTrigger.self, forKey: .previewTrigger)) ?? .hover
        smartBadges = (try? c.decodeIfPresent(Bool.self, forKey: .smartBadges)) ?? true
        attachWhenTouched = (try? c.decodeIfPresent(Bool.self, forKey: .attachWhenTouched)) ?? false
        iconSwipes = (try? c.decodeIfPresent(Bool.self, forKey: .iconSwipes)) ?? false
        behindWindows = (try? c.decodeIfPresent(Bool.self, forKey: .behindWindows)) ?? false
    }
}

public extension DockExtras.MiddleClick {
    var title: String {
        switch self {
        case .newWindow: "Open a new window"
        case .hide: "Hide the app"
        case .quit: "Quit the app"
        case .none: "Nothing"
        }
    }
}

public extension DockExtras.PreviewTrigger {
    var title: String {
        switch self {
        case .hover: "On Hover"
        case .longPress: "Long Press"
        case .optionClick: "⌥-Click"
        }
    }
}
