import Foundation
import PrintKit
import Testing

@testable import Quotes

private func quote(
    _ id: String,
    _ collection: QuoteCollection = .ai,
    date: String? = nil,
    text: String = "一句话。",
    original: String? = nil
) -> Quote {
    Quote(id: id, text: text, original: original, author: "某人", role: "某处", occasion: "某次访谈", date: date,
          url: URL(string: "https://example.com/\(id)"), collection: collection)
}

private func json(_ quotes: String, version: Int = 3) -> Data {
    Data(#"{"version": \#(version), "updated": "2026-12-20", "quotes": [\#(quotes)]}"#.utf8)
}

private let entry = #"{"id": "a", "collection": "ai", "text": "一句话。", "author": "某人"}"#

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 10))!

@Suite struct BundledQuotesTests {
    @Test func bundledFileIsValidAndBigEnough() throws {
        let book = try #require(QuoteFeed.bundled())
        #expect(book.version >= 1)
        #expect(book.quotes.filter { $0.kind == .ai }.count >= 25)
        #expect(book.quotes.filter { $0.kind == .classic }.count >= 12)
        #expect(book.quotes.allSatisfy { $0.kind != nil })
    }

    @Test func everyQuoteCitesItsSource() throws {
        let book = try #require(QuoteFeed.bundled())
        for quote in book.quotes {
            #expect(quote.url != nil, "\(quote.id) has no source")
            #expect(quote.occasion?.isEmpty == false, "\(quote.id) does not say where it was said")
            #expect(quote.role?.isEmpty == false, "\(quote.id) has no role")
            if quote.kind == .ai {
                #expect(quote.date != nil, "\(quote.id) has no date")
            }
        }
    }

    @Test func noAuthorDominates() throws {
        let book = try #require(QuoteFeed.bundled())
        let counts = Dictionary(grouping: book.quotes, by: \.author).mapValues(\.count)
        #expect(counts.values.allSatisfy { $0 <= 2 })
    }

    @Test @MainActor func everyQuoteFitsOnASheet() throws {
        let book = try #require(QuoteFeed.bundled())
        for quote in book.quotes {
            let size = QuoteSlip.sheet(for: quote).resolvedSize()
            #expect(size.height < 520, "\(quote.id) is \(size.height) pt tall")
            // Every original in the shipped file is short enough to print beneath the text.
            #expect(!QuoteSlip.Layout(quote: quote).marksTranslation, "\(quote.id)")
        }
    }
}

@Suite struct QuoteValidationTests {
    @Test func acceptsAMinimalFile() throws {
        let book = try QuoteBook.decode(json(entry))
        #expect(book.version == 3)
        #expect(book.quotes == [Quote(id: "a", text: "一句话。", author: "某人", collection: .ai)])
    }

    @Test func refusesBrokenFiles() {
        let cases: [Data] = [
            Data("not json".utf8),
            json(""),
            json(entry, version: 0),
            json(#"{"id": "a", "collection": "ai", "author": "某人"}"#),
            json(#"{"id": "a", "collection": "ai", "text": "   ", "author": "某人"}"#),
            json(#"{"id": "a", "collection": "ai", "text": "一句话。", "author": ""}"#),
            json(#"{"id": "", "collection": "ai", "text": "一句话。", "author": "某人"}"#),
            json(#"{"id": "a b", "collection": "ai", "text": "一句话。", "author": "某人"}"#),
            json(entry + "," + entry),
            json(#"{"id": "a", "collection": "ai", "text": "\#(String(repeating: "长", count: 141))", "author": "某人"}"#),
            json(#"{"id": "a", "collection": "ai", "text": "一句话。", "author": "某人", "original": "\#(String(repeating: "x", count: 401))"}"#),
            json(#"{"id": "a", "collection": "ai", "text": "一句话。", "author": "某人", "date": "2025-13"}"#),
            json(#"{"id": "a", "collection": "ai", "text": "一句话。", "author": "某人", "date": "June 2025"}"#),
            json(#"{"id": "a", "collection": "ai", "text": "一句话。", "author": "某人", "url": "javascript:alert(1)"}"#),
            json(#"{"id": "a", "collection": "poetry", "text": "一句话。", "author": "某人"}"#),
        ]
        for data in cases {
            #expect(throws: QuoteBook.Invalid.self, "\(String(decoding: data, as: UTF8.self))") { try QuoteBook.decode(data) }
        }
    }

    @Test func refusesOversizedFiles() {
        let padding = String(repeating: " ", count: QuoteBook.largestFile)
        #expect(throws: QuoteBook.Invalid.self) { try QuoteBook.decode(json(entry + padding)) }
    }

    @Test func keepsQuotesOfCollectionsItDoesNotKnow() throws {
        let book = try QuoteBook.decode(json(entry + #", {"id": "b", "collection": "poetry", "text": "诗。", "author": "某人"}"#))
        #expect(book.quotes.count == 2)
        #expect(book.quotes[1].kind == nil)
        let pick = QuoteSelector().next(from: book, enabled: Set(QuoteCollection.allCases), shown: ["a"], now: now, seed: 1)
        #expect(pick?.quote.id == "a")
    }

    @Test func datesAtAnyPrecision() {
        #expect(quote("a", date: "2025").printedDate == "2025 年")
        #expect(quote("a", date: "2025-06").printedDate == "2025 年 6 月")
        #expect(quote("a", date: "2025-06-10").printedDate == "2025 年 6 月 10 日")
        #expect(quote("a", date: nil).printedDate == nil)
        #expect(!QuoteBook.isValidDate("25-06-10"))
        #expect(!QuoteBook.isValidDate("2025-6"))
        #expect(!QuoteBook.isValidDate("2025-06-32"))
    }
}

@Suite struct QuoteFeedTests {
    private let low = QuoteBook(version: 2, quotes: [quote("a")])
    private let high = QuoteBook(version: 5, quotes: [quote("b")])

    @Test func usesTheHigherVersion() {
        #expect(QuoteFeed.newer(bundled: low, cached: high) == high)
        #expect(QuoteFeed.newer(bundled: high, cached: low) == high)
        #expect(QuoteFeed.newer(bundled: low, cached: nil) == low)
        #expect(QuoteFeed.newer(bundled: nil, cached: high) == high)
        // Level: the release wins, so it can correct a downloaded entry.
        let corrected = QuoteBook(version: 2, quotes: [quote("a", text: "改过的。")])
        #expect(QuoteFeed.newer(bundled: corrected, cached: low) == corrected)
    }

    @Test func refreshesAtMostDaily() {
        #expect(QuoteFeed.isRefreshDue(lastAttempt: nil, now: now))
        #expect(!QuoteFeed.isRefreshDue(lastAttempt: now.addingTimeInterval(-3600), now: now))
        #expect(QuoteFeed.isRefreshDue(lastAttempt: now.addingTimeInterval(-25 * 3600), now: now))
        // The clock was set back past the last attempt.
        #expect(QuoteFeed.isRefreshDue(lastAttempt: now.addingTimeInterval(3600), now: now))
    }

    @Test func pointsAtTheBundledFileOnMain() {
        #expect(QuoteFeed.defaultURL.absoluteString.hasSuffix("/main/Packages/NotchfaxKit/Sources/Quotes/Resources/quotes.json"))
    }

    @Test func readsAFileFeedAndRefusesABadOne() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("quotes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let good = directory.appendingPathComponent("good.json")
        try json(entry, version: 9).write(to: good)
        let (book, data) = try await QuoteFeed.fetch(good)
        #expect(book.version == 9)

        let cache = directory.appendingPathComponent("cache/quotes.json")
        try QuoteFeed.store(data, at: cache)
        #expect(QuoteFeed.cached(at: cache) == book)

        let bad = directory.appendingPathComponent("bad.json")
        try json("").write(to: bad)
        await #expect(throws: QuoteFeed.Failure.self) { try await QuoteFeed.fetch(bad) }
        await #expect(throws: QuoteFeed.Failure.self) { try await QuoteFeed.fetch(directory.appendingPathComponent("missing.json")) }
        await #expect(throws: QuoteFeed.Failure.self) { try await QuoteFeed.fetch(URL(string: "ftp://example.com/quotes.json")!) }
    }
}

@Suite struct QuoteSelectorTests {
    private let selector = QuoteSelector(calendar: utc)
    private let book = QuoteBook(version: 1, quotes: [
        quote("ai-new", date: "2026-11-01"),
        quote("ai-old", date: "2019-03-13"),
        quote("ai-undated"),
        quote("classic-1", .classic),
        quote("classic-2", .classic),
    ])

    @Test func showsEveryQuoteOnceBeforeRepeating() {
        var shown: [String] = []
        var seen: [String] = []
        for seed in 0..<5 as Range<UInt64> {
            let pick = selector.next(from: book, enabled: Set(QuoteCollection.allCases), shown: shown, now: now, seed: seed * 7919)!
            seen.append(pick.quote.id)
            shown = pick.shown
        }
        #expect(Set(seen).count == 5)
        #expect(shown.count == 5)

        // The next round starts over, and not with the one printed last.
        for seed in 0..<40 as Range<UInt64> {
            let pick = selector.next(from: book, enabled: Set(QuoteCollection.allCases), shown: shown, now: now, seed: seed)!
            #expect(pick.quote.id != shown.last)
            #expect(pick.shown == [pick.quote.id])
        }
    }

    @Test func sameSeedSamePick() {
        let shuffled = QuoteBook(version: 1, quotes: book.quotes.reversed())
        for seed in [1, 42, 2026] as [UInt64] {
            let a = selector.next(from: book, enabled: [.ai, .classic], shown: [], now: now, seed: seed)
            let b = selector.next(from: shuffled, enabled: [.ai, .classic], shown: [], now: now, seed: seed)
            #expect(a == b)
        }
    }

    @Test func onlyFromEnabledCollections() {
        for seed in 0..<50 as Range<UInt64> {
            let pick = selector.next(from: book, enabled: [.classic], shown: [], now: now, seed: seed)!
            #expect(pick.quote.kind == .classic)
        }
        // Quotes from a collection turned off stay remembered.
        let pick = selector.next(from: book, enabled: [.classic], shown: ["ai-new", "classic-1"], now: now, seed: 3)!
        #expect(pick.quote.id == "classic-2")
        #expect(pick.shown == ["ai-new", "classic-1", "classic-2"])
        #expect(selector.next(from: QuoteBook(version: 1, quotes: [quote("a")]), enabled: [.classic], shown: [], now: now, seed: 1) == nil)
    }

    @Test func aSingleQuoteComesBack() {
        let one = QuoteBook(version: 1, quotes: [quote("only")])
        let pick = selector.next(from: one, enabled: [.ai], shown: ["only"], now: now, seed: 9)
        #expect(pick?.quote.id == "only")
    }

    @Test func prefersNewerAIQuotesSlightly() {
        #expect(selector.weight(of: quote("x", date: "2026-12-01"), now: now) > 1.9)
        #expect(selector.weight(of: quote("x", date: "2025-12-20"), now: now) > 1.4)
        #expect(selector.weight(of: quote("x", date: "2019"), now: now) == 1)
        #expect(selector.weight(of: quote("x", .classic, date: "2026-12-01"), now: now) == 1)
        #expect(selector.weight(of: quote("x"), now: now) == 1)

        var counts: [String: Int] = [:]
        for seed in 0..<4000 as Range<UInt64> {
            let pick = selector.next(from: book, enabled: [.ai], shown: [], now: now, seed: seed)!
            counts[pick.quote.id, default: 0] += 1
        }
        let new = counts["ai-new"] ?? 0, old = counts["ai-old"] ?? 0
        #expect(Double(new) > Double(old) * 1.5)
        #expect(Double(new) < Double(old) * 2.6)
    }
}

@Suite @MainActor struct QuoteSlipTests {
    @Test func printsShortOriginalsAndMarksLongTranslations() {
        let plain = QuoteSlip.Layout(quote: quote("a"))
        #expect(!plain.printsOriginal)
        #expect(!plain.marksTranslation)

        let short = QuoteSlip.Layout(quote: quote("a", original: "Hello."))
        #expect(short.printsOriginal)
        #expect(!short.marksTranslation)

        let long = QuoteSlip.Layout(quote: quote("a", original: String(repeating: "x", count: QuoteSlip.longestPrintedOriginal + 1)))
        #expect(!long.printsOriginal)
        #expect(long.marksTranslation)
    }

    @Test func attributionAndPasteboard() {
        let layout = QuoteSlip.Layout(quote: quote("a", date: "2025-06", text: "你好。", original: "Hello."))
        #expect(layout.attribution == "某人 · 某处")
        #expect(layout.source == "某次访谈 · 2025 年 6 月")
        #expect(layout.pasteboardText == "你好。\nHello.\n— 某人 · 某处")
        #expect(layout.exportName == "一句话 某人")
        #expect((8...30).contains(layout.readingTime))
    }

    @Test func renders() throws {
        let book = try #require(QuoteFeed.bundled())
        let data = try #require(QuoteSlip.sheet(for: book.quotes[0]).pngData(scale: 2))
        #expect(data.count > 1000)
    }
}

@Suite @MainActor struct QuotesSettingsTests {
    private func fresh() -> (QuotesSettings, UserDefaults) {
        let name = "quotes-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (QuotesSettings(defaults: defaults), defaults)
    }

    @Test func offByDefaultWithBothCollections() {
        let (settings, _) = fresh()
        #expect(!settings.isOn)
        #expect(settings.collections == [.ai, .classic])
        #expect(settings.schedule == DailySchedule(hour: 10, minute: 0))
        #expect(settings.shown.isEmpty)
    }

    @Test func storesUnderItsOwnPrefix() {
        let (settings, defaults) = fresh()
        settings.isOn = true
        settings.hour = 25
        settings.minute = 30
        settings.collections = [.classic]
        settings.shown = ["a"]
        #expect(defaults.bool(forKey: "quotes.autoPrint"))
        #expect(settings.schedule == DailySchedule(hour: 23, minute: 30))
        #expect(defaults.stringArray(forKey: "quotes.collections") == ["classic"])
        #expect(defaults.stringArray(forKey: "quotes.shown") == ["a"])

        // Nothing stored that it knows: everything is on again.
        settings.collections = []
        #expect(settings.collections == [.ai, .classic])
        defaults.set(["poetry"], forKey: "quotes.collections")
        #expect(settings.collections == [.ai, .classic])
    }

    @Test func dueOncePerDayAfterTheTime() {
        let (settings, _) = fresh()
        settings.hour = 9
        let morning = utc.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 8, minute: 59))!
        let later = utc.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9, minute: 1))!
        #expect(!settings.schedule.isDue(now: morning, lastPrintedDay: settings.lastPrintedDay, calendar: utc))
        #expect(settings.schedule.isDue(now: later, lastPrintedDay: settings.lastPrintedDay, calendar: utc))
        settings.lastPrintedDay = DailySchedule.dayKey(for: later, calendar: utc)
        #expect(!settings.schedule.isDue(now: later, lastPrintedDay: settings.lastPrintedDay, calendar: utc))
    }
}

@Suite struct QuotesLaunchOptionsTests {
    @Test func parses() {
        let options = QuotesLaunchOptions(arguments: ["Notchfax", "--quotes-demo", "--quotes-feed", "file:///tmp/q.json", "--quotes-render-samples", "out"])
        #expect(options.demo)
        #expect(options.feed == URL(string: "file:///tmp/q.json"))
        #expect(options.renderSamplesDirectory == "out")
        #expect(QuotesLaunchOptions(arguments: ["Notchfax"]) == QuotesLaunchOptions(arguments: []))
    }
}
