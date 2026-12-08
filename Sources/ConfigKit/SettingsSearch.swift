import Foundation

/// One searchable group of settings: a section title, the page it lives on, and the
/// row labels inside it. Settings search lists the entries that match the query.
public struct SettingsSearchEntry: Hashable, Sendable {
    public let page: String
    public let title: String
    public let keywords: [String]

    public init(page: String, title: String, keywords: [String]) {
        self.page = page
        self.title = title
        self.keywords = keywords
    }

    /// True when every word of `query` appears in the page, title or a keyword,
    /// ignoring case and accents. An empty query matches everything.
    public func matches(_ query: String) -> Bool {
        let haystack = Self.fold(([page, title] + keywords).joined(separator: " "))
        return Self.fold(query).split(whereSeparator: \.isWhitespace).allSatisfy { haystack.contains($0) }
    }

    /// The first row label containing the whole query, to show under the result.
    public func matchedKeyword(_ query: String) -> String? {
        let q = Self.fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return nil }
        return keywords.first { Self.fold($0).contains(q) }
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
