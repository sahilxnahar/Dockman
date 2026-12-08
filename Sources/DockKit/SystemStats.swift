import AppKit
import Darwin
import ConfigKit

/// Live CPU, memory and network figures for the System Stats widget. Cheap Mach and
/// getifaddrs reads every 2 s, only while a stats cell exists (cells are held weakly).
public enum SystemStats {
    /// Cumulative CPU ticks since boot (32-bit counters that wrap).
    public struct CPUTicks: Equatable {
        public var user, system, idle, nice: UInt32
        public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
            self.user = user; self.system = system; self.idle = idle; self.nice = nice
        }
    }
    /// One interface's cumulative byte counters (if_data's are 32-bit and wrap).
    public struct NetCounters: Equatable {
        public var received, sent: UInt32
        public init(received: UInt32, sent: UInt32) { self.received = received; self.sent = sent }
    }
    public struct Snapshot: Equatable {
        public var cpu = 0.0, memory = 0.0           // fractions 0...1
        public var usedBytes: UInt64 = 0, totalBytes: UInt64 = 0
        public var down = 0.0, up = 0.0             // bytes per second
    }

    public private(set) static var current = Snapshot()

    // MARK: Pure math

    /// Busy fraction between two tick readings; wrapping subtraction survives counter wrap.
    public static func cpuUsage(from a: CPUTicks, to b: CPUTicks) -> Double {
        let busy = UInt64(b.user &- a.user) + UInt64(b.system &- a.system) + UInt64(b.nice &- a.nice)
        let total = busy + UInt64(b.idle &- a.idle)
        return total == 0 ? 0 : Double(busy) / Double(total)
    }

    /// "Used" memory as Activity Monitor counts it: app (active) + wired + compressed.
    public static func memoryUsed(active: UInt64, wired: UInt64, compressed: UInt64, pageSize: UInt64) -> UInt64 {
        (active + wired + compressed) * pageSize
    }

    public static func fraction(_ used: UInt64, of total: UInt64) -> Double {
        total == 0 ? 0 : min(Double(used) / Double(total), 1)
    }

    /// Bytes moved between two readings, summed over physical ("en*") interfaces present in both,
    /// so VPN tunnels and bridges don't count the same traffic twice. A counter that went
    /// backwards (reset or 32-bit wrap) voids the whole tick: 0, not a 4 GB spike.
    public static func networkDelta(old: [String: NetCounters], new: [String: NetCounters]) -> (down: UInt64, up: UInt64) {
        var down: UInt64 = 0, up: UInt64 = 0
        for (name, n) in new where name.hasPrefix("en") {
            guard let o = old[name] else { continue }
            guard n.received >= o.received, n.sent >= o.sent else { return (0, 0) }
            down += UInt64(n.received - o.received)
            up += UInt64(n.sent - o.sent)
        }
        return (down, up)
    }

    /// "1.2 MB/s", "512 B/s" (decimal units, like Activity Monitor).
    public static func formatRate(_ bytesPerSecond: Double) -> String {
        var v = max(bytesPerSecond, 0)
        guard v >= 1000 else { return "\(Int(v)) B/s" }
        for unit in ["KB", "MB", "GB"] {
            v /= 1000
            if v < 1000 || unit == "GB" { return String(format: "%.1f %@/s", v, unit) }
        }
        return ""
    }

    public static func percent(_ f: Double) -> Int { Int((f * 100).rounded()) }

    static func accessibilityText() -> String {
        "System Stats, CPU \(percent(current.cpu))%, memory \(percent(current.memory))%"
    }

    // MARK: Sampling

    private static let host = mach_host_self()
    private static var lastCPU: CPUTicks?
    private static var lastNet: [String: NetCounters]?
    private static var lastTime: Date?

    private static func readCPU() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks   // order: user, system, idle, nice
        return CPUTicks(user: t.0, system: t.1, idle: t.2, nice: t.3)
    }

    private static func readMemoryUsed() -> UInt64? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return nil }
        return memoryUsed(active: UInt64(vm.active_count), wired: UInt64(vm.wire_count),
                          compressed: UInt64(vm.compressor_page_count), pageSize: UInt64(vm_kernel_page_size))
    }

    /// Link-layer byte counters per interface, loopback excluded (`networkDelta` keeps only "en*").
    private static func readNet() -> [String: NetCounters] {
        var out: [String: NetCounters] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return out }
        defer { freeifaddrs(head) }
        var p = head
        while let ifa = p?.pointee {
            defer { p = ifa.ifa_next }
            guard ifa.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), ifa.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let data = ifa.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            out[String(cString: ifa.ifa_name)] = NetCounters(received: data.ifi_ibytes, sent: data.ifi_obytes)
        }
        return out
    }

    static func sample(now: Date = Date()) {
        var s = current
        if let cpu = readCPU() {
            // First reading: the average since boot, until a 2 s delta exists.
            s.cpu = cpuUsage(from: lastCPU ?? CPUTicks(user: 0, system: 0, idle: 0, nice: 0), to: cpu)
            lastCPU = cpu
        }
        s.totalBytes = ProcessInfo.processInfo.physicalMemory
        if let used = readMemoryUsed() { s.usedBytes = used; s.memory = fraction(used, of: s.totalBytes) }
        let net = readNet()
        if let lastNet, let lastTime, now.timeIntervalSince(lastTime) > 0.1 {
            let d = networkDelta(old: lastNet, new: net), secs = now.timeIntervalSince(lastTime)
            s.down = Double(d.down) / secs; s.up = Double(d.up) / secs
        }
        lastNet = net; lastTime = now
        current = s
    }

    // MARK: Shared ticker

    private final class Weak { weak var value: AnyObject?; init(_ v: AnyObject) { value = v } }
    private static var cells: [Weak] = []
    private static var timer: Timer?

    /// A stats cell came on screen: keep a 2 s tick going while any is alive.
    static func register(_ cell: AnyObject) {
        cells.removeAll { $0.value == nil }
        cells.append(Weak(cell))
        guard timer == nil else { return }
        sample()
        let t = Timer(timeInterval: 2, repeats: true) { _ in tick() }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private static func tick() {
        cells.removeAll { $0.value == nil }
        guard !cells.isEmpty else {
            timer?.invalidate(); timer = nil
            lastCPU = nil; lastNet = nil; lastTime = nil
            return
        }
        // Dock hidden, covered or on a sleeping display: nobody can read it, so don't sample.
        guard cells.contains(where: { ($0.value as? NSView)?.window.map { $0.isVisible && $0.occlusionState.contains(.visible) } == true })
        else { return }
        sample()
        NotificationCenter.default.post(name: DockWidgets.changed, object: WidgetKind.systemStats)
    }

    static func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}
