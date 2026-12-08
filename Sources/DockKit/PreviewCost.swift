import AppKit
import Darwin

/// Count and approximate pixel memory of a set of window pictures (4 bytes a pixel).
public struct PreviewCacheStats: Equatable {
    public var count = 0
    public var bytes: Int64 = 0

    public init(sizes: [(width: Int, height: Int)]) {
        count = sizes.count
        bytes = sizes.reduce(0) { $0 + Int64($1.width) * Int64($1.height) * 4 }
    }

    init(images: [CGImage]) { self.init(sizes: images.map { ($0.width, $0.height) }) }
}

extension WindowPreview {
    /// The thumbnails on screen right now, and whether they are being refreshed every second.
    public var liveStats: (tiles: PreviewCacheStats, refreshing: Bool) {
        let tiles = (panel?.isVisible == true ? (panel?.contentView as? PreviewContent)?.tiles : nil) ?? []
        let images = tiles.compactMap { $0.windowID == nil ? nil : $0.thumbnailImage }
        return (PreviewCacheStats(images: images), liveTimer != nil)
    }
}

/// Dockman's own memory and CPU, the way Activity Monitor counts them.
public enum ProcessUsage {
    /// Physical footprint in bytes (Activity Monitor's "Memory" column); nil if the kernel won't say.
    public static func footprint() -> Int64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : nil
    }

    /// CPU seconds used by all of this process's threads so far, including ones that have exited.
    public static func cpuSeconds() -> Double {
        var t = timespec()
        clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t)
        return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
    }
}

/// CPU % over a sliding window of samples. 100 % is one core fully busy, as in Activity Monitor.
public struct CPUMeter {
    public let window: Int
    private var samples: [(cpu: Double, wall: Double)] = []

    public init(window: Int = 5) { self.window = max(window, 2) }

    /// Add a sample (CPU seconds, wall-clock seconds); returns the % since the oldest kept sample,
    /// or nil until there are two samples a measurable time apart.
    public mutating func add(cpu: Double, wall: Double) -> Double? {
        samples.append((cpu, wall))
        if samples.count > window { samples.removeFirst(samples.count - window) }
        guard let first = samples.first, let last = samples.last, last.wall - first.wall > 0.001 else { return nil }
        return max(0, (last.cpu - first.cpu) / (last.wall - first.wall) * 100)
    }

    public static func format(percent: Double?) -> String {
        percent.map { String(format: "%.1f %%", $0) } ?? "measuring…"
    }
}
