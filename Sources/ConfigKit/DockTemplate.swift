import Foundation

/// Ready-made starting Docks. Apps that aren't installed are skipped; widgets always come along.
public enum DockTemplate: String, CaseIterable, Sendable {
    case everyday, developer, productivity, student, systemMonitor

    public var title: String {
        switch self {
        case .everyday:      "Everyday"
        case .developer:     "Developer"
        case .productivity:  "Productivity"
        case .student:       "Student"
        case .systemMonitor: "System Monitor"
        }
    }

    private var apps: [String] {
        switch self {
        case .everyday:
            ["/System/Library/CoreServices/Finder.app", "/Applications/Safari.app", "/System/Applications/Mail.app",
             "/System/Applications/Messages.app", "/System/Applications/Music.app", "/System/Applications/Photos.app"]
        case .developer:
            ["/System/Library/CoreServices/Finder.app", "/System/Applications/Utilities/Terminal.app", "/Applications/iTerm.app",
             "/Applications/Xcode.app", "/Applications/Visual Studio Code.app", "/Applications/Cursor.app",
             "/Applications/GitHub Desktop.app", "/Applications/Google Chrome.app"]
        case .productivity:
            ["/System/Applications/Mail.app", "/System/Applications/Calendar.app", "/System/Applications/Notes.app",
             "/System/Applications/Reminders.app", "/Applications/Microsoft Word.app", "/Applications/Microsoft Excel.app"]
        case .student:
            ["/Applications/Safari.app", "/System/Applications/Notes.app", "/Applications/Pages.app",
             "/Applications/Keynote.app", "/System/Applications/Calendar.app", "/System/Applications/Books.app"]
        case .systemMonitor:
            ["/System/Applications/Utilities/Activity Monitor.app", "/System/Applications/Utilities/Console.app",
             "/System/Applications/Utilities/Disk Utility.app", "/System/Applications/System Settings.app"]
        }
    }

    private var widgets: [WidgetKind] {
        switch self {
        case .everyday:      [.nowPlaying, .calendar, .clock, .trash]
        case .developer:     [.systemStats, .keepAwake, .colorPicker, .calculator, .trash]
        case .productivity:  [.timer, .calendar, .notes, .clipboard, .trash]
        case .student:       [.timer, .calculator, .notes, .calendar, .trash]
        case .systemMonitor: [.systemStats, .battery, .micCamera, .keepAwake]
        }
    }

    /// The Dock's items: installed apps, the running-apps area, then the widgets.
    public func items(isInstalled: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [DockItem] {
        let installed = apps.filter(isInstalled).map { DockItem.app(bundlePath: $0, label: nil) }
        return installed + [.separator, .runningAppsZone, .separator] + widgets.map { .widget($0) }
    }
}
