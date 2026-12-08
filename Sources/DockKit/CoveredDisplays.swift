import AppKit

/// Displays the frontmost app covers edge to edge, menu bar included: a game or video player in
/// its own full screen rather than macOS full screen (which gets a Space of its own). An
/// all-desktops Dock hides there the same way it does on a full-screen Space.
public enum CoveredDisplays {
    /// The ids in `displays` (top-left-origin bounds, as the window server gives them) that one of
    /// `frontWindows` covers completely.
    public static func covered(frontWindows: [CGRect], displays: [String: CGRect]) -> Set<String> {
        Set(displays.compactMap { uuid, bounds in frontWindows.contains { $0.contains(bounds) } ? uuid : nil })
    }

    /// Read now from the window server. Dockman itself in front covers nothing. With the menu bar
    /// set to hide itself, an ordinary zoomed window also fills the display, so nothing counts then.
    public static func current() -> Set<String> {
        let menuBarHides = (CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication) as? Bool) ?? false
        guard !menuBarHides, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid()
        else { return [] }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let rects = info.compactMap { w -> CGRect? in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,   // invisible overlays cover nothing
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard !rects.isEmpty else { return [] }
        let displays = Dictionary(NSScreen.screens.compactMap { screen -> (String, CGRect)? in
            guard let uuid = DockController.uuid(for: screen),
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            return (uuid, CGDisplayBounds(number.uint32Value))
        }, uniquingKeysWith: { a, _ in a })
        return covered(frontWindows: rects, displays: displays)
    }
}
