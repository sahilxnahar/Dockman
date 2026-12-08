import AppKit
import DockKit

extension DockmanController {
    /// Intellihide Docks follow windows, which post nothing when they move: app switches and
    /// a half-second timer (only while such a Dock exists) re-check what is in their way.
    /// Attach-when-touched reads the same windows but only needs a 2 s look, and none at all
    /// while every such Dock is collapsed or slid away.
    func checkIntellihide() {
        let enabled = controllers.values.filter(\.model.enabled)
        let hiding = enabled.filter { $0.model.behavior.autoHide && $0.model.behavior.hiding.mode != .always }
        let attach = enabled.filter { $0.model.behavior.extras.attachWhenTouched }
        let interval: TimeInterval? = !hiding.isEmpty ? 0.5 : !attach.isEmpty ? 2 : nil
        if intellihideTimer?.timeInterval != interval {
            intellihideTimer?.invalidate(); intellihideTimer = nil
            if let interval {
                let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.checkIntellihide() }
                timer.tolerance = interval * 0.3
                RunLoop.main.add(timer, forMode: .common)
                intellihideTimer = timer
            }
        }
        let docks = hiding + attach.filter { dock in dock.wantsAttachCheck && !hiding.contains { $0 === dock } }
        guard !docks.isEmpty else { return }
        let windows = Intellihide.currentWindows()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        docks.forEach { $0.updateIntellihide(windows: windows, frontPID: front) }
    }

    /// "One dot per window": window counts post nothing, so they ride app switches and the 2 s timer.
    func checkWindowCounts() {
        guard config.docks.contains(where: { $0.enabled && $0.behavior.extras.dotPerWindow }) else { return }
        if WindowCounts.refresh() { refreshActivity() }
    }
}
