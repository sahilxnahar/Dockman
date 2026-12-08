import Foundation

/// How a Dock shows running apps: as icons, or as a taskbar of labelled window chips.
public struct TaskbarPrefs: Codable, Equatable, Sendable {
    public enum Show: String, Codable, Sendable, CaseIterable { case icons, taskbar }
    public var show: Show
    /// Every chip gets this width (points), shrunk equally when the Dock runs out of room.
    public var chipWidth: Double
    /// One chip per app with a window count, instead of one chip per window.
    public var groupByApp: Bool
    /// Only windows on the current desktop (Space); otherwise other desktops' windows show too, dimmed.
    public var currentDesktopOnly: Bool

    public static let widthRange: ClosedRange<Double> = 80...320
    public static let defaultChipWidth: Double = 180

    public init(show: Show = .icons, chipWidth: Double = TaskbarPrefs.defaultChipWidth, groupByApp: Bool = false,
                currentDesktopOnly: Bool = false) {
        self.show = show
        self.chipWidth = Appearance.clamp(chipWidth, Self.widthRange.lowerBound, Self.widthRange.upperBound)
        self.groupByApp = groupByApp
        self.currentDesktopOnly = currentDesktopOnly
    }

    private enum CodingKeys: String, CodingKey { case show, chipWidth, groupByApp, currentDesktopOnly }

    // Lenient, like the rest of the config: unknown or missing values fall back.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(show: (try? c.decodeIfPresent(Show.self, forKey: .show)) ?? .icons,
                  chipWidth: (try? c.decodeIfPresent(Double.self, forKey: .chipWidth)) ?? Self.defaultChipWidth,
                  groupByApp: (try? c.decodeIfPresent(Bool.self, forKey: .groupByApp)) ?? false,
                  currentDesktopOnly: (try? c.decodeIfPresent(Bool.self, forKey: .currentDesktopOnly)) ?? false)
    }
}
