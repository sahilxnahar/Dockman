import Foundation

/// Apps whose Accessibility calls just timed out (a hung or busy app). Each call to one waits
/// the full timeout, so Dockman rests it for a while instead of stalling previews and the
/// taskbar over and over: 30 s after the first timeout, doubling up to 5 minutes. One reply
/// that comes back in time clears it.
final class AXBackoff: @unchecked Sendable {
    static let shared = AXBackoff()
    static let first: TimeInterval = 30
    static let longest: TimeInterval = 300

    private var until: [pid_t: (date: Date, rest: TimeInterval)] = [:]
    private let lock = NSLock()
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    func isResting(_ pid: pid_t) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard pid > 0, let entry = until[pid] else { return false }
        return now() < entry.date
    }

    func record(_ pid: pid_t, timedOut: Bool) {
        guard pid > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        if timedOut {
            let rest = until[pid].map { min($0.rest * 2, Self.longest) } ?? Self.first
            until[pid] = (now().addingTimeInterval(rest), rest)
        } else {
            until[pid] = nil
        }
    }
}
