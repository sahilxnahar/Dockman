import Foundation

/// Pure logic behind the Launchpad-style app grid (LaunchGrid+Panel.swift): finding apps,
/// filtering, page layout and arrow-key movement. No AppKit, so it is unit-tested directly.
enum LaunchGridModel {
    struct App: Equatable {
        let url: URL
        let name: String
    }

    static let defaultRoots: [URL] = ["/Applications", "/Applications/Utilities", "/System/Applications",
                                      "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }

    /// `.app` bundles at the top of each root and one folder level down, de-duplicated by
    /// resolved path and sorted by name. Runs off the main thread.
    static func discover(roots: [URL] = defaultRoots) -> [App] {
        let fm = FileManager.default
        var seen = Set<String>()
        var apps: [App] = []
        func children(_ dir: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                         options: [.skipsHiddenFiles])) ?? []
        }
        func add(_ url: URL) {
            guard seen.insert(url.resolvingSymlinksInPath().path).inserted else { return }
            apps.append(App(url: url, name: displayName(url)))
        }
        for root in roots {
            for entry in children(root) {
                if entry.pathExtension == "app" { add(entry); continue }
                let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                guard values?.isDirectory == true, values?.isPackage != true else { continue }
                children(entry).filter { $0.pathExtension == "app" }.forEach(add)
            }
        }
        return sorted(apps)
    }

    static func displayName(_ url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func sorted(_ apps: [App]) -> [App] {
        apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Name prefix first, then a word prefix, then anywhere; the alphabetical order stays within each.
    static func filter(_ apps: [App], query: String) -> [App] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return apps }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func rank(_ name: String) -> Int? {
            guard let r = name.range(of: q, options: opts) else { return nil }
            if r.lowerBound == name.startIndex { return 0 }
            let words = name.split { $0 == " " || $0 == "-" || $0 == "." }
            return words.contains { $0.range(of: q, options: opts.union(.anchored)) != nil } ? 1 : 2
        }
        return apps.enumerated()
            .compactMap { i, app in rank(app.name).map { (rank: $0, i: i, app: app) } }
            .sorted { ($0.rank, $0.i) < ($1.rank, $1.i) }
            .map(\.app)
    }

    // MARK: Paging

    struct Layout: Equatable {
        let columns: Int
        let rows: Int
        var perPage: Int { columns * rows }

        /// Fits cells of `cell` points into `area`, capped at Launchpad's 7 × 5.
        init(area: CGSize, cell: CGSize) {
            columns = min(7, max(1, Int(area.width / cell.width)))
            rows = min(5, max(1, Int(area.height / cell.height)))
        }

        init(columns: Int, rows: Int) {
            self.columns = max(1, columns)
            self.rows = max(1, rows)
        }

        func pageCount(_ count: Int) -> Int { max(1, (count + perPage - 1) / perPage) }
        func page(of index: Int) -> Int { index / perPage }
        func range(page: Int, count: Int) -> Range<Int> {
            let start = min(page * perPage, count)
            return start..<min(start + perPage, count)
        }
    }

    enum Direction { case left, right, up, down }

    /// Arrow-key movement. Left/right past a page edge go to the same row on the neighbouring
    /// page (clamped to the last item); up/down stay on the page.
    static func move(_ index: Int, _ direction: Direction, count: Int, layout: Layout) -> Int {
        guard count > 0 else { return 0 }
        let index = min(max(index, 0), count - 1)
        let cols = layout.columns, perPage = layout.perPage
        let page = index / perPage, slot = index % perPage
        let row = slot / cols, col = slot % cols
        let pages = layout.pageCount(count)
        switch direction {
        case .left:
            if col > 0 { return index - 1 }
            return page > 0 ? min((page - 1) * perPage + row * cols + cols - 1, count - 1) : index
        case .right:
            if col < cols - 1, index + 1 < count { return index + 1 }
            return page + 1 < pages ? min((page + 1) * perPage + row * cols, count - 1) : index
        case .up:
            return row > 0 ? index - cols : index
        case .down:
            let nextRowStart = page * perPage + (row + 1) * cols
            return row < layout.rows - 1 && nextRowStart < count ? min(index + cols, count - 1) : index
        }
    }
}
