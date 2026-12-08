import AppKit
import ConfigKit

/// Counts which apps you bring forward, to suggest app shortcuts. Kept in UserDefaults on this
/// Mac only (not config.json, never sent anywhere); counts fade by 10% a day.
final class LaunchStats: ObservableObject {
    static let shared = LaunchStats()
    private let defaults: UserDefaults
    private var observer: Any?
    private static let countsKey = "launchCounts", dayKey = "launchCountsDay", dismissedKey = "dismissedShortcutSuggestions"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular, app.processIdentifier != getpid(),
                  let path = app.bundleURL?.path else { return }
            self?.record(path)
        }
    }

    /// Counts with any days since the last visit's decay applied (and saved).
    var counts: [String: Double] {
        var c = defaults.dictionary(forKey: Self.countsKey) as? [String: Double] ?? [:]
        let today = Int(Date().timeIntervalSince1970 / 86_400)
        let last = defaults.integer(forKey: Self.dayKey)
        if today > last {   // a clock set back must not decay the same days twice
            if last > 0 { ShortcutSuggestions.decay(&c, days: today - last) }
            defaults.set(c, forKey: Self.countsKey)
            defaults.set(today, forKey: Self.dayKey)
        }
        return c
    }

    func record(_ path: String) {
        var c = counts
        ShortcutSuggestions.record(path, in: &c)
        defaults.set(c, forKey: Self.countsKey)
    }

    var dismissed: Set<String> { Set(defaults.stringArray(forKey: Self.dismissedKey) ?? []) }

    func dismiss(_ path: String) {
        objectWillChange.send()
        defaults.set(Array(dismissed.union([path])), forKey: Self.dismissedKey)
    }

    /// Suggestions for apps that are still installed.
    func suggestions(for prefs: ShortcutPrefs) -> [ShortcutSuggestions.Suggestion] {
        let installed = counts.filter { FileManager.default.fileExists(atPath: $0.key) }
        return ShortcutSuggestions.suggest(counts: installed, prefs: prefs, dismissed: dismissed)
    }
}
