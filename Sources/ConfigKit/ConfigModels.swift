import Foundation

/// Composite key identifying a Space across sessions (docs/02 §5). Resolved in
/// order uuid → id → ordinal so a binding survives Space-ID churn.
public struct SpaceRef: Codable, Equatable, Sendable {
    public var spaceUUID: String?
    public var spaceID: UInt64?
    public var displayUUID: String?
    public var ordinalIndex: Int?

    public init(spaceUUID: String? = nil, spaceID: UInt64? = nil,
                displayUUID: String? = nil, ordinalIndex: Int? = nil) {
        self.spaceUUID = spaceUUID
        self.spaceID = spaceID
        self.displayUUID = displayUUID
        self.ordinalIndex = ordinalIndex
    }
}

/// Where a Dock appears.
public struct Binding: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case spaces      // pinned to specific Space(s)
        case allSpaces   // visible on every desktop (public canJoinAllSpaces path)
    }
    public var mode: Mode
    public var spaces: [SpaceRef]      // used when mode == .spaces
    public var displayUUIDs: [String]  // empty == all displays

    public init(mode: Mode = .spaces, spaces: [SpaceRef] = [], displayUUIDs: [String] = []) {
        self.mode = mode
        self.spaces = spaces
        self.displayUUIDs = displayUUIDs
    }

    public static let allSpaces = Binding(mode: .allSpaces)
}

/// Visual configuration of a Dock.
public struct Appearance: Codable, Equatable, Sendable {
    public enum Edge: String, Codable, Sendable {
        case bottom, top, left, right
        /// Left/right docks lay their items out vertically.
        public var isVertical: Bool { self == .left || self == .right }
    }
    /// Background treatment (docs/04 §3.1).
    public enum Style: String, Codable, Sendable {
        case liquidGlass   // macOS 26 NSGlassEffectView (falls back to classic)
        case classic       // frosted NSVisualEffectView
        case solid         // opaque tinted slab
        case minimal       // no background slab, icons only

        public var displayName: String {
            switch self {
            case .liquidGlass: return "Liquid Glass"
            case .classic:     return "Classic"
            case .solid:       return "Solid"
            case .minimal:     return "Minimal"
            }
        }
    }
    public var edge: Edge
    public var iconSize: Double
    public var style: Style
    public var tintHex: String?
    /// When true, icons grow with cursor distance (classic Dock magnification),
    /// popping above the bar. Off by default.
    public var magnification: Bool
    /// Peak zoom factor under the cursor when magnification is on (1.0 = no growth).
    public var magnificationScale: Double
    /// Inner margin between the icons and the bar's slab edge, in points.
    public var padding: Double
    /// Gap between the bar and its screen edge, in points (0 = flush).
    public var edgeGap: Double
    /// Rounding of the bar's corners, in points.
    public var cornerRadius: Double
    /// Opacity of the background slab (0.2–1); icons stay fully opaque.
    public var backgroundOpacity: Double
    /// Floating island: placed anywhere on screen (drag its background) instead of at
    /// an edge. `edge` still decides row vs column and which side labels/popovers open.
    public var floating: Bool
    /// Floating position as fractions (0–1) of the free space on the display.
    public var floatX: Double
    public var floatY: Double
    /// Where along its edge the Dock sits (e.g. bottom + start = bottom-left).
    public enum Alignment: String, Codable, Sendable, CaseIterable { case start, center, end }
    public var alignment: Alignment
    /// Freeze the layout: no window dragging (floating) and no item reordering.
    public var locked: Bool
    /// Rows (columns on a side dock), 1–4.
    public var rows: Int
    /// Motion: what hovering and launching look like, and how fast (0.5 = slow, 2 = quick).
    public enum HoverEffect: String, Codable, Sendable, CaseIterable { case grow, lift, glow, none }
    public enum LaunchEffect: String, Codable, Sendable, CaseIterable { case bounce, pulse, none }
    public var hoverEffect: HoverEffect
    public var launchEffect: LaunchEffect
    public var motionSpeed: Double
    /// Your own background, drawn instead of `style`'s slab (nil = the style's look).
    public enum Fill: String, Codable, Sendable, CaseIterable { case color, gradient, image }
    public var fill: Fill?
    /// "#RRGGBB" colours: the solid colour, or the gradient's start and end.
    public var fillHex: String?
    public var fillHex2: String?
    /// Gradient direction in degrees, 0 = left to right, 90 = bottom to top.
    public var gradientAngle: Double
    public var imagePath: String?

    public static let defaultCornerRadius: Double = 18
    public static let defaultPadding: Double = 10
    public static let defaultEdgeGap: Double = 16
    public static let defaultMagnificationScale: Double = 1.6

    public init(edge: Edge = .bottom, iconSize: Double = 52, style: Style = .classic,
                tintHex: String? = nil, magnification: Bool = false,
                magnificationScale: Double = Appearance.defaultMagnificationScale,
                padding: Double = Appearance.defaultPadding,
                edgeGap: Double = Appearance.defaultEdgeGap,
                cornerRadius: Double = Appearance.defaultCornerRadius, backgroundOpacity: Double = 1) {
        self.edge = edge
        self.iconSize = iconSize
        self.style = style
        self.tintHex = tintHex
        self.magnification = magnification
        self.magnificationScale = magnificationScale
        self.padding = padding
        self.edgeGap = edgeGap
        self.cornerRadius = cornerRadius
        self.backgroundOpacity = backgroundOpacity
        floating = false
        floatX = 0.5
        floatY = 0.3
        alignment = .center
        locked = false
        rows = 1
        hoverEffect = .grow
        launchEffect = .bounce
        motionSpeed = 1
        gradientAngle = 0
    }

    private enum CodingKeys: String, CodingKey {
        case edge, iconSize, style, tintHex, magnification, magnificationScale, padding, edgeGap
        case cornerRadius, backgroundOpacity, floating, floatX, floatY, alignment, locked, rows
        case hoverEffect, launchEffect, motionSpeed
        case fill, fillHex, fillHex2, gradientAngle, imagePath
    }

    // Tolerant decode so configs written before newer fields existed keep the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown values fall back and sizes are clamped, so a bad or hostile file can't
        // crash Dockman on every launch.
        edge = (try? c.decodeIfPresent(Edge.self, forKey: .edge)) ?? .bottom
        iconSize = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? 52, 16, 256)
        style = (try? c.decodeIfPresent(Style.self, forKey: .style)) ?? .classic
        tintHex = try c.decodeIfPresent(String.self, forKey: .tintHex)
        magnification = try c.decodeIfPresent(Bool.self, forKey: .magnification) ?? false
        magnificationScale = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .magnificationScale)
            ?? Appearance.defaultMagnificationScale, 1, 3)
        padding = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .padding) ?? Appearance.defaultPadding, 0, 64)
        edgeGap = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .edgeGap) ?? Appearance.defaultEdgeGap, 0, 400)
        cornerRadius = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .cornerRadius)
            ?? Appearance.defaultCornerRadius, 0, 128)
        backgroundOpacity = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? 1, 0, 1)
        floating = try c.decodeIfPresent(Bool.self, forKey: .floating) ?? false
        floatX = min(max(try c.decodeIfPresent(Double.self, forKey: .floatX) ?? 0.5, 0), 1)
        floatY = min(max(try c.decodeIfPresent(Double.self, forKey: .floatY) ?? 0.3, 0), 1)
        alignment = (try? c.decodeIfPresent(Alignment.self, forKey: .alignment)) ?? .center
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        rows = min(max(try c.decodeIfPresent(Int.self, forKey: .rows) ?? 1, 1), 4)
        hoverEffect = (try? c.decodeIfPresent(HoverEffect.self, forKey: .hoverEffect)) ?? .grow
        launchEffect = (try? c.decodeIfPresent(LaunchEffect.self, forKey: .launchEffect)) ?? .bounce
        motionSpeed = min(max(try c.decodeIfPresent(Double.self, forKey: .motionSpeed) ?? 1, 0.5), 2)
        fill = try? c.decodeIfPresent(Fill.self, forKey: .fill)
        fillHex = (try? c.decodeIfPresent(String.self, forKey: .fillHex)).flatMap { Self.isHex($0) ? $0 : nil }
        fillHex2 = (try? c.decodeIfPresent(String.self, forKey: .fillHex2)).flatMap { Self.isHex($0) ? $0 : nil }
        gradientAngle = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .gradientAngle)) ?? 0, 0, 360)
        imagePath = (try? c.decodeIfPresent(String.self, forKey: .imagePath)).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// NaN-safe clamp for values read from disk.
    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : lo }
}

/// How a folder's stack opens, and in what order, like the macOS Dock's "View content as"
/// and "Sort by". Older settings files store just "grid" or "list"; both still load.
public struct FolderStyle: Codable, Sendable, Equatable {
    public enum View: String, Codable, Sendable, CaseIterable { case automatic, fan, grid, list }
    public enum Sort: String, Codable, Sendable, CaseIterable { case name, dateAdded, dateModified, dateCreated, kind }
    public var view: View
    public var sort: Sort

    public init(view: View, sort: Sort = .name) { self.view = view; self.sort = sort }
    public static let grid = FolderStyle(view: .grid)
    public static let list = FolderStyle(view: .list)

    /// From a macOS Dock folder tile: `showas` 0 automatic, 1 fan, 2 grid, 3 list;
    /// `arrangement` 1 name, 2 date added, 3 date modified, 4 date created, 5 kind.
    public static func macDock(showas: Int?, arrangement: Int?) -> FolderStyle {
        let views: [Int: View] = [0: .automatic, 1: .fan, 2: .grid, 3: .list]
        let sorts: [Int: Sort] = [1: .name, 2: .dateAdded, 3: .dateModified, 4: .dateCreated, 5: .kind]
        return FolderStyle(view: showas.flatMap { views[$0] } ?? .automatic,
                           sort: arrangement.flatMap { sorts[$0] } ?? .name)
    }

    private enum CodingKeys: String, CodingKey { case view, sort }
    public init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode(String.self) {
            self.init(view: View(rawValue: legacy) ?? .grid)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(view: (try? c.decodeIfPresent(View.self, forKey: .view)) ?? .grid,
                  sort: (try? c.decodeIfPresent(Sort.self, forKey: .sort)) ?? .name)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(view, forKey: .view)
        try c.encode(sort, forKey: .sort)
    }
}

/// A scriptable action a Dock item can perform.
public struct DockAction: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case openURL     // open a URL / deep link via the system
        case command     // a dockman:// command string handled internally
        case launchApp   // open the app at `value` with `arguments` (a second pin of the same app)
    }
    public var kind: Kind
    public var value: String
    public var label: String?
    public var symbol: String?   // SF Symbol name for the icon
    /// Command-line arguments for `.launchApp`; nil for other kinds.
    public var arguments: [String]?

    public init(kind: Kind, value: String, label: String? = nil, symbol: String? = nil, arguments: [String]? = nil) {
        self.kind = kind
        self.value = value
        self.label = label
        self.symbol = symbol
        self.arguments = arguments
    }
}

/// Built-in Dock widgets that aren't files or apps.
public enum WidgetKind: String, Codable, Sendable, CaseIterable {
    case trash, clock, battery, shelf, recents, clipboard, notes, calendar, profiles, showDesktop, apps, fileActions, systemStats, desktops
    public var displayName: String {
        switch self {
        case .profiles:    return "Profile"
        case .showDesktop: return "Show Desktop"
        case .apps:        return "Applications"
        case .fileActions: return "File Actions"
        case .systemStats: return "System Stats"
        case .desktops:    return "Desktops"
        case .clipboard: return "Clipboard History"
        case .notes:     return "Quick Notes"
        case .calendar:  return "Next Event"
        case .trash:   return "Trash"
        case .clock:   return "Clock"
        case .battery: return "Battery"
        case .shelf:   return "Shelf"
        case .recents: return "Recent Items"
        }
    }
    public var symbol: String {
        switch self {
        case .clipboard: return "doc.on.clipboard"
        case .profiles:    return "person.crop.rectangle.stack"
        case .showDesktop: return "menubar.dock.rectangle"
        case .apps:        return "square.grid.3x3"
        case .fileActions: return "square.and.arrow.up.on.square"
        case .systemStats: return "gauge.with.dots.needle.50percent"
        case .desktops:    return "square.split.2x2"
        case .notes:     return "note.text"
        case .calendar:  return "calendar"
        case .trash:   return "trash"
        case .clock:   return "clock"
        case .battery: return "battery.75percent"
        case .shelf:   return "tray"
        case .recents: return "clock.arrow.circlepath"
        }
    }
}

public enum DockItem: Codable, Equatable, Sendable {
    case app(bundlePath: String, label: String?)
    case file(path: String, label: String?)
    case folder(path: String, label: String?, style: FolderStyle)
    case spacer(points: Double)
    case separator
    case action(DockAction)
    case runningAppsZone
    case widget(WidgetKind)
    case appGroup(name: String, apps: [String])   // app folder: Dockman-only, never in the macOS Dock

    public var appPath: String? {
        if case let .app(path, _) = self { return path }
        return nil
    }
    /// Filesystem path for app/file/folder items.
    public var path: String? {
        switch self {
        case .app(let p, _), .file(let p, _), .folder(let p, _, _): return p
        default: return nil
        }
    }
    public var label: String? {
        switch self {
        case .app(_, let l), .file(_, let l), .folder(_, let l, _): return l
        case .action(let a): return a.label
        case .widget(let w): return w.displayName
        case .appGroup(let name, _): return name
        default: return nil
        }
    }
    /// Items the user can drag/reorder/remove (everything except the dynamic zone).
    public var isUserManaged: Bool {
        if case .runningAppsZone = self { return false }
        return true
    }
}

/// A Dock: its items, where it appears, how it looks, how it behaves.
public struct DockModel: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var items: [DockItem]
    public var binding: Binding
    public var appearance: Appearance
    public var behavior: Behavior
    public var enabled: Bool
    /// Per-item icon overrides keyed by item path: an image file path, or "sf:<symbol>".
    public var customIcons: [String: String]
    /// Keep `items` in sync with the macOS Dock's pinned apps and folders.
    public var mirrorsSystemDock: Bool
    /// Show only while one of these Focus modes is on (by name); empty = always.
    public var focusModes: [String]
    /// Show only while one of these apps (bundle paths) is frontmost; empty = always.
    public var showForApps: [String]
    /// Items this version couldn't read; kept so saving doesn't delete them.
    public var unreadItems: [UnreadItem] = []
    /// Items shown only while a condition holds, keyed by `DockItem.conditionKey`.
    public var itemConditions: [String: ItemCondition] = [:]
    /// Conditions this version couldn't read; kept so saving doesn't delete them.
    public var unreadConditions: [String: String] = [:]

    public init(id: UUID = UUID(), name: String, items: [DockItem],
                binding: Binding, appearance: Appearance = Appearance(),
                behavior: Behavior = Behavior(), enabled: Bool = true,
                customIcons: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.items = items
        self.binding = binding
        self.appearance = appearance
        self.behavior = behavior
        self.enabled = enabled
        self.customIcons = customIcons
        mirrorsSystemDock = false
        focusModes = []
        showForApps = []
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, items, binding, appearance, behavior, enabled, customIcons, mirrorsSystemDock, focusModes, showForApps, itemConditions
    }

    // Tolerant decoding so configs written by older schema versions (no `behavior`,
    // etc.) still load with sensible defaults (docs/03 §6, forward migration).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        // Items this version can't read (e.g. a widget kind from a newer Dockman) are hidden, not dropped.
        let stored = try c.decode([LossyItem].self, forKey: .items)
        items = stored.compactMap(\.item)
        unreadItems = stored.enumerated().compactMap { i, s in s.raw.map { UnreadItem(index: i, raw: $0) } }
        binding = try c.decode(Binding.self, forKey: .binding)
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance) ?? Appearance()
        behavior = try c.decodeIfPresent(Behavior.self, forKey: .behavior) ?? Behavior()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        customIcons = try c.decodeIfPresent([String: String].self, forKey: .customIcons) ?? [:]
        mirrorsSystemDock = try c.decodeIfPresent(Bool.self, forKey: .mirrorsSystemDock) ?? false
        focusModes = try c.decodeIfPresent([String].self, forKey: .focusModes) ?? []
        showForApps = try c.decodeIfPresent([String].self, forKey: .showForApps) ?? []
        (itemConditions, unreadConditions) = ItemCondition.split(try? c.decodeIfPresent([String: String].self, forKey: .itemConditions))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(storedItems(), forKey: .items)
        try c.encode(binding, forKey: .binding)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(behavior, forKey: .behavior)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(customIcons, forKey: .customIcons)
        try c.encode(mirrorsSystemDock, forKey: .mirrorsSystemDock)
        try c.encode(focusModes, forKey: .focusModes)
        try c.encode(showForApps, forKey: .showForApps)
        try c.encode(ItemCondition.merged(itemConditions, unreadConditions), forKey: .itemConditions)
    }
}

/// How Dockman relates to the built-in macOS Dock, chosen on first launch.
public enum DockmanMode: String, Codable, Sendable, CaseIterable {
    /// Hide the macOS Dock and show a Dockman Dock that mirrors it live.
    case replace
    /// Keep the macOS Dock; Dockman only adds tools and any extra Docks you create.
    case addOn
}

public struct GlobalSettings: Codable, Equatable, Sendable {
    /// nil until the user picks a mode in the welcome window.
    public var mode: DockmanMode?
    public var launchAtLogin: Bool
    public var hideSystemDock: Bool
    /// The system Dock's `autohide` value before we hid it, so we can restore exactly.
    public var priorDockAutohide: Bool?
    /// Docks that Replace mode switched off, so switching back to Keep turns them on again.
    public var pausedByReplace: [UUID]
    /// The first-run welcome guide has been shown.
    public var onboardingShown: Bool
    /// Accessibility: shared by every Dock.
    public var access: AccessPrefs
    /// Changeable keyboard shortcuts.
    public var shortcuts = ShortcutPrefs()

    public init(launchAtLogin: Bool = false, hideSystemDock: Bool = false, priorDockAutohide: Bool? = nil) {
        self.launchAtLogin = launchAtLogin
        self.hideSystemDock = hideSystemDock
        self.priorDockAutohide = priorDockAutohide
        pausedByReplace = []
        onboardingShown = false
        access = AccessPrefs()
    }

    private enum CodingKeys: String, CodingKey { case mode, launchAtLogin, hideSystemDock, priorDockAutohide, pausedByReplace, onboardingShown, access, shortcuts }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        hideSystemDock = try c.decodeIfPresent(Bool.self, forKey: .hideSystemDock) ?? false
        priorDockAutohide = try c.decodeIfPresent(Bool.self, forKey: .priorDockAutohide)
        onboardingShown = try c.decodeIfPresent(Bool.self, forKey: .onboardingShown) ?? false
        access = try c.decodeIfPresent(AccessPrefs.self, forKey: .access) ?? AccessPrefs()
        shortcuts = (try? c.decodeIfPresent(ShortcutPrefs.self, forKey: .shortcuts)) ?? ShortcutPrefs()
        // Lenient: an unknown mode (e.g. from a newer version) means "ask again", not "lose every Dock".
        mode = (try? c.decodeIfPresent(DockmanMode.self, forKey: .mode)) ?? nil
        pausedByReplace = (try? c.decodeIfPresent([UUID].self, forKey: .pausedByReplace)) ?? []
    }
}

/// The persisted document.
/// A saved set of docks the user can switch to (e.g. "Design", "Coding").
public struct Profile: Codable, Equatable, Sendable {
    public var name: String
    public var docks: [DockModel]
    public init(name: String, docks: [DockModel]) { self.name = name; self.docks = docks }
}

public struct Config: Codable, Equatable, Sendable {
    /// Bump when the on-disk shape changes; `ConfigStore` migrates forward.
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var docks: [DockModel]
    public var global: GlobalSettings
    /// Per-app preferences keyed by app bundle path.
    public var apps: [String: AppPrefs]
    public var profiles: [Profile]

    public init(schemaVersion: Int = Config.currentSchemaVersion,
                docks: [DockModel] = [], global: GlobalSettings = GlobalSettings(),
                apps: [String: AppPrefs] = [:]) {
        self.schemaVersion = schemaVersion
        self.docks = docks
        self.global = global
        self.apps = apps
        self.profiles = []
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, docks, global, apps, profiles }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        docks = try c.decode([DockModel].self, forKey: .docks)
        global = try c.decodeIfPresent(GlobalSettings.self, forKey: .global) ?? GlobalSettings()
        apps = try c.decodeIfPresent([String: AppPrefs].self, forKey: .apps) ?? [:]
        profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
    }

    public static let empty = Config()
}
