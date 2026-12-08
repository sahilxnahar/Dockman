import AppKit
import ConfigKit

/// Which running-zone apps fold into the "Open Apps" stack: those with a bundle, once each, in zone order.
public enum OpenAppsStack {
    public static func members(_ zoneApps: [RunningAppInfo]) -> [RunningAppInfo] {
        var seen = Set<String>()
        return zoneApps.filter { $0.bundlePath.map { seen.insert($0).inserted } ?? false }
    }
}

/// ⌥ opens the preview only on a real ⌥-click: VoiceOver's press (⌃⌥Space) also arrives with ⌥ held.
public enum PreviewClick {
    public static func optionOpensPreview(trigger: DockExtras.PreviewTrigger, eventType: NSEvent.EventType?,
                                          modifiers: NSEvent.ModifierFlags) -> Bool {
        trigger == .optionClick && eventType == .leftMouseUp && modifiers.contains(.option)
    }
}

// The "Open Apps" stack and the long-press / ⌥-click window-preview triggers.
extension DockContentView {
    /// One cell standing in for every unpinned running app; click lists them.
    func makeOpenAppsCell(_ apps: [RunningAppInfo]) -> DockItemCell {
        let cell = DockItemCell(item: .runningAppsZone, modelIndex: nil, iconSize: iconSize, edge: edge,
                                customIcon: "sf:square.stack.3d.up", labelOverride: "Open Apps")
        cell.magnificationEnabled = magnify
        cell.hoverEffect = hoverEffect
        cell.motionSpeed = motionSpeed
        cell.badgeText = "\(apps.count)"
        cell.setAccessibilityLabel("Open Apps, \(apps.count) \(apps.count == 1 ? "app" : "apps")")
        cell.onActivate = { [weak self, weak cell] in
            guard let self, let cell else { return }
            cell.playPress()
            self.openAppsMenu(apps).popUp(positioning: nil, at: NSPoint(x: cell.bounds.midX, y: cell.bounds.maxY), in: cell)
        }
        return cell
    }

    /// Choosing an app activates it; with ⌥ held each item becomes "Hide …".
    func openAppsMenu(_ apps: [RunningAppInfo]) -> NSMenu {
        let menu = NSMenu()
        for app in apps {
            guard let path = app.bundlePath else { continue }
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 16, height: 16)
            for hide in [false, true] {
                let mi = menu.addItem(withTitle: hide ? "Hide \(app.name)" : app.name,
                                      action: #selector(openAppsPick(_:)), keyEquivalent: "")
                mi.target = self
                mi.image = icon
                mi.representedObject = path
                if hide { mi.keyEquivalentModifierMask = .option; mi.isAlternate = true }
            }
        }
        return menu
    }

    @objc func openAppsPick(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        let item = DockItem.app(bundlePath: path, label: nil)
        if sender.isAlternate { Self.runningApp(for: item)?.hide() } else { onActivateItem?(item) }
    }

    /// Wires the window preview to hover, a long press, or ⌥-click, per `previewTrigger`.
    func installPreviewTrigger(on cell: DockItemCell, item: DockItem, appPath: String) {
        let edge = edge
        guard previewTrigger == .hover else {
            // Other triggers open it on demand; leaving the icon still closes it as before.
            cell.onHover = { [weak cell] inside in
                guard let cell, !inside else { return }
                WindowPreview.shared.hover(cell, appPath: appPath, edge: edge, inside: false)
            }
            if previewTrigger == .longPress {
                cell.onLongPress = { [weak cell] in
                    guard let cell, Self.runningApp(for: item) != nil else { return false }
                    // The hold already waited; open now rather than after the hover delay.
                    WindowPreview.shared.hover(cell, appPath: appPath, edge: edge, inside: true, delay: 0)
                    return true
                }
            }
            return
        }
        cell.onHover = { [weak cell] inside in
            guard let cell else { return }
            WindowPreview.shared.hover(cell, appPath: appPath, edge: edge, inside: inside)
        }
    }

    /// True when this click was a ⌥-click preview trigger and opened the preview instead.
    /// (A long press is swallowed by the cell itself, so its release never gets here.)
    func clickOpensPreview(_ cell: DockItemCell, item: DockItem) -> Bool {
        let event = NSApp.currentEvent
        guard windowPreviews, let appPath = item.appPath,
              PreviewClick.optionOpensPreview(trigger: previewTrigger, eventType: event?.type,
                                              modifiers: event?.modifierFlags ?? []),
              Self.runningApp(for: item) != nil else { return false }
        WindowPreview.shared.hover(cell, appPath: appPath, edge: edge, inside: true)
        return true
    }
}
