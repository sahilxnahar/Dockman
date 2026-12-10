import Foundation

/// Built-in Dock widgets that aren't files or apps.
public enum WidgetKind: String, Codable, Sendable, CaseIterable {
    case trash, clock, battery, shelf, recents, clipboard, notes, calendar, profiles, showDesktop, apps, fileActions, systemStats, desktops
    case nowPlaying, timer, calculator, colorPicker, keepAwake, micCamera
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
        case .nowPlaying:  return "Now Playing"
        case .timer:       return "Timer"
        case .calculator:  return "Calculator"
        case .colorPicker: return "Color Picker"
        case .keepAwake:   return "Keep Awake"
        case .micCamera:   return "Mic & Camera"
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
        case .nowPlaying:  return "music.note"
        case .timer:       return "timer"
        case .calculator:  return "plus.forwardslash.minus"
        case .colorPicker: return "eyedropper"
        case .keepAwake:   return "cup.and.saucer"
        case .micCamera:   return "mic"
        }
    }
}
