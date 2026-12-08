import AppKit
import ConfigKit

/// Plain-text facts for a bug report: versions, permissions, displays and Dock settings.
/// Leaves out item paths and Dock contents, so it is safe to paste in a public issue.
enum Diagnostics {
    @MainActor
    static func report(_ controller: DockmanController) -> String {
        let info = Bundle.main.infoDictionary
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let g = controller.config.global
        var lines = [
            "Dockman \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))",
            "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "Mode: \(g.mode?.rawValue ?? "not chosen"), hide macOS Dock: \(g.hideSystemDock)",
            "Accessibility: \(AXIsProcessTrusted() ? "granted" : "not granted")",
            "Screen Recording: \(CGPreflightScreenCaptureAccess() ? "granted" : "not granted")",
            "Displays: " + NSScreen.screens.map { "\(Int($0.frame.width))×\(Int($0.frame.height))@\(Int($0.backingScaleFactor))x" }
                .joined(separator: ", "),
            "Docks: \(controller.config.docks.count)",
        ]
        for (n, d) in controller.config.docks.enumerated() {
            lines.append("  \(n + 1). \(d.enabled ? "on" : "off"), \(d.appearance.edge.rawValue), \(d.binding.mode.rawValue), "
                + "\(d.items.count) items, icon \(Int(d.appearance.iconSize)), style \(d.appearance.style.rawValue), "
                + "auto-hide \(d.behavior.autoHide), hide \(d.behavior.hiding.mode.rawValue)")
        }
        return lines.joined(separator: "\n")
    }
}
