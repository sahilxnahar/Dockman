import Foundation

/// A keyboard shortcut: a key code and Carbon modifier bits, as RegisterEventHotKey takes them,
/// plus the key's printed name for display.
public struct KeyShortcut: Codable, Equatable, Hashable, Sendable {
    // Carbon modifier bits (Carbon.HIToolbox's cmdKey, shiftKey, optionKey, controlKey).
    public static let command = 0x0100, shift = 0x0200, option = 0x0800, control = 0x1000

    public var keyCode: Int
    public var modifiers: Int
    /// The key as shown in menus: "Space", "Tab", "0", "K", "F5".
    public var key: String

    public init(keyCode: Int, modifiers: Int, key: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.key = key
    }

    /// Fits the UInt32 Carbon wants; a synced or hand-edited file can hold anything.
    var isValid: Bool { (0...0xFFFF).contains(keyCode) && (0...0xFFFF).contains(modifiers) }

    /// "⌃⌥Space", in the order macOS menus use.
    public var display: String {
        [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
            .filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }
}

/// The shortcuts a person can change in Settings ▸ General ▸ Keyboard. nil turns one off.
/// The per-Dock ⌃⌥1–9 shortcuts stay a digit picker on each Dock.
public struct ShortcutPrefs: Codable, Equatable, Sendable {
    public static let defaultSearch = KeyShortcut(keyCode: 49, modifiers: KeyShortcut.control | KeyShortcut.option, key: "Space")
    public static let defaultFocus = KeyShortcut(keyCode: 29, modifiers: KeyShortcut.control | KeyShortcut.option, key: "0")
    public static let defaultSwitcher = KeyShortcut(keyCode: 48, modifiers: KeyShortcut.option, key: "Tab")
    /// Key codes of 1–9 (kVK_ANSI_1…9), which ⌃⌥ claims for the per-Dock shortcuts.
    public static let digitKeyCodes: Set<Int> = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    public var search: KeyShortcut? = Self.defaultSearch
    public var focus: KeyShortcut? = Self.defaultFocus
    /// Window switcher; holding its modifiers keeps the switcher open, and adding Shift steps back.
    public var switcher: KeyShortcut? = Self.defaultSwitcher
    /// Ring of the pointer Dock's first 8 apps around the pointer. Off by default.
    public var radialMenu: KeyShortcut?
    /// ⌃⌘1–9 open the Dock under the pointer's 1st–9th icon. Off by default: other apps may use them.
    public var openItems = false
    public static let openItemModifiers = KeyShortcut.control | KeyShortcut.command
    /// Per-app "open app" shortcuts, keyed by the app's bundle path.
    public var appShortcuts: [String: KeyShortcut] = [:]
    /// Double-tap a single modifier key to run an action. Each key does one action.
    public var modifierTaps: [ModifierTap: TapAction] = [:]

    public init() {}

    public enum Name: String, CaseIterable, Sendable { case search, focus, switcher, radialMenu }

    public subscript(name: Name) -> KeyShortcut? {
        get { switch name { case .search: search; case .focus: focus; case .switcher: switcher; case .radialMenu: radialMenu } }
        set {
            switch name {
            case .search: search = newValue; case .focus: focus = newValue
            case .switcher: switcher = newValue; case .radialMenu: radialMenu = newValue
            }
        }
    }

    /// The key that double-taps into `action`, if any.
    public func tap(for action: TapAction) -> ModifierTap? {
        modifierTaps.first { $0.value == action }?.key
    }

    /// Give `key` to `action` (nil: none). The action's old key is freed, and a key already used
    /// by another action moves here, so every key does at most one thing.
    public mutating func setTap(_ key: ModifierTap?, for action: TapAction) {
        modifierTaps = modifierTaps.filter { $0.value != action }
        if let key { modifierTaps[key] = action }
    }

    /// What `shortcut` would clash with if given to `name`: another of these shortcuts, the
    /// switcher's Shift step-back, an app shortcut, or a per-Dock ⌃⌥digit. nil when it is free.
    public func conflict(_ shortcut: KeyShortcut, for name: Name) -> String? {
        clash(shortcut, skipping: name, app: nil)
    }

    /// The same check for the app shortcut of the app at `path`.
    public func conflict(_ shortcut: KeyShortcut, forApp path: String) -> String? {
        clash(shortcut, skipping: nil, app: path)
    }

    private func clash(_ shortcut: KeyShortcut, skipping name: Name?, app: String?) -> String? {
        for other in Name.allCases where other != name {
            guard let s = self[other] else { continue }
            if s == shortcut { return other.title }
            if other == .switcher, s.modifiers & KeyShortcut.shift == 0,
               shortcut == KeyShortcut(keyCode: s.keyCode, modifiers: s.modifiers | KeyShortcut.shift, key: s.key) {
                return "Switch windows (back)"
            }
        }
        for (path, s) in appShortcuts where path != app && s == shortcut { return "Open \(Self.appName(path))" }
        if shortcut.modifiers == KeyShortcut.control | KeyShortcut.option, Self.digitKeyCodes.contains(shortcut.keyCode) {
            return "Show/hide a dock"
        }
        if openItems, shortcut.modifiers == Self.openItemModifiers, Self.digitKeyCodes.contains(shortcut.keyCode) {
            return "Open Dock item"
        }
        return nil
    }

    /// "Safari" for "/Applications/Safari.app".
    public static func appName(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    // Tolerant decode: a missing key keeps its default, an explicit null means "off".
    private enum CodingKeys: String, CodingKey { case search, focus, switcher, radialMenu, openItems, appShortcuts, modifierTaps }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys, _ fallback: KeyShortcut?) -> KeyShortcut? {
            guard c.contains(key) else { return fallback }
            return (try? c.decodeIfPresent(KeyShortcut.self, forKey: key))?.flatMap { $0.isValid ? $0 : nil }
        }
        search = read(.search, Self.defaultSearch)
        focus = read(.focus, Self.defaultFocus)
        switcher = read(.switcher, Self.defaultSwitcher)
        radialMenu = read(.radialMenu, nil)
        openItems = (try? c.decodeIfPresent(Bool.self, forKey: .openItems)) ?? false
        appShortcuts = ((try? c.decodeIfPresent([String: KeyShortcut].self, forKey: .appShortcuts)) ?? [:]).filter { $0.value.isValid }
        // Stored as {"rightCommand": "search"}; unknown keys or actions (newer builds) are dropped; sorted so a repeated action decodes the same every launch.
        let raw = (try? c.decodeIfPresent([String: String].self, forKey: .modifierTaps)) ?? [:]
        for (k, v) in raw.sorted(by: { $0.key < $1.key }) { if let key = ModifierTap(rawValue: k), let action = TapAction(rawValue: v) { setTap(key, for: action) } }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(search, forKey: .search)     // encode, not encodeIfPresent: off is stored as null
        try c.encode(focus, forKey: .focus)
        try c.encode(switcher, forKey: .switcher)
        try c.encode(openItems, forKey: .openItems)
        try c.encode(radialMenu, forKey: .radialMenu)
        try c.encode(appShortcuts, forKey: .appShortcuts)
        try c.encode(Dictionary(uniqueKeysWithValues: modifierTaps.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: .modifierTaps)
    }
}

public extension ShortcutPrefs.Name {
    var title: String {
        switch self {
        case .search: "Search and launch"
        case .focus: "Navigate docks"
        case .switcher: "Switch windows"
        case .radialMenu: "Radial menu"
        }
    }
}

/// One physical modifier key, left and right apart.
public enum ModifierTap: String, CaseIterable, Codable, Sendable {
    case leftCommand, rightCommand, leftOption, rightOption, leftControl, rightControl, leftShift, rightShift, fn

    /// kVK_Command, kVK_RightCommand, … kVK_Function.
    public var keyCode: Int {
        switch self {
        case .leftCommand: 55; case .rightCommand: 54; case .leftOption: 58; case .rightOption: 61
        case .leftControl: 59; case .rightControl: 62; case .leftShift: 56; case .rightShift: 60; case .fn: 63
        }
    }
    /// The key's bit in NSEvent.modifierFlags.rawValue (IOKit's NX_DEVICE…KEYMASK; fn has no sides).
    public var flagMask: UInt {
        switch self {
        case .leftControl: 0x01; case .leftShift: 0x02; case .rightShift: 0x04; case .leftCommand: 0x08
        case .rightCommand: 0x10; case .leftOption: 0x20; case .rightOption: 0x40; case .rightControl: 0x2000
        case .fn: 0x80_0000
        }
    }
    public init?(keyCode: Int) {
        guard let k = Self.allCases.first(where: { $0.keyCode == keyCode }) else { return nil }
        self = k
    }
    public var title: String {
        switch self {
        case .leftCommand: "Left ⌘"; case .rightCommand: "Right ⌘"; case .leftOption: "Left ⌥"; case .rightOption: "Right ⌥"
        case .leftControl: "Left ⌃"; case .rightControl: "Right ⌃"; case .leftShift: "Left ⇧"; case .rightShift: "Right ⇧"
        case .fn: "fn"
        }
    }
}

/// What a modifier double-tap does.
public enum TapAction: String, CaseIterable, Codable, Sendable {
    case toggleDocks, search, appsGrid, radialMenu
    public var title: String {
        switch self {
        case .toggleDocks: "Show/hide all Docks"
        case .search: "Search and launch"
        case .appsGrid: "Apps grid"
        case .radialMenu: "Radial menu"
        }
    }
}

/// Spots a double tap of one modifier: the same physical key pressed and released twice within
/// `window` seconds, each press shorter than `maxPress`, nothing else pressed and no other
/// modifier held. Pure: feed it events with timestamps.
public struct ModifierTapDetector: Sendable {
    public static let window = 0.35, maxPress = 0.25
    private var down: (key: ModifierTap, at: Double)?
    private var firstTap: (key: ModifierTap, at: Double)?   // when the first press began
    public init() {}

    /// A flagsChanged event, from its key code and NSEvent.modifierFlags.rawValue.
    /// Returns the key when this release completes a double tap.
    public mutating func flagsChanged(keyCode: Int, flags: UInt, at t: Double) -> ModifierTap? {
        guard let key = ModifierTap(keyCode: keyCode) else { reset(); return nil }
        let all = ModifierTap.allCases.reduce(UInt(0)) { $0 | $1.flagMask }
        let others = flags & all & ~key.flagMask != 0
        let pressed = flags & key.flagMask != 0
        if others { reset(); return nil }
        if pressed {
            if let f = firstTap, f.key != key || t - f.at > Self.window { firstTap = nil }
            down = (key, t)
            return nil
        }
        guard let d = down, d.key == key, t - d.at < Self.maxPress else { reset(); return nil }
        down = nil
        if let f = firstTap, f.key == key, t - f.at <= Self.window { reset(); return key }
        firstTap = (key, d.at)
        return nil
    }

    /// Any other key or a mouse click cancels a tap in progress.
    public mutating func interrupt() { reset() }

    private mutating func reset() { down = nil; firstTap = nil }
}

/// On-device usage counts and the app shortcuts they suggest. Pure; LaunchStats stores the counts.
public enum ShortcutSuggestions {
    public struct Suggestion: Equatable, Sendable {
        public let path: String
        public let shortcut: KeyShortcut
    }

    public static let limit = 50
    /// Below this many (decayed) activations a fresh install would only suggest noise.
    public static let threshold = 20.0
    public static let modifiers = KeyShortcut.control | KeyShortcut.option | KeyShortcut.command
    // kVK_ANSI_A…Z and 1…9.
    static let letterKeyCodes: [Character: Int] = [
        "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12,
        "W": 13, "E": 14, "R": 15, "Y": 16, "T": 17, "O": 31, "U": 32, "I": 34, "P": 35, "L": 37, "J": 38,
        "K": 40, "N": 45, "M": 46,
    ]
    static let digits: [(String, Int)] = [("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25)]

    /// Count one activation, keeping only the `limit` most-used apps (never evicting this one).
    public static func record(_ path: String, in counts: inout [String: Double]) {
        counts[path, default: 0] += 1
        while counts.count > limit, let low = counts.filter({ $0.key != path }).min(by: { $0.value < $1.value })?.key {
            counts[low] = nil
        }
    }

    /// Old habits fade: every count × 0.9 per day passed; near-zero ones are dropped.
    public static func decay(_ counts: inout [String: Double], days: Int) {
        guard days > 0 else { return }
        let f = pow(0.9, Double(days))
        counts = counts.mapValues { $0 * f }.filter { $0.value >= 0.05 }
    }

    /// ⌃⌥⌘ + the app name's first letter, else ⌃⌥⌘ + the first free digit.
    public static func propose(for path: String, in prefs: ShortcutPrefs) -> KeyShortcut? {
        var candidates: [KeyShortcut] = []
        if let first = ShortcutPrefs.appName(path).uppercased().first, let code = letterKeyCodes[first] {
            candidates.append(KeyShortcut(keyCode: code, modifiers: modifiers, key: String(first)))
        }
        candidates += digits.map { KeyShortcut(keyCode: $0.1, modifiers: modifiers, key: $0.0) }
        return candidates.first { prefs.conflict($0, forApp: path) == nil }
    }

    /// Up to `max` most-used apps without a shortcut and not dismissed, each with a free shortcut.
    public static func suggest(counts: [String: Double], prefs: ShortcutPrefs, dismissed: Set<String>, max: Int = 3) -> [Suggestion] {
        guard counts.values.reduce(0, +) >= threshold else { return [] }
        var taken = prefs
        var out: [Suggestion] = []
        let ranked = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        for (path, _) in ranked where out.count < max && prefs.appShortcuts[path] == nil && !dismissed.contains(path) {
            guard let s = propose(for: path, in: taken) else { continue }
            taken.appShortcuts[path] = s   // later suggestions must not reuse it
            out.append(Suggestion(path: path, shortcut: s))
        }
        return out
    }
}
