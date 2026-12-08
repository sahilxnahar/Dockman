import Foundation

/// Download progress in ~/Downloads, as Safari and other apps publish it (`Progress` file
/// subscription, the same feed Finder's progress bars use). Shown as a percentage badge on a
/// Downloads folder item.
public enum DownloadProgress {
    public static let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.standardizedFileURL.path
    /// Overall progress now, 0...1, or nil when nothing is downloading.
    public private(set) static var fraction: Double?
    /// Called on the main thread whenever `fraction` changes.
    public static var onChange: (() -> Void)?

    private static var active: [ObjectIdentifier: Progress] = [:]
    private static var subscriber: Any?
    private static var timer: Timer?

    /// The badge text for a Downloads folder item at `path`, if a download is running.
    public static func badge(forFolder path: String) -> String? {
        guard let fraction, URL(fileURLWithPath: path).standardizedFileURL.path == folder else { return nil }
        return "\(Int((fraction * 100).rounded(.down)))%"
    }

    /// Overall fraction of several downloads, weighting each by its size when known.
    static func overall(_ items: [(completed: Int64, total: Int64)]) -> Double? {
        let known = items.filter { $0.total > 0 }
        guard !known.isEmpty else { return items.isEmpty ? nil : 0 }
        let total = known.reduce(0) { $0 + $1.total }
        return min(max(Double(known.reduce(0) { $0 + $1.completed }) / Double(total), 0), 1)
    }

    public static func start() {
        guard subscriber == nil, let folder else { return }
        subscriber = Progress.addSubscriber(forFileURL: URL(fileURLWithPath: folder, isDirectory: true)) { progress in
            DispatchQueue.main.async { active[ObjectIdentifier(progress)] = progress; tick() }
            return { DispatchQueue.main.async { active[ObjectIdentifier(progress)] = nil; tick() } }
        }
    }

    public static func stop() {
        if let subscriber { Progress.removeSubscriber(subscriber) }
        subscriber = nil; active.removeAll(); timer?.invalidate(); timer = nil
        if fraction != nil { fraction = nil; onChange?() }
    }

    /// Re-read every second while something downloads; stop the timer when nothing does.
    private static func tick() {
        let running = active.values.filter { !$0.isFinished && !$0.isCancelled }
        let new = overall(running.map { ($0.completedUnitCount, $0.totalUnitCount) })
        if new.map({ Int($0 * 100) }) != fraction.map({ Int($0 * 100) }) || (new == nil) != (fraction == nil) {
            fraction = new; onChange?()
        }
        if running.isEmpty {
            timer?.invalidate(); timer = nil
        } else if timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { _ in tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
}
