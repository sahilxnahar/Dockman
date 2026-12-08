import AppKit

/// Open windows per app on the current desktop, for "one dot per window". Read from the window
/// server (no Accessibility needed); minimised windows and other desktops aren't counted.
public enum WindowCounts {
    /// Bundle path → window count, as last read.
    public static var current: [String: Int] = [:]

    /// Count ordinary windows per owner, from window-server entries.
    static func count(_ info: [[String: Any]], path: (pid_t) -> String?) -> [String: Int] {
        var out: [String: Int] = [:]
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict), b.width > 40, b.height > 40,
                  let p = path(pid) else { continue }
            out[p, default: 0] += 1
        }
        return out
    }

    /// Re-read; true if anything changed.
    @discardableResult
    public static func refresh() -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let fresh = count(info) { NSRunningApplication(processIdentifier: $0)?.bundleURL?.standardizedFileURL.path }
        guard fresh != current else { return false }
        current = fresh
        return true
    }
}
