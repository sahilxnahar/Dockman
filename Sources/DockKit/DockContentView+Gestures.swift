import AppKit
import ConfigKit

/// What one trackpad gesture over an app icon asks for.
public enum SwipeAction: Equatable, Sendable {
    case showWindows, hide
    case cycle(forward: Bool)
    /// A mouse wheel notch: keep the old throttled window cycling.
    case wheel
}

/// Turns a stream of scroll events into at most one action per gesture.
/// Deltas are finger directions: +dy is up, +dx is right.
public struct SwipeClassifier: Sendable {
    public static let threshold: CGFloat = 30
    private var dx: CGFloat = 0, dy: CGFloat = 0, fired = false
    public init() {}

    public mutating func feed(phase: NSEvent.Phase, momentum: Bool, dx: CGFloat, dy: CGFloat,
                              precise: Bool) -> SwipeAction? {
        if momentum { return nil }
        guard precise else { return .wheel }
        if phase.contains(.began) { self.dx = 0; self.dy = 0; fired = false }
        if phase.contains(.ended) || phase.contains(.cancelled) { self.dx = 0; self.dy = 0; fired = false; return nil }
        guard phase.contains(.began) || phase.contains(.changed) else { return nil }
        self.dx += dx; self.dy += dy
        guard !fired, max(abs(self.dx), abs(self.dy)) >= Self.threshold else { return nil }
        fired = true
        if abs(self.dy) >= abs(self.dx) { return self.dy > 0 ? .showWindows : .hide }
        return .cycle(forward: self.dx > 0)
    }
}

/// Pinch in on the Dock (summed magnification below −0.3 in one gesture) fires once.
public struct PinchClassifier: Sendable {
    public static let threshold: CGFloat = -0.3
    private var sum: CGFloat = 0, fired = false
    public init() {}

    public mutating func feed(phase: NSEvent.Phase, magnification: CGFloat) -> Bool {
        if phase.contains(.began) { sum = 0; fired = false }
        if phase.contains(.ended) || phase.contains(.cancelled) { sum = 0; fired = false; return false }
        sum += magnification
        guard !fired, sum < Self.threshold else { return false }
        fired = true
        return true
    }
}

/// Per-Dock "Trackpad Gestures" toggle and the one live gesture (there is only one pointer).
@MainActor enum TrackpadGestures {
    private static let enabledViews = NSHashTable<NSView>.weakObjects()
    static var swipe = SwipeClassifier()
    static var pinch = PinchClassifier()

    /// Called on the main thread by `DockController` before cells are built.
    nonisolated static func setEnabled(_ on: Bool, for view: NSView) {
        MainActor.assumeIsolated {
            if on { enabledViews.add(view) } else { enabledViews.remove(view) }
        }
    }
    static func isEnabled(for view: NSView) -> Bool { enabledViews.contains(view) }
}

extension DockContentView {
    /// Scroll over an app icon: trackpad swipes when enabled, otherwise window cycling.
    func scrolled(cell: DockItemCell, item: DockItem, event: NSEvent) {
        guard TrackpadGestures.isEnabled(for: self) else { cycleWindows(for: item, event: event); return }
        let flip: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
        guard let action = TrackpadGestures.swipe.feed(
            phase: event.phase, momentum: event.momentumPhase != [],
            dx: -event.scrollingDeltaX * flip, dy: event.scrollingDeltaY * flip,   // +x reveals the left, so negate: + = finger right
            precise: event.hasPreciseScrollingDeltas) else { return }
        let app = Self.runningApp(for: item)
        switch (action, app) {
        case (.wheel, _): cycleWindows(for: item, event: event)
        case (.showWindows, let app?): AppExpose.show(app); flash(cell, symbol: "arrow.up")
        case (.showWindows, nil): activate(item: item, from: cell); flash(cell, symbol: "arrow.up")
        case (.hide, let app?): app.hide(); flash(cell, symbol: "arrow.down")
        case (.cycle(let forward), let app?):
            AppControl.cycleWindows(of: app, forward: forward)
            flash(cell, symbol: forward ? "arrow.right" : "arrow.left")
        default: break   // other swipes on a closed app do nothing
        }
    }

    /// Pinch in anywhere on the Dock opens the Applications grid.
    public override func magnify(with event: NSEvent) {
        guard TrackpadGestures.isEnabled(for: self) else { super.magnify(with: event); return }
        if TrackpadGestures.pinch.feed(phase: event.phase, magnification: event.magnification) {
            LaunchGrid.shared.show()
        }
    }

    /// A small arrow over the icon that fades out; it drifts the swipe's way unless Reduce Motion is on.
    private func flash(_ cell: DockItemCell, symbol: String) {
        let config = NSImage.SymbolConfiguration(pointSize: max(iconSize * 0.3, 10), weight: .bold)
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let mark = NSImageView(image: image)
        mark.contentTintColor = .white
        mark.shadow = { let s = NSShadow(); s.shadowBlurRadius = 3; s.shadowColor = .black.withAlphaComponent(0.6); return s }()
        mark.sizeToFit()
        mark.frame.origin = NSPoint(x: cell.bounds.midX - mark.frame.width / 2, y: cell.bounds.midY - mark.frame.height / 2)
        cell.addSubview(mark)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let drift: NSPoint = switch symbol {
        case "arrow.up": NSPoint(x: 0, y: 6)
        case "arrow.down": NSPoint(x: 0, y: -6)
        case "arrow.left": NSPoint(x: -6, y: 0)
        default: NSPoint(x: 6, y: 0)
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.45
            mark.animator().alphaValue = 0
            if !still { mark.animator().setFrameOrigin(NSPoint(x: mark.frame.minX + drift.x, y: mark.frame.minY + drift.y)) }
        }, completionHandler: { mark.removeFromSuperview() })
    }
}
