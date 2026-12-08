import AppKit

extension DockContentView {
    /// Files dropped on the File Actions tile pop its action menu. False when the drop is not for it
    /// (another target, or an internal reorder drag), so the normal drop handling runs.
    func performFileActionsDrop(_ pb: NSPasteboard, at point: NSPoint) -> Bool {
        guard let cell = dropTarget(at: point), cell.item == .widget(.fileActions) else { return false }
        cell.setDropHighlight(false)
        guard pb.types?.contains(Self.internalType) != true else { return false }
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { NSSound.beep(); return true }   // a web link etc.: not for this tile, and not a new pin
        DockSound.play(.drop)
        FileActions.dropped(urls, on: cell)
        return true
    }
}
