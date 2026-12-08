import AppKit
import ConfigKit
import EventKit
import IOKit.ps

/// Which `ItemCondition`s hold right now. Checks only the conditions some Dock uses
/// (`sync(docks:)`) and posts `didChange` when the set changes.
public final class ConditionMonitor {
    public static let didChange = Notification.Name("xyz.waqas.dockman.conditionsChanged")
    public static let shared = ConditionMonitor()
    private static var started = false

    public private(set) var active: Set<ItemCondition> = []
    private var used: Set<ItemCondition> = []
    private var meeting = false
    private var timer: Timer?
    private let queue = DispatchQueue(label: "xyz.waqas.dockman.conditions", qos: .utility)

    private init() {
        Self.started = true
        active = [Self.powerCondition(onBattery: Self.onBattery())]
        // Power changes are pushed; VPN and meetings are polled only while some Dock uses them.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<ConditionMonitor>.fromOpaque(ctx).takeUnretainedValue().publish()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    /// Call when Docks change. Doesn't start the monitor while no Dock uses a condition.
    public static func sync(docks: [DockModel]) {
        let used = usedConditions(docks: docks)
        guard !used.isEmpty || started else { return }
        shared.setUsed(used)
    }

    /// Pure: every condition some Dock's item is set to.
    static func usedConditions(docks: [DockModel]) -> Set<ItemCondition> {
        Set(docks.flatMap { $0.itemConditions.values })
    }

    /// Pure: power is pushed by IOKit; only these need the timer.
    static func needsPolling(_ used: Set<ItemCondition>) -> Bool {
        !used.isDisjoint(with: [.vpnOn, .inMeeting])
    }

    private func setUsed(_ new: Set<ItemCondition>) {
        guard new != used else { return }
        used = new
        if Self.needsPolling(new), timer == nil {
            let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.update() }
            t.tolerance = 3
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !Self.needsPolling(new) {
            timer?.invalidate()
            timer = nil
        }
        update()
    }

    private func update() {
        publish()
        guard used.contains(.inMeeting) else { meeting = false; return }
        queue.async {   // the calendar query can be slow; keep it off the main thread
            let now = Self.inMeeting()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.meeting != now else { return }
                self.meeting = now
                self.publish()
            }
        }
    }

    private func publish() {
        var now: Set<ItemCondition> = [Self.powerCondition(onBattery: Self.onBattery())]
        if used.contains(.vpnOn), Self.vpnConnected(interfaces: Self.ipv4Interfaces()) { now.insert(.vpnOn) }
        if used.contains(.inMeeting), meeting { now.insert(.inMeeting) }
        guard now != active else { return }
        active = now
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    // MARK: Power

    /// true on battery, false on AC, nil when there's no battery (a desktop Mac).
    static func onBattery() -> Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let sources = list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
        return onBattery(sources: sources)
    }

    /// Pure: a Mac with no battery (a desktop) is always on power.
    static func powerCondition(onBattery: Bool?) -> ItemCondition {
        onBattery == true ? .onBattery : .onPower
    }

    /// Pure: reads the internal battery's power-source state from IOKit descriptions.
    static func onBattery(sources: [[String: Any]]) -> Bool? {
        guard let battery = sources.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }),
              let state = battery[kIOPSPowerSourceStateKey] as? String else { return nil }
        return state == kIOPSBatteryPowerValue
    }

    // MARK: VPN

    /// Pure: a tunnel interface (utun/ipsec/ppp) holding an IPv4 address means a VPN is up.
    /// The system's own utun interfaces carry only IPv6 link-local addresses, so they don't count.
    static func vpnConnected(interfaces: [String]) -> Bool {
        interfaces.contains { name in ["utun", "ipsec", "ppp"].contains { name.hasPrefix($0) } }
    }

    static func ipv4Interfaces() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var names: [String] = []
        var p = head
        while let ifa = p {
            if ifa.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET),
               ifa.pointee.ifa_flags & UInt32(IFF_UP) != 0 {
                names.append(String(cString: ifa.pointee.ifa_name))
            }
            p = ifa.pointee.ifa_next
        }
        return names
    }

    // MARK: Meeting

    public static var calendarAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    private static let store = EKEventStore()   // its own store, used only on `queue` (the shared one is main-thread)

    /// A timed calendar event happening now. Never asks for Calendar access. Call only on `queue`.
    static func inMeeting() -> Bool {
        inMeeting(authorized: calendarAuthorized) {
            let now = Date()
            let store = Self.store
            let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-12 * 3600), end: now.addingTimeInterval(60), calendars: nil)
            return store.events(matching: predicate).contains { !$0.isAllDay && $0.startDate <= now && $0.endDate > now }
        }
    }

    /// Pure: without Calendar access the condition fails open, so "In a Meeting" items
    /// show rather than vanish silently (e.g. after access is revoked).
    static func inMeeting(authorized: Bool, eventNow: () -> Bool) -> Bool {
        authorized ? eventNow() : true
    }
}
