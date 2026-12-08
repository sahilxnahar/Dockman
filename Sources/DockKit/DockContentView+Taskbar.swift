import AppKit
import ConfigKit

// Taskbar mode: the running-apps zone as labelled, equal-width window chips.
extension DockContentView {
    /// Chips only on a row Dock; a side Dock keeps icons (chips would need a column of labels).
    var showsTaskbarChips: Bool { taskbar.show == .taskbar && !vertical }

    /// Apps in the order the Dock shows them: pinned items first, then the running zone.
    static func appOrder(items: [DockItem], zone: [RunningAppInfo]) -> [String] {
        items.flatMap { item -> [String] in
            switch item {
            case .app(let path, _): return [path]
            case .appGroup(_, let apps): return apps
            default: return []
            }
        } + zone.compactMap(\.bundlePath)
    }

    /// Chips for this display's windows, fitted into `available` points; returns them and their total length.
    func makeTaskbarChips(zone: [RunningAppInfo], available: CGFloat) -> (views: [NSView], length: CGFloat) {
        let screens = NSScreen.screens.map(\.frame)
        guard let screen = screenFrame ?? window?.screen?.frame else { return ([], 0) }
        let all = taskbar.currentDesktopOnly ? TaskbarWindows.all.filter { !$0.otherDesktop } : TaskbarWindows.all
        let windows = Taskbar.windows(all, on: screen, screens: screens,
                                      appOrder: Self.appOrder(items: items, zone: zone), previous: taskbarOrder)
        taskbarOrder = windows.map(\.key)
        let chips = Taskbar.chips(windows, groupByApp: taskbar.groupByApp)
        let fit = Taskbar.fit(count: chips.count, preferred: CGFloat(taskbar.chipWidth), available: available,
                              gap: Self.gap, minimum: CGFloat(TaskbarPrefs.widthRange.lowerBound))
        let views: [NSView] = chips.prefix(fit.shown).map { chip in
            TaskbarChipView(chip: chip, width: fit.width, height: iconSize)
        }
        let length = views.isEmpty ? 0 : CGFloat(views.count) * (fit.width + Self.gap) - Self.gap
        return (views, length)
    }

    /// Running apps with no chip on this display still show as icons, so they stay reachable.
    func appsWithoutChips(_ zone: [RunningAppInfo], chips: [NSView]) -> [RunningAppInfo] {
        let shown = Set(chips.compactMap { ($0 as? TaskbarChipView)?.chip.appPath })
        return zone.filter { $0.bundlePath.map { !shown.contains($0) } ?? false }
    }
}

/// One chip: app icon and window title (or app name and window count when grouped).
final class TaskbarChipView: NSView {
    let chip: Taskbar.Chip

    init(chip: Taskbar.Chip, width: CGFloat, height: CGFloat) {
        self.chip = chip
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let appName = ((chip.appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        let side = min(height - 12, 28)
        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: chip.appPath))
        icon.imageScaling = .scaleProportionallyUpOrDown
        let text = chip.windows.count == 1 ? chip.windows[0].title : "\(appName)  \(chip.windows.count)"
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingTail
        label.font = .systemFont(ofSize: 12, weight: chip.isActive ? .semibold : .regular)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [icon, label])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: height),
            icon.widthAnchor.constraint(equalToConstant: side),
            icon.heightAnchor.constraint(equalToConstant: side),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        wantsLayer = true
        layer?.cornerRadius = 8
        applyColors()
        alphaValue = chip.allMinimized ? 0.5 : chip.allElsewhere ? 0.7 : 1
        toolTip = text
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(Taskbar.accessibilityLabel(chip, appName: appName))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Active stands out by fill and border, not colour alone; minimised windows are dimmed in place.
    /// Layer colours are fixed CGColors, so they are re-resolved when light/dark mode changes.
    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (chip.isActive ? NSColor.controlAccentColor.withAlphaComponent(0.35)
                                                    : NSColor.labelColor.withAlphaComponent(0.08)).cgColor
            layer?.borderWidth = chip.isActive || DockAccess.highContrast ? 1.5 : 0
            layer?.borderColor = (chip.isActive ? NSColor.controlAccentColor : NSColor.labelColor).cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    // Clicks only change windows, never the layout, so there is no motion for Reduce Motion to remove.
    override func mouseDown(with event: NSEvent) {}   // claim the click so mouseUp comes here
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        press()
    }
    override func accessibilityPerformPress() -> Bool { press(); return true }

    private func press() {
        let focused = chip.windows.firstIndex(where: \.focused)
        guard let click = Taskbar.click(minimized: chip.windows.map(\.minimized), focused: focused) else { return }
        TaskbarWindows.perform(click, on: chip)
    }
}
