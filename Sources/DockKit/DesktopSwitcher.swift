import AppKit
import SpacesKit

/// The Desktops widget's logic: which desktops a display has, how many windows sit on each,
/// and which keystroke reaches one. Pure functions here; the menu, tile and event posting
/// live in DesktopSwitcher+UI.swift.
public enum DesktopSwitcher {
    /// Windows found on one Space, and the app owning the first of them (names full-screen Spaces).
    struct Tally: Equatable {
        var count = 0
        var owner: String?
    }

    /// One line of the menu.
    struct Row: Equatable {
        let spaceID: UInt64
        let title: String
        let windows: Int
        let isCurrent: Bool
        /// 1-based number among the display's ordinary desktops; nil for a full-screen Space.
        let desktopNumber: Int?
    }

    /// A keystroke as System Settings stores it (key code + CGEvent modifier bits).
    struct Hotkey: Equatable {
        let keyCode: UInt16
        let flags: UInt64
    }

    /// The Mission Control shortcuts that are switched on.
    struct Hotkeys: Equatable {
        var desktop: [Int: Hotkey] = [:]   // "Switch to Desktop N", N in 1...9
        var left: Hotkey?
        var right: Hotkey?
    }

    enum Plan: Equatable {
        case stay
        case press(Hotkey, times: Int)
        case unavailable
    }

    // MARK: Windows

    /// Normal windows of regular apps: layer 0, window-sized (skips helpers and slivers).
    static func countableWindows(_ info: [[String: Any]], regularPIDs: Set<pid_t>) -> [(id: CGWindowID, owner: String)] {
        info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, regularPIDs.contains(pid),
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width >= 120, rect.height >= 80,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value
            else { return nil }
            return (id, w[kCGWindowOwnerName as String] as? String ?? "")
        }
    }

    /// Windows per Space. A window on several Spaces (assigned to all desktops) counts on each.
    static func tally(_ windows: [(owner: String, spaces: Set<UInt64>)]) -> [UInt64: Tally] {
        var result: [UInt64: Tally] = [:]
        for w in windows {
            for space in w.spaces {
                result[space, default: Tally()].count += 1
                if result[space]?.owner == nil, !w.owner.isEmpty { result[space]?.owner = w.owner }
            }
        }
        return result
    }

    // MARK: Desktops

    /// The managed display a Dock on `uuid` belongs to (the single shared one when Spaces span displays).
    static func display(in topology: SpacesTopology, uuid: String?) -> ManagedDisplay? {
        if topology.spansDisplays { return topology.displays.first }
        return topology.displays.first { $0.displayIdentifier == uuid } ?? topology.displays.first
    }

    /// Menu rows for a display's Spaces, in Mission Control order; system Spaces are skipped.
    static func rows(_ display: ManagedDisplay, tallies: [UInt64: Tally]) -> [Row] {
        var number = 0
        return display.spaces.compactMap { space in
            let tally = tallies[space.id] ?? Tally()
            let current = space.id == display.currentSpace?.id
            switch space.type {
            case .user:
                number += 1
                return Row(spaceID: space.id, title: "Desktop \(number)", windows: tally.count,
                           isCurrent: current, desktopNumber: number)
            case .fullscreen:
                return Row(spaceID: space.id, title: tally.owner ?? "Full Screen", windows: tally.count,
                           isCurrent: current, desktopNumber: nil)
            default:
                return nil
            }
        }
    }

    static func windowsText(_ n: Int) -> String {
        n == 0 ? "no windows" : n == 1 ? "1 window" : "\(n) windows"
    }

    // MARK: Keystrokes

    /// Mission Control's "Switch to Desktop 1–9" are hot keys 118–126; "Move left/right a space"
    /// are 79 and 81. Desktop shortcuts are off unless listed as enabled; the arrows are on by default.
    /// The one parser for com.apple.symbolichotkeys, shared with WindowToDesktop.
    static func hotkeys(from symbolic: [String: Any]?) -> Hotkeys {
        func entry(_ id: Int, defaultOn: Bool, fallback: Hotkey) -> Hotkey? {
            guard let e = symbolic?[String(id)] as? [String: Any] else { return defaultOn ? fallback : nil }
            guard (e["enabled"] as? NSNumber)?.boolValue ?? defaultOn else { return nil }
            let params = ((e["value"] as? [String: Any])?["parameters"] as? [NSNumber])?.map(\.int64Value)
            guard let params, params.count == 3, params[1] >= 0, params[1] < 0xFFFF, params[2] >= 0 else { return fallback }
            return Hotkey(keyCode: UInt16(params[1]), flags: UInt64(params[2]))
        }
        let control = CGEventFlags.maskControl.rawValue
        let arrow = control | CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskNumericPad.rawValue
        let digitKeys: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]   // ANSI 1...9
        var keys = Hotkeys()
        for (i, code) in digitKeys.enumerated() {
            keys.desktop[i + 1] = entry(118 + i, defaultOn: false, fallback: Hotkey(keyCode: code, flags: control))
        }
        keys.left = entry(79, defaultOn: true, fallback: Hotkey(keyCode: 123, flags: arrow))
        keys.right = entry(81, defaultOn: true, fallback: Hotkey(keyCode: 124, flags: arrow))
        return keys
    }

    /// True when more than one display has its own Spaces ("Displays have separate Spaces").
    /// How ⌃N numbers desktops across displays is unverified there, so only arrow steps are used.
    static func arrowsOnly(_ topology: SpacesTopology) -> Bool {
        !topology.spansDisplays && topology.displays.count > 1
    }

    /// How to get from row `from` to row `to`: "Switch to Desktop N" when it is on (and not
    /// `arrowsOnly`), else repeated left/right steps through every Space (full-screen ones included).
    /// Arrow steps act on the display holding the pointer; callers press while it is on the target display.
    static func plan(rows: [Row], from: Int, to: Int, hotkeys: Hotkeys, arrowsOnly: Bool = false) -> Plan {
        guard rows.indices.contains(to) else { return .unavailable }
        if from == to { return .stay }
        if !arrowsOnly, let n = rows[to].desktopNumber, let key = hotkeys.desktop[n] { return .press(key, times: 1) }
        guard rows.indices.contains(from) else { return .unavailable }   // current Space unknown: no anchor for steps
        let step = to > from ? hotkeys.right : hotkeys.left
        return step.map { .press($0, times: abs(to - from)) } ?? .unavailable
    }

    /// Modifier keys that would change what a synthetic click or drag means.
    static let heldModifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]

    static func modifiersHeld(_ flags: CGEventFlags) -> Bool { !flags.intersection(heldModifiers).isEmpty }
}
