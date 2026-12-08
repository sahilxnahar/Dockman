import AppKit

/// The smart mark on an icon's top-left corner (the red unread badge keeps the top-right).
/// Shape and colour both carry the meaning: an orange triangle for "not responding", a blue
/// capsule with a symbol and countdown for a meeting; VoiceOver hears it in the cell's label.
final class SmartMarkView: NSView {
    let mark: SmartMark

    init(mark: SmartMark, iconSize: CGFloat) {
        self.mark = mark
        let h = max(12, round(iconSize * 0.28))
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: h * 0.6, weight: .bold)
        let image = NSImageView(image: NSImage(systemSymbolName: mark.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig) ?? NSImage())
        let symbolW = ceil(image.intrinsicContentSize.width)
        let label = mark.text.map { NSTextField(labelWithString: $0) }
        label?.font = .systemFont(ofSize: h * 0.62, weight: .bold)
        label?.textColor = .white
        let textW = label.map { ceil($0.intrinsicContentSize.width) + 2 } ?? 0
        let pad = h * 0.22
        let w = label == nil ? h : pad * 2 + symbolW + textW
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: h))
        wantsLayer = true
        layer?.cornerRadius = h / 2
        switch mark {
        case .notResponding:
            layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
            image.contentTintColor = .systemOrange
        case .meeting:
            layer?.backgroundColor = NSColor.systemBlue.cgColor
            image.contentTintColor = .white
        }
        image.frame = label == nil ? bounds : NSRect(x: pad, y: 0, width: symbolW, height: h)
        addSubview(image)
        if let label {
            label.frame = NSRect(x: pad + symbolW + 1, y: (h - label.intrinsicContentSize.height) / 2,
                                 width: textW, height: label.intrinsicContentSize.height)
            addSubview(label)
        }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
}

extension DockItemCell {
    /// Follow `SmartBadges` for this app (a standardized path) and show its mark.
    func trackSmartBadge(path: String) {
        smartBadgePath = path
        NotificationCenter.default.addObserver(self, selector: #selector(smartBadgesChanged),
                                               name: SmartBadges.changed, object: nil)
        SmartBadges.track(self)
        showSmartMark(SmartBadges.current[path])
    }

    @objc func smartBadgesChanged() {
        showSmartMark(smartBadgePath.flatMap { SmartBadges.current[$0] })
    }

    func showSmartMark(_ mark: SmartMark?) {
        guard smartMarkView?.mark != mark else { return }
        smartMarkView?.removeFromSuperview()
        smartMarkView = nil
        if let mark {
            let view = SmartMarkView(mark: mark, iconSize: iconSize)
            let h = view.frame.height
            view.setFrameOrigin(NSPoint(x: -h * 0.2, y: Self.dotZone + iconSize - h * 0.85))
            addSubview(view)
            smartMarkView = view
        }
        setAccessibilityLabel(Self.accessibilityLabel(name: displayName, badge: badgeText, mark: mark))
    }

    /// "Mail, 3 unread, not responding": name, unread count, then the smart mark.
    nonisolated static func accessibilityLabel(name: String?, badge: String?, mark: SmartMark?) -> String {
        [name, badge.flatMap { $0.isEmpty ? nil : "\($0) unread" }, mark?.accessibilityText]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
