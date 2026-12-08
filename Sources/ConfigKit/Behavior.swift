import Foundation

/// Behavioral options for a Dock (docs/04 §4.5).
public struct Behavior: Codable, Equatable, Sendable {
    /// Show the Dock even on native-fullscreen Spaces (default: hide there).
    public var showOverFullscreen: Bool
    /// Hide the Dock off the screen edge until the cursor approaches it.
    public var autoHide: Bool
    /// When an app is clicked, move its window onto this Dock's screen (needs Accessibility).
    public var summonWindows: Bool
    /// Seconds the cursor must rest at the screen edge before an auto-hidden Dock appears.
    public var revealDelay: Double
    /// Folded down to a single button; click it to expand.
    public var collapsed: Bool
    /// ⌃⌥ + this digit (1–9) shows/hides the Dock from anywhere; nil = no shortcut.
    public var hotkeyDigit: Int?
    /// Show window thumbnails when the pointer rests on a running app's icon.
    public var windowPreviews: Bool
    public var taskbar = TaskbarPrefs()   // running apps as icons or as window chips
    public var hiding = HidePrefs()       // when an auto-hide Dock hides, how long it waits, how it's revealed
    public var extras = DockExtras()      // later per-Dock options (magnification spread, middle-click, …)

    public init(showOverFullscreen: Bool = false, autoHide: Bool = false, summonWindows: Bool = false,
                revealDelay: Double = 0, collapsed: Bool = false, hotkeyDigit: Int? = nil, windowPreviews: Bool = true) {
        self.windowPreviews = windowPreviews
        self.showOverFullscreen = showOverFullscreen
        self.autoHide = autoHide
        self.summonWindows = summonWindows
        self.revealDelay = revealDelay
        self.collapsed = collapsed
        self.hotkeyDigit = hotkeyDigit
    }

    private enum CodingKeys: String, CodingKey {
        case showOverFullscreen, autoHide, summonWindows, revealDelay, collapsed, hotkeyDigit, windowPreviews, taskbar, hiding, extras
    }

    // Tolerant decode so older configs (without newer fields) still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showOverFullscreen = try c.decodeIfPresent(Bool.self, forKey: .showOverFullscreen) ?? false
        autoHide = try c.decodeIfPresent(Bool.self, forKey: .autoHide) ?? false
        summonWindows = try c.decodeIfPresent(Bool.self, forKey: .summonWindows) ?? false
        revealDelay = min(max(try c.decodeIfPresent(Double.self, forKey: .revealDelay) ?? 0, 0), 2)
        collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        hotkeyDigit = (try c.decodeIfPresent(Int.self, forKey: .hotkeyDigit)).flatMap { (1...9).contains($0) ? $0 : nil }
        windowPreviews = try c.decodeIfPresent(Bool.self, forKey: .windowPreviews) ?? true
        taskbar = (try? c.decodeIfPresent(TaskbarPrefs.self, forKey: .taskbar)) ?? TaskbarPrefs()
        hiding = (try? c.decodeIfPresent(HidePrefs.self, forKey: .hiding)) ?? HidePrefs()
        extras = (try? c.decodeIfPresent(DockExtras.self, forKey: .extras)) ?? DockExtras()
    }
}

/// How an auto-hide Dock hides. `always` is the classic auto-hide; the others keep the Dock
/// showing until a window gets in its way ("intellihide", as Dash to Dock and Plank call it).
public struct HidePrefs: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case always       // hidden unless the cursor is at the edge
        case anyWindow    // hidden while any window touches the Dock
        case focusedApp   // hidden while the front app's window touches the Dock
        case maximized    // hidden while a window filling the display touches the Dock
    }
    /// A screen corner that also reveals the hidden Dock, like a hot corner.
    public enum RevealCorner: String, Codable, CaseIterable, Sendable {
        case none, topLeft, topRight, bottomLeft, bottomRight
        public var title: String {
            switch self {
            case .none: return "None"
            case .topLeft: return "Top Left"
            case .topRight: return "Top Right"
            case .bottomLeft: return "Bottom Left"
            case .bottomRight: return "Bottom Right"
            }
        }
    }
    public static let hideDelayRange: ClosedRange<Double> = 0...2

    public var mode: Mode = .always
    /// Seconds after the cursor leaves before the Dock hides.
    public var hideDelay: Double = 0.45
    /// Reveal only after pushing against the screen edge, so passing to the next display doesn't.
    public var pressure = false
    public var revealCorner: RevealCorner = .none

    public init(mode: Mode = .always, hideDelay: Double = 0.45, pressure: Bool = false,
                revealCorner: RevealCorner = .none) {
        self.mode = mode; self.hideDelay = hideDelay; self.pressure = pressure; self.revealCorner = revealCorner
    }

    private enum CodingKeys: String, CodingKey { case mode, hideDelay, pressure, revealCorner }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decodeIfPresent(Mode.self, forKey: .mode)) ?? .always
        let delay = (try? c.decodeIfPresent(Double.self, forKey: .hideDelay)) ?? 0.45
        hideDelay = min(max(delay, Self.hideDelayRange.lowerBound), Self.hideDelayRange.upperBound)
        pressure = (try? c.decodeIfPresent(Bool.self, forKey: .pressure)) ?? false
        revealCorner = (try? c.decodeIfPresent(RevealCorner.self, forKey: .revealCorner)) ?? .none
    }
}
