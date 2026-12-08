import AppKit

/// The radial menu's ring: one accessibility button per app around a centre cancel button.
final class RadialMenuView: NSView {
    static let iconSide: CGFloat = 56
    let apps: [String]
    var onPick: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private var slots: [NSButton] = []
    private let centre = NSButton()
    private let reduceMotion: Bool
    private(set) var highlighted: Int?

    var highlightedApp: String? { highlighted.map { apps[$0] } }

    init(frame: NSRect, apps: [String], reduceMotion: Bool) {
        self.apps = apps
        self.reduceMotion = reduceMotion
        super.init(frame: frame)
        wantsLayer = true
        for (i, path) in apps.enumerated() {
            let b = NSButton(image: NSWorkspace.shared.icon(forFile: path), target: self, action: #selector(slotPressed(_:)))
            b.tag = i
            b.isBordered = false
            b.imageScaling = .scaleProportionallyUpOrDown
            b.wantsLayer = true
            b.layer?.cornerRadius = 14
            let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            b.setAccessibilityLabel(name)
            b.toolTip = name
            addSubview(b)
            slots.append(b)
        }
        centre.title = ""
        centre.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Cancel")
        centre.isBordered = false
        centre.target = self
        centre.action = #selector(cancelPressed)
        centre.setAccessibilityLabel("Cancel")
        centre.frame = NSRect(x: bounds.midX - 14, y: bounds.midY - 14, width: 28, height: 28)
        centre.contentTintColor = .secondaryLabelColor
        addSubview(centre)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func frame(forSlot i: Int, spread: Bool) -> NSRect {
        let o = spread ? RadialMath.slotOffsets(count: apps.count)[i] : .zero
        let s = Self.iconSide
        return NSRect(x: bounds.midX + o.x - s / 2, y: bounds.midY + o.y - s / 2, width: s, height: s)
    }

    /// Slide the icons out from the centre; with Reduce Motion, only fade in.
    func appear() {
        if reduceMotion {
            for (i, b) in slots.enumerated() { b.frame = frame(forSlot: i, spread: true) }
            alphaValue = 0
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }
            return
        }
        for (i, b) in slots.enumerated() { b.frame = frame(forSlot: i, spread: false) }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for (i, b) in slots.enumerated() { b.animator().frame = frame(forSlot: i, spread: true) }
        }
    }

    func highlight(_ slot: Int?) {
        guard slot != highlighted else { return }
        highlighted = slot
        for (i, b) in slots.enumerated() {
            b.layer?.backgroundColor = i == slot ? NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor : nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 6, dy: 6))
        NSColor.windowBackgroundColor.withAlphaComponent(0.55).setFill()
        ring.fill()
    }

    /// A click on the ring but off an icon: the sector under it, or cancel near the centre.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let slot = RadialMath.slot(for: CGPoint(x: p.x - bounds.midX, y: p.y - bounds.midY), count: apps.count) {
            onPick?(apps[slot])
        } else {
            onCancel?()
        }
    }

    @objc private func slotPressed(_ sender: NSButton) { onPick?(apps[sender.tag]) }
    @objc private func cancelPressed() { onCancel?() }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Radial menu, \(apps.count) apps" }
}
