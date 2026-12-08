import AppKit
import ScreenCaptureKit

/// "Copy Window Image" / "Share Window Image…" on a preview tile. Captures that one window at full
/// resolution with ScreenCaptureKit; everything stays on this Mac until the user picks a share target.
/// Never asks for Screen Recording: without it the items are disabled with a note.
@MainActor
public enum WindowShare {
    /// Desktop AI apps that take a pasted image; "Open in …" copies the image and brings the app forward.
    static let pasteApps = [("Claude", "com.anthropic.claudefordesktop"), ("ChatGPT", "com.openai.chat")]

    static func menuItems(for tile: PreviewTile, title: String) -> [NSMenuItem] {
        let copy = NSMenuItem(title: "Copy Window Image", action: nil, keyEquivalent: "")
        let share = NSMenuItem(title: "Share Window Image…", action: nil, keyEquivalent: "")
        guard CGPreflightScreenCaptureAccess(), let id = tile.windowID else {
            let note = NSMenuItem(title: CGPreflightScreenCaptureAccess()
                                  ? "This window can't be captured while minimized"
                                  : "Needs Screen Recording permission", action: nil, keyEquivalent: "")
            [copy, share, note].forEach { $0.isEnabled = false }
            return [copy, share, note]
        }
        // Remember where the tile is now: the preview panel may close before the capture finishes.
        let anchor = tile.window.map { $0.convertToScreen(tile.convert(tile.bounds, to: nil)) } ?? .zero
        bind(copy) { Task { if let png = await png(of: id) { put(png) } } }
        bind(share) { Task { if let png = await png(of: id) { showPicker(png: png, title: title, at: anchor) } } }
        var items = [copy, share]
        for (name, bundleID) in pasteApps {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            let open = NSMenuItem(title: "Open in \(name)", action: nil, keyEquivalent: "")
            open.toolTip = "Copies the window image and opens \(name); paste it into a chat."
            bind(open) {
                Task {
                    guard let png = await png(of: id) else { return NSSound.beep() }
                    put(png)
                    NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
                }
            }
            items.append(open)
        }
        return items
    }

    private static func bind(_ item: NSMenuItem, _ action: @escaping @MainActor () -> Void) {
        let target = ClosureTarget { MainActor.assumeIsolated { action() } }
        item.target = target
        item.action = #selector(ClosureTarget.fire)
        objc_setAssociatedObject(item, &ClosureTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
    }

    /// The window at its full pixel size, as PNG; nil if it is gone or capture is not allowed.
    static func png(of windowID: CGWindowID) async -> Data? {
        guard CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
              let window = content.windows.first(where: { $0.windowID == windowID }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(SCShareableContent.info(for: filter).pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = max(Int(window.frame.width * scale), 1)
        config.height = max(Int(window.frame.height * scale), 1)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func put(_ png: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
    }

    // MARK: Share picker

    /// Holds the invisible anchor window and the picker's delegate until the picker closes.
    private static var sharing: (window: NSPanel, delegate: PickerDone)?

    nonisolated static var shareRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Dockman Share", isDirectory: true)
    }

    /// Deletes earlier shared images: all of them at launch, and before each share only those
    /// older than `olderThan` seconds, so a share service still reading the last one keeps it.
    public nonisolated static func cleanUp(olderThan age: TimeInterval = 0) {
        let fm = FileManager.default
        guard age > 0 else { try? fm.removeItem(at: shareRoot); return }
        let dirs = (try? fm.contentsOfDirectory(at: shareRoot, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for dir in dirs {
            let created = (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if Date().timeIntervalSince(created) > age { try? fm.removeItem(at: dir) }
        }
    }

    /// Writes the image, private to this user, into a fresh folder of its own so a share service
    /// still reading an earlier file is never overwritten. Returns nil on failure.
    nonisolated static func writeShareFile(_ png: Data, title: String) -> URL? {
        cleanUp(olderThan: 600)
        let fm = FileManager.default
        let dir = shareRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = dir.appendingPathComponent(fileName(for: title))
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil,
              fm.createFile(atPath: file.path, contents: png, attributes: [.posixPermissions: 0o600]) else { return nil }
        return file
    }

    private static func showPicker(png: Data, title: String, at rect: NSRect) {
        guard let file = writeShareFile(png, title: title) else { return NSSound.beep() }
        WindowPreview.shared.dismiss()
        sharing?.window.orderOut(nil)
        // A clear panel where the tile was, so the picker opens there even though the preview closed.
        let frame = rect.isEmpty ? NSRect(origin: NSEvent.mouseLocation, size: NSSize(width: 1, height: 1)) : rect
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        let delegate = PickerDone { chosen in
            sharing?.window.orderOut(nil); sharing = nil
            // Nobody took the file; a chosen service may still be reading it, so that one waits for the next share.
            if !chosen { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
        sharing = (panel, delegate)
        let picker = NSSharingServicePicker(items: [file])
        picker.delegate = delegate
        guard let view = panel.contentView else { return }
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    /// "<window title>.png", safe as a file name (no "/", ":", "\" or control characters, at most
    /// 80 characters before ".png"); falls back to "Window.png".
    nonisolated static func fileName(for title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return (cleaned.isEmpty ? "Window" : String(cleaned.prefix(80))) + ".png"
    }
}

private final class PickerDone: NSObject, NSSharingServicePickerDelegate {
    let done: @MainActor (_ chosen: Bool) -> Void
    init(_ done: @escaping @MainActor (_ chosen: Bool) -> Void) { self.done = done }
    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // Called with nil when the picker is dismissed without a choice.
        MainActor.assumeIsolated { done(service != nil) }
    }
}
