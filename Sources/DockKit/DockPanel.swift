import AppKit
import ConfigKit

/// The borderless, non-activating window that hosts a Dock's contents.
/// Clicking items never makes Dockman the active app (docs/02 §3.1, docs/05 R-6).
public final class DockPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Sit at the system Dock's window level by default.
        // One above it, so a hidden macOS Dock that peeks stays behind Dockman's.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        // Space membership is managed explicitly via SkyLight in pinned mode, so
        // we deliberately omit .canJoinAllSpaces here (the controller adds it only
        // for all-spaces docks).
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
    }

    /// An always-shown Dock against a screen edge: snapped windows keep clear of it.
    public var reservesScreenSpace = false

    /// Frames of the Docks on the active Space that snapped windows must not cover: the bar
    /// itself, not the transparent headroom kept for magnified icons.
    static var reservedFrames: [NSRect] {
        NSApp.windows.compactMap { w in
            guard let p = w as? DockPanel, p.reservesScreenSpace, p.isVisible, p.isOnActiveSpace else { return nil }
            guard let v = p.contentView as? DockContentView else { return p.frame }
            let headroom = Magnifier.headroom(iconSize: v.iconSize, enabled: v.magnify, maxScale: v.magnifyScale)
            return resting(p.frame, edge: v.edge, headroom: headroom)
        }
    }

    /// `frame` minus `headroom` on the side facing away from the Dock's screen edge.
    static func resting(_ frame: NSRect, edge: Appearance.Edge, headroom: CGFloat) -> NSRect {
        var r = frame
        let h = min(max(headroom, 0), edge == .left || edge == .right ? r.width : r.height)
        switch edge {
        case .bottom: r.size.height -= h
        case .top: r.origin.y += h; r.size.height -= h
        case .left: r.size.width -= h
        case .right: r.origin.x += h; r.size.width -= h
        }
        return r
    }

    /// True only while the Dock has keyboard focus (⌃⌥0); clicks never make it key.
    public var allowsKeyboardFocus = false
    public override var canBecomeKey: Bool { allowsKeyboardFocus }
    public override var canBecomeMain: Bool { false }
}
