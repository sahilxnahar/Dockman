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
        // Secure decode with an allow-list: a planted archive must not instantiate arbitrary classes.
        let allowed: [AnyClass] = [NSDictionary.self, NSArray.self, NSData.self, NSString.self,
                                   NSNumber.self, NSUUID.self, NSDate.self, NSURL.self]
        let root = (try? NSKeyedUnarchiver.unarchivedObject(ofClasses: allowed, from: data)) as? [String: Any]
        return (root?["items"] as? [[String: Any]] ?? []).compactMap { item in
            guard let bookmark = item["Bookmark"] as? Data else { return nil }
            var stale = false
            return try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                            bookmarkDataIsStale: &stale)
        }
    }
}
