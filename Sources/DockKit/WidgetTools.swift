import AppKit
import ConfigKit
import CoreAudio
import CoreMediaIO
import IOKit.pwr_mgt

/// The tool widgets: Now Playing, Timer, Calculator, Color Picker, Keep Awake and Mic & Camera.
/// A click does the quick job; a press and hold opens the card (WidgetTools+Cards).
/// Nothing ticks until one of them is on a Dock, and each stops when it no longer needs to.
public enum WidgetTools {
    public static let kinds: Set<WidgetKind> = [.nowPlaying, .timer, .calculator, .colorPicker, .keepAwake, .micCamera]
    /// Kinds whose icon shows live state and redraws on `DockWidgets.changed`.
    static let liveKinds: [WidgetKind] = [.nowPlaying, .timer, .keepAwake, .micCamera]

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func post(_ kind: WidgetKind) { NotificationCenter.default.post(name: DockWidgets.changed, object: kind) }

    /// Start whatever keeps `kind`'s icon current (idempotent).
    static func startUpdates(for kind: WidgetKind) {
        switch kind {
        case .micCamera: startPolling()
        case .nowPlaying: startPolling(); NowPlaying.refresh()
        default: break
        }
    }

    /// The quick job. False when the click should open the card instead.
    static func click(_ kind: WidgetKind) -> Bool {
        switch kind {
        case .nowPlaying: NowPlaying.send(.playPause); return true
        case .timer: Countdown.toggle(); return true
        case .colorPicker: ColorPick.sample(); return true
        case .keepAwake: KeepAwake.set(minutes: KeepAwake.isOn ? nil : 0); return true
        case .calculator, .micCamera: return false
        default: return false
        }
    }

    // MARK: Icons

    static func image(for kind: WidgetKind, size: CGFloat) -> NSImage? {
        switch kind {
        case .timer:
            return DockWidgets.tileImage(size: size, top: Countdown.isRunning ? "TIMER" : "PAUSED", main: Countdown.text)
        case .keepAwake:
            return symbol(KeepAwake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer", size: size, tint: KeepAwake.isOn ? .systemOrange : nil)
        case .micCamera:
            let (mic, cam) = (MicCamera.micInUse, MicCamera.cameraInUse)
            let name = cam && mic ? "web.camera.fill" : cam ? "video.fill" : mic ? "mic.fill" : "mic.slash"
            return symbol(name, size: size, tint: mic || cam ? .systemRed : nil)
        case .nowPlaying:
            return symbol(NowPlaying.current?.playing == true ? "pause.circle.fill" : "play.circle.fill", size: size, tint: .systemPink)
        default:
            return nil
        }
    }

    static func accessibilityText(for kind: WidgetKind) -> String? {
        switch kind {
        case .timer: return "Timer, \(Countdown.text)" + (Countdown.isRunning ? ", running" : "")
        case .keepAwake: return "Keep Awake, " + (KeepAwake.isOn ? "on" : "off")
        case .micCamera:
            return "Microphone " + (MicCamera.micInUse ? "in use" : "not in use") + ", camera " + (MicCamera.cameraInUse ? "in use" : "not in use")
        case .nowPlaying:
            guard let t = NowPlaying.current else { return "Now Playing, nothing playing" }
            return "Now Playing, \(t.title)" + (t.artist.isEmpty ? "" : " by \(t.artist)") + (t.playing ? "" : ", paused")
        default: return nil
        }
    }

    private static func symbol(_ name: String, size: CGFloat, tint: NSColor?) -> NSImage? {
        var config = NSImage.SymbolConfiguration(pointSize: size * 0.55, weight: .regular)
        config = config.applying(.init(paletteColors: [tint ?? .secondaryLabelColor]))
        guard let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = rect.insetBy(dx: size * 0.06, dy: size * 0.06)
            let path = NSBezierPath(roundedRect: inset, xRadius: size * 0.22, yRadius: size * 0.22)
            NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.stroke()
            let g = glyph.size
            glyph.draw(in: NSRect(x: rect.midX - g.width / 2, y: rect.midY - g.height / 2, width: g.width, height: g.height))
            return true
        }
    }

    // MARK: Polling (Mic & Camera, Now Playing): every 3 s while either is on a Dock

    private static var pollTimer: Timer?
    private static func startPolling() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { _ in
            let mic = DockWidgets.isLive(.micCamera), music = DockWidgets.isLive(.nowPlaying)
            guard mic || music else { pollTimer?.invalidate(); pollTimer = nil; return }
            if mic { MicCamera.refresh() }
            if music { NowPlaying.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        MicCamera.refresh()
    }
}

// MARK: - Timer

enum Countdown {
    static var duration: TimeInterval = 25 * 60
    private(set) static var remaining: TimeInterval = 25 * 60
    private static var endDate: Date?
    private static var ticker: Timer?
    static var isRunning: Bool { endDate != nil }

    static var text: String {
        let left = Int((endDate.map { max($0.timeIntervalSinceNow, 0) } ?? remaining).rounded(.up))
        return left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60)
                            : String(format: "%d:%02d", left / 60, left % 60)
    }

    static func toggle() { isRunning ? pause() : start() }

    static func set(minutes: Int) {
        stop()
        duration = TimeInterval(minutes * 60)
        remaining = duration
        start()
    }

    static func reset() { stop(); remaining = duration; WidgetTools.post(.timer) }

    private static func start() {
        if remaining <= 0 { remaining = duration }
        endDate = Date().addingTimeInterval(remaining)
        let timer = Timer(timeInterval: 1, repeats: true) { _ in tick() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        WidgetTools.post(.timer)
    }
    private static func pause() {
        if let endDate { remaining = max(endDate.timeIntervalSinceNow, 0) }
        stop()
        WidgetTools.post(.timer)
    }
    private static func stop() { ticker?.invalidate(); ticker = nil; endDate = nil }

    private static func tick() {
        guard let endDate else { return }
        if endDate.timeIntervalSinceNow <= 0 {
            stop()
            remaining = 0
            NSSound(named: "Glass")?.play()
            NSApp.requestUserAttention(.informationalRequest)
            if let el = NSApp.windows.first {
                NSAccessibility.post(element: el, notification: .announcementRequested,
                                     userInfo: [.announcement: "Timer finished", .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
        WidgetTools.post(.timer)
    }
}

// MARK: - Keep Awake

enum KeepAwake {
    private static var assertion: IOPMAssertionID = 0
    private static var until: Timer?
    private(set) static var endsAt: Date?
    static var isOn: Bool { assertion != 0 }

    /// nil turns it off; 0 keeps the Mac awake until turned off; otherwise for that many minutes.
    static func set(minutes: Int?) {
        until?.invalidate(); until = nil; endsAt = nil
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        if let minutes {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Dockman Keep Awake" as CFString, &id) == kIOReturnSuccess {
                assertion = id
            }
            if minutes > 0, assertion != 0 {
                endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
                let t = Timer(timeInterval: TimeInterval(minutes * 60), repeats: false) { _ in set(minutes: nil) }
                RunLoop.main.add(t, forMode: .common)
                until = t
            }
        }
        WidgetTools.post(.keepAwake)
    }
}

// MARK: - Color Picker

enum ColorPick {
    private static let key = "colorPickerRecent"
    static var recent: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func sample() {
        NSColorSampler().show { color in
            guard let color else { return }
            remember(hex(color))
        }
    }
    static func remember(_ hex: String) {
        WidgetTools.copy(hex)
        UserDefaults.standard.set(Array(([hex] + recent.filter { $0 != hex }).prefix(12)), forKey: key)
        DockSound.play(.drop)
    }
    static func hex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "#000000" }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}

// MARK: - Mic & Camera

enum MicCamera {
    private(set) static var micInUse = false
    private(set) static var cameraInUse = false
    private static let queue = DispatchQueue(label: "WidgetTools.micCamera")

    static func refresh() {
        queue.async {
            let mic = inputRunning(), cam = cameraRunning()
            DispatchQueue.main.async {
                guard mic != micInUse || cam != cameraInUse else { return }
                micInUse = mic; cameraInUse = cam
                WidgetTools.post(.micCamera)
            }
        }
    }

    private static func inputRunning() -> Bool {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }

    private static func cameraRunning() -> Bool {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size = UInt32(0)
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == 0, size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used = UInt32(0)
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) == 0 else { return false }
        address.mSelector = CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
        return devices.contains { id in
            var running = UInt32(0)
            var got = UInt32(0)
            return CMIOObjectGetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &running) == 0 && running != 0
        }
    }
}

// MARK: - Now Playing

enum NowPlaying {
    struct Track: Equatable { let app: String; let title: String; let artist: String; let playing: Bool }
    private(set) static var current: Track?
    private static let queue = DispatchQueue(label: "WidgetTools.nowPlaying")
    private static let players = [("com.apple.Music", "Music"), ("com.spotify.client", "Spotify")]

    enum Key: Int32 { case playPause = 16, next = 17, previous = 18 }

    /// A media key, as from the keyboard: it goes to whichever app macOS is playing from.
    static func send(_ key: Key) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key.rawValue << 16) | ((down ? 0xA : 0xB) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, subtype: 8, data1: data1, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { refresh() }
    }

    /// NSAppleScript must stay on the main thread, where a busy player could stall the Dock, so ask
    /// through osascript on this queue instead; Dockman is still the app macOS asks permission for.
    private static func osascript(_ source: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// Ask Music or Spotify (only if already running, so nothing is launched) what is playing.
    static func refresh() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let apps = players.filter { running.contains($0.0) }.map(\.1)
        queue.async {
            var found: Track?
            for app in apps {
                let source = """
                with timeout of 2 seconds
                  tell application "\(app)"
                    if player state is stopped then return ""
                    return (name of current track) & (ASCII character 31) & (artist of current track) & (ASCII character 31) & ((player state is playing) as text)
                  end tell
                end timeout
                """
                guard let out = osascript(source), !out.isEmpty else { continue }
                let parts = out.components(separatedBy: "\u{1F}")
                guard parts.count == 3 else { continue }
                let track = Track(app: app, title: parts[0], artist: parts[1], playing: parts[2] == "true")
                if track.playing || found == nil { found = track }
                if track.playing { break }
            }
            DispatchQueue.main.async {
                guard found != current else { return }
                current = found
                WidgetTools.post(.nowPlaying)
            }
        }
    }
}
