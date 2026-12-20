import Foundation

/// The two sets of quotes the person can turn on and off.
public enum QuoteCollection: String, Sendable, CaseIterable, Codable {
    /// Things people in AI said, mostly lately.
    case ai
    /// Older lines: classical Chinese, thinkers, computing pioneers.
    case classic

    var title: String {
        switch self {
        case .ai: "AI 圈"
        case .classic: "经典"
        }
    }
}

/// One quote, as it is stored in `quotes.json`.
public struct Quote: Codable, Sendable, Equatable, Identifiable {
    /// Stable across versions of the file: it is what "already shown" remembers.
    public var id: String
    /// What gets printed large. Always Chinese; a translation when `original` is set.
    public var text: String
    /// The words as they were said, when that was not in Chinese.
    public var original: String?
    public var author: String
    /// Who the author is, briefly: an organisation, a title.
    public var role: String?
    /// Where it was said: an essay, an interview, a talk.
    public var occasion: String?
    /// `yyyy`, `yyyy-MM` or `yyyy-MM-dd`, as precise as is known.
    public var date: String?
    /// Where the words can be read.
    public var url: URL?
    /// A raw value, so a newer file can add a collection without breaking older apps:
    /// entries from a collection this version does not know are simply never picked.
    public var collection: String

    public init(
        id: String,
        text: String,
        original: String? = nil,
        author: String,
        role: String? = nil,
        occasion: String? = nil,
        date: String? = nil,
        url: URL? = nil,
        collection: QuoteCollection
    ) {
        self.id = id
        self.text = text
        self.original = original
        self.author = author
        self.role = role
        self.occasion = occasion
        self.date = date
        self.url = url
        self.collection = collection.rawValue
    }

    public var kind: QuoteCollection? { QuoteCollection(rawValue: collection) }

    /// The text printed large is a translation.
    public var isTranslation: Bool { !(original ?? "").isEmpty }

    /// `date` as a calendar date (the first day of a year or month when that is all that
    /// is known), for preferring newer quotes.
    var day: DateComponents? {
        guard let date, QuoteBook.isValidDate(date) else { return nil }
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return DateComponents(year: parts[0], month: parts.count > 1 ? parts[1] : 1, day: parts.count > 2 ? parts[2] : 1)
    }

    /// `date` the way the slip prints it: 「2025 年 6 月」.
    var printedDate: String? {
        guard let date, QuoteBook.isValidDate(date) else { return nil }
        let parts = date.split(separator: "-").compactMap { Int($0) }
        switch parts.count {
        case 1: return "\(parts[0]) 年"
        case 2: return "\(parts[0]) 年 \(parts[1]) 月"
        default: return "\(parts[0]) 年 \(parts[1]) 月 \(parts[2]) 日"
        }
    }
}

/// The whole file: a version that only goes up, and the quotes.
public struct QuoteBook: Codable, Sendable, Equatable {
    public var version: Int
    /// `yyyy-MM-dd`, for people reading the file.
    public var updated: String?
    public var quotes: [Quote]

    public init(version: Int, updated: String? = nil, quotes: [Quote]) {
        self.version = version
        self.updated = updated
        self.quotes = quotes
    }

    /// Why a file was not accepted.
    public struct Invalid: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    // Limits a quote must stay within, so that every one fits on a sheet as it is and a
    // bad download cannot make the slip absurd. They are checked, not truncated.
    static let largestFile = 256 * 1024
    static let mostQuotes = 2000
    static let longestID = 80
    static let longestText = 140
    static let longestOriginal = 400
    static let longestAuthor = 40
    static let longestRole = 40
    static let longestOccasion = 80

    /// Reads and checks a file. Every entry must be sound, or the whole file is refused:
    /// it is either the bundled file or a download, and a half-broken download is not
    /// worth trusting.
    public static func decode(_ data: Data) throws(Invalid) -> QuoteBook {
        guard data.count <= largestFile else { throw Invalid(description: "file is \(data.count) bytes") }
        let book: QuoteBook
        do {
            book = try JSONDecoder().decode(QuoteBook.self, from: data)
        } catch {
            throw Invalid(description: "not a quote file: \(error)")
        }
        try book.validate()
        return book
    }

    public func validate() throws(Invalid) {
        guard version >= 1 else { throw Invalid(description: "version \(version)") }
        guard !quotes.isEmpty, quotes.count <= Self.mostQuotes else { throw Invalid(description: "\(quotes.count) quotes") }
        var ids = Set<String>()
        for quote in quotes {
            let id = quote.id
            func fail(_ why: String) -> Invalid { Invalid(description: "\(id.isEmpty ? "(no id)" : id): \(why)") }
            guard !id.isEmpty, id.count <= Self.longestID,
                  id.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || "-_.".unicodeScalars.contains($0) })
            else { throw fail("bad id") }
            guard ids.insert(id).inserted else { throw fail("duplicate id") }
            guard Self.isFilled(quote.text, upTo: Self.longestText) else { throw fail("text") }
            guard Self.isFilled(quote.author, upTo: Self.longestAuthor) else { throw fail("author") }
            guard Self.isOptional(quote.original, upTo: Self.longestOriginal) else { throw fail("original") }
            guard Self.isOptional(quote.role, upTo: Self.longestRole) else { throw fail("role") }
            guard Self.isOptional(quote.occasion, upTo: Self.longestOccasion) else { throw fail("occasion") }
            if let date = quote.date, !Self.isValidDate(date) { throw fail("date \(date)") }
            if let url = quote.url, !["http", "https"].contains(url.scheme?.lowercased() ?? "") { throw fail("url") }
            guard !quote.collection.isEmpty else { throw fail("collection") }
        }
        guard quotes.contains(where: { $0.kind != nil }) else { throw Invalid(description: "no quote in a known collection") }
    }

    private static func isFilled(_ string: String, upTo limit: Int) -> Bool {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && string.count <= limit
    }

    private static func isOptional(_ string: String?, upTo limit: Int) -> Bool {
        guard let string else { return true }
        return string.count <= limit
    }

    static func isValidDate(_ date: String) -> Bool {
        let parts = date.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              parts[0].count == 4, parts.dropFirst().allSatisfy({ $0.count == 2 }),
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) })
        else { return false }
        let numbers = parts.compactMap { Int($0) }
        if numbers.count > 1, !(1...12).contains(numbers[1]) { return false }
        if numbers.count > 2, !(1...31).contains(numbers[2]) { return false }
        return true
    }
}
