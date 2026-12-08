import AppKit
import Carbon.HIToolbox

/// System-wide shortcuts: ⌃⌥1…9 per Dock (`Behavior.hotkeyDigit`), plus the changeable ones in
/// `ShortcutPrefs` (search, keyboard focus, window switcher), and Esc only while the switcher is open.
/// Uses Carbon's RegisterEventHotKey: event-driven, needs no permission, costs nothing idle.
final class HotKeys {
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?
    /// One short-lived shortcut (the window switcher's ⌥Esc), kept apart so `register` never drops it.
    private var transient: (ref: EventHotKeyRef, action: () -> Void)?
    private static let transientID: UInt32 = 0xFFFF

    private static let digitKeyCodes: [Int: Int] = [
        1: kVK_ANSI_1, 2: kVK_ANSI_2, 3: kVK_ANSI_3, 4: kVK_ANSI_4, 5: kVK_ANSI_5,
        6: kVK_ANSI_6, 7: kVK_ANSI_7, 8: kVK_ANSI_8, 9: kVK_ANSI_9,
    ]

    static let escapeKey = kVK_Escape

    /// Replace all shortcuts: `digits` (1–9 → action) plus fixed ⌃⌥ keys (key code → action).
    /// `custom` entries carry their own Carbon modifiers (e.g. ⌥Tab for the window switcher).
    /// Returns the indices of `custom` entries macOS refused (another app holds the shortcut).
    @discardableResult
    func register(_ digits: [Int: () -> Void], fixed: [Int: () -> Void] = [:],
                  custom: [(code: Int, modifiers: Int, action: () -> Void)] = []) -> Set<Int> {
        unregisterAll()
        let ctrlOpt = controlKey | optionKey
        var all: [(code: Int, modifiers: Int, action: () -> Void)] = fixed.map { ($0.key, ctrlOpt, $0.value) }
        for (digit, action) in digits { if let code = Self.digitKeyCodes[digit] { all.append((code, ctrlOpt, action)) } }
        all += custom
        guard !all.isEmpty else { return [] }
        installHandlerIfNeeded()
        var refused: Set<Int> = []
        let firstCustom = all.count - custom.count
        for (n, entry) in all.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x444B_4D4E), id: UInt32(n + 1))   // 'DKMN'
            if let code = UInt32(exactly: entry.code), let mods = UInt32(exactly: entry.modifiers),
               RegisterEventHotKey(code, mods, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
                actions[UInt32(n + 1)] = entry.action
            } else if n >= firstCustom {
                refused.insert(n - firstCustom)
            }
        }
        return refused
    }

    /// Claim a shortcut only while needed, so e.g. ⌥Esc stays with other apps the rest of the time.
    func setTransient(code: Int, modifiers: Int, action: (() -> Void)?) {
        if let old = transient { UnregisterEventHotKey(old.ref); transient = nil }
        guard let action else { return }
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x444B_4D4E), id: Self.transientID)
        guard let code = UInt32(exactly: code), let mods = UInt32(exactly: modifiers) else { return }
        if RegisterEventHotKey(code, mods, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
            transient = (ref, action)
        }
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let me = Unmanaged<HotKeys>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                ModifierTapMonitor.shared.interrupt()
                if id.id == HotKeys.transientID { me.transient?.action() } else { me.actions[id.id]?() }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    deinit {
        unregisterAll()
        setTransient(code: 0, modifiers: 0, action: nil)
        if let handler { RemoveEventHandler(handler) }
    }
}
