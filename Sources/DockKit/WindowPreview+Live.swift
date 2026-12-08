import AppKit
import ScreenCaptureKit

/// Allows one capture at a time; a tick that arrives mid-capture, or while Reduce Motion is on, is skipped.
struct LiveRefreshGate {
    private(set) var inFlight = false

    mutating func begin(reduceMotion: Bool) -> Bool {
        guard !inFlight, !reduceMotion else { return false }
        inFlight = true
        return true
    }

    mutating func end() { inFlight = false }

    private var cursor = 0
    /// Which tiles to refresh this tick: all of them up to `limit`, otherwise the next `limit` in turn,
    /// so a big app costs at most `limit` screenshots a second.
    mutating func batch(count: Int, limit: Int = 4) -> [Int] {
        guard count > limit else { return Array(0..<count) }
        let picked = (0..<limit).map { (cursor + $0) % count }
        cursor = (cursor + limit) % count
        return picked
    }
}

extension WindowPreview {
    static let liveInterval: TimeInterval = 1

    func startLive() {
        stopLive()
        let timer = Timer(timeInterval: Self.liveInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.liveTick() }
        }
        // .common so the thumbnails keep moving while the pointer tracks inside the panel.
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    func stopLive() {
        liveTimer?.invalidate()
        liveTimer = nil
    }

    func liveTick() {
        // The icon went away under the pointer (app quit, Dock reloaded or hidden): no exit event comes.
        if owner?.window == nil { dismiss(); return }
        guard let panel, panel.isVisible, let content = panel.contentView as? PreviewContent else { stopLive(); return }
        let all = content.tiles.filter { $0.windowID != nil }
        guard !all.isEmpty,
              liveGate.begin(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) else { return }
        let tiles = liveGate.batch(count: all.count).map { all[$0] }
        let token = generation
        Task { @MainActor in
            defer { self.liveGate.end() }
            guard let shareable = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            else { return }
            for tile in tiles {
                guard token == self.generation else { return }
                guard let window = shareable.windows.first(where: { $0.windowID == tile.windowID }),
                      let image = await Self.thumbnail(of: window) else { continue }
                // The panel may have hidden or switched apps while this frame was being captured.
                guard token == self.generation else { return }
                tile.setThumbnail(image)
            }
        }
    }
}
