import AppKit
import ConfigKit

/// Browser tabs under each window tile, filled in after the panel is up so the preview never waits
/// on AppleScript. Only when turned on in Settings, and only for a browser that is running.
extension WindowPreview {
    static let maxTabRows = 10

    func loadTabs(entries: [Entry], app: NSRunningApplication, content: PreviewContent, cell: NSView, edge: Appearance.Edge) {
        guard BrowserTabPrefs.load().enabled, BrowserTabs.dialect(for: app.bundleIdentifier) != nil, !app.isTerminated else { return }
        let token = generation
        BrowserTabs.Loader.load(app: app) { [weak self, weak content, weak cell] outcome in
            guard let self, let content, let cell, let outcome, token == self.generation,
                  self.panel?.contentView === content else { return }
            switch outcome {
            case .failed:
                return
            case .denied:
                content.addTabNote("To list tabs, allow Dockman to control \(app.localizedName ?? "this browser") in "
                                   + "System Settings ▸ Privacy & Security ▸ Automation.")
            case .windows(let windows):
                let matches = BrowserTabs.match(titles: entries.map(\.title), windows: windows)
                for (i, tile) in content.tiles.enumerated() {
                    guard i < matches.count, let j = matches[i], !windows[j].tabs.isEmpty else { continue }
                    let window = windows[j]
                    tile.addTabList(TabList(window: window) { [weak self] tab in
                        let entry = entries[i]
                        self?.dismiss()
                        BrowserTabs.Loader.select(app: app, window: window, tab: tab) {
                            if let w = entry.window { AppControl.raise(w, in: app) } else { app.activate() }
                        }
                    })
                }
            }
            self.panel?.setFrame(Self.frame(size: content.fittingSize, beside: cell, edge: edge), display: true)
        }
    }
}

extension PreviewContent {
    /// One line of small text at the bottom of the panel.
    func addTabNote(_ text: String) {
        guard let column = subviews.first(where: { $0 is NSStackView }) as? NSStackView else { return }
        let note = NSTextField(wrappingLabelWithString: text)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 240
        column.addArrangedSubview(note)
    }
}

extension PreviewTile {
    /// Adds `list` under the title, as wide as the thumbnail.
    func addTabList(_ list: NSView) {
        guard let stack = subviews.first(where: { $0 is NSStackView }) as? NSStackView,
              let thumb = stack.arrangedSubviews.first else { return }
        stack.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: thumb.widthAnchor).isActive = true
    }
}

/// A window's tabs as small text buttons; the front tab is in bold. Click one to switch to it.
final class TabList: NSStackView {
    init(window: BrowserTabs.Window, onPick: @escaping (Int) -> Void) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 1
        for (k, tab) in window.tabs.prefix(WindowPreview.maxTabRows).enumerated() {
            let title = tab.title.isEmpty ? (tab.url.isEmpty ? "Untitled" : tab.url) : tab.title
            let button = NSButton(title: title, target: nil, action: nil)
            button.isBordered = false
            button.alignment = .left
            button.font = .systemFont(ofSize: 11, weight: tab.title == window.name ? .semibold : .regular)
            button.contentTintColor = .secondaryLabelColor
            (button.cell as? NSButtonCell)?.lineBreakMode = .byTruncatingTail
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.toolTip = tab.url.isEmpty ? nil : tab.url
            button.setAccessibilityLabel("Tab: \(title)")
            let handler = ClosureTarget { onPick(k + 1) }
            button.target = handler
            button.action = #selector(ClosureTarget.fire)
            objc_setAssociatedObject(button, &ClosureTarget.key, handler, .OBJC_ASSOCIATION_RETAIN)
            addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        if window.tabs.count > WindowPreview.maxTabRows {
            let more = NSTextField(labelWithString: "+\(window.tabs.count - WindowPreview.maxTabRows) more")
            more.font = .systemFont(ofSize: 10)
            more.textColor = .tertiaryLabelColor
            addArrangedSubview(more)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
