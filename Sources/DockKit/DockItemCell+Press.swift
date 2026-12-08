import AppKit

/// Click, drag-to-reorder and the optional long press (window preview) on a Dock icon.
extension DockItemCell {
    public override func mouseDragged(with event: NSEvent) {
        let dx = event.locationInWindow.x - downPoint.x
        let dy = event.locationInWindow.y - downPoint.y
        guard dx * dx + dy * dy > 36 else { return }
        cancelLongPress()
        guard item.isUserManaged, modelIndex != nil, !dragging else { return }
        if pressConsumed { WindowPreview.shared.dismiss() }
        dragging = true
        onBeginDrag?(self, event)
    }

    public override func mouseUp(with event: NSEvent) {
        cancelLongPress()
        if !dragging, !pressConsumed { onActivate?() }
    }

    func startLongPress() {
        pressConsumed = false
        cancelLongPress()
        guard onLongPress != nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.longPressFired() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pressTimer = timer
    }

    func cancelLongPress() {
        pressTimer?.invalidate()
        pressTimer = nil
    }

    private func longPressFired() {
        pressTimer = nil
        // A cell replaced by a refresh mid-press is off screen: drop the press, open nothing.
        guard window != nil, superview != nil, let onLongPress else { return }
        pressConsumed = onLongPress()
    }
}
