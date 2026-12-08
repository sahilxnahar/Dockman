import AppKit

extension DockContentView {
    /// Re-marks the keyboard-focused cell after a rebuild, clamped if cells went away.
    /// No new VoiceOver announcement: the focus did not move.
    func restoreKeyboardFocus() {
        guard let index = keyboardIndex else { return }
        let focusable = focusableViews
        guard !focusable.isEmpty else { endKeyboardFocus(returnToApp: true); return }
        keyboardIndex = min(index, focusable.count - 1)
        for (i, view) in focusable.enumerated() { (view as? DockItemCell)?.setKeyboardFocus(i == keyboardIndex) }
    }
}
