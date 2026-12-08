import AppKit

/// An app's recent documents, as macOS keeps them for its own Dock: one shared-file-list file
/// per bundle id. Needs Full Disk Access on recent macOS; without it the list is just empty.
public enum RecentDocuments {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments")

    /// Up to `limit` documents that still exist, newest first.
    public static func list(appPath: String, limit: Int = 10) -> [URL] {
        guard let id = Bundle(path: appPath)?.bundleIdentifier?.lowercased() else { return [] }
        for ext in ["sfl4", "sfl3", "sfl2"] {
            let file = folder.appendingPathComponent("\(id).\(ext)")
            if let data = try? Data(contentsOf: file) {
                return Array(parse(data).lazy.filter { FileManager.default.fileExists(atPath: $0.path) }.prefix(limit))
            }
        }
        return []
    }

    /// The file's `items`, each a bookmark, resolved without mounting volumes or asking the user.
    static func parse(_ data: Data) -> [URL] {
        guard let u = try? NSKeyedUnarchiver(forReadingFrom: data) else { return [] }
        u.requiresSecureCoding = false   // Apple's own file format: NSDictionary/NSArray/NSData/NSUUID only
        let root = u.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? [String: Any]
        return (root?["items"] as? [[String: Any]] ?? []).compactMap { item in
            guard let bookmark = item["Bookmark"] as? Data else { return nil }
            var stale = false
            return try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                            bookmarkDataIsStale: &stale)
        }
    }
}
