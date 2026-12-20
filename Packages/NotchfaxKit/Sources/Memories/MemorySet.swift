import Foundation

/// Today's set of memories: up to a few pictures from different years, of which only
/// the first prints by itself. Every later one waits for the person to ask.
///
/// The set is not stored. It is worked out again from the library and a small record
/// of the day (what was shown, what could not be loaded, whether the person said
/// "enough"), so it survives a relaunch and cannot drift from what actually printed.
/// Nothing here touches PhotoKit or the printer, which keeps the rules testable.
public struct MemorySet: Sendable {
    /// What happened today, kept between launches. A record for another day is ignored.
    public struct Record: Codable, Sendable, Equatable {
        public var day: String
        /// Every picture printed today, by any route, oldest first. Unlike the list that
        /// "再来一张" walks, this is never reset during the day.
        public var shown: [String] = []
        /// Pictures that could not be loaded today (an iCloud original that did not come
        /// down in time). The set passes over them and takes the next year instead.
        public var unavailable: [String] = []
        /// The person said "今天就到这": nothing more is offered until tomorrow.
        public var isClosed = false

        public init(day: String, shown: [String] = [], unavailable: [String] = [], isClosed: Bool = false) {
            self.day = day
            self.shown = shown
            self.unavailable = unavailable
            self.isClosed = isClosed
        }

        /// This record if it belongs to `day`, otherwise an empty one: everything resets
        /// when the day changes.
        public func on(_ day: String) -> Record {
            self.day == day ? self : Record(day: day)
        }
    }

    /// Where one picture stands in the set, like a frame number on a roll.
    public struct Frame: Sendable, Equatable {
        public var number: Int
        public var total: Int

        /// "1/3".
        public var label: String { "\(number)/\(total)" }
    }

    public let candidates: [MemoryCandidate]
    public let record: Record
    public let limit: Int
    public let selector: MemorySelector
    public let seed: UInt64
    /// The day's pictures, best first, each from a different year. Pictures that could
    /// not be loaded are left out and the next year takes their place, so a failed
    /// download does not shrink the set when there is something to replace it with.
    public let picks: [MemoryCandidate]

    public init(candidates: [MemoryCandidate], record: Record, limit: Int, selector: MemorySelector, seed: UInt64) {
        self.candidates = candidates
        self.record = record
        self.limit = limit
        self.selector = selector
        self.seed = seed
        picks = selector.dailyPicks(from: candidates, limit: limit, excluding: Set(record.unavailable), seed: seed)
    }

    /// The same set with an updated record.
    public func with(_ record: Record) -> MemorySet {
        MemorySet(candidates: candidates, record: record, limit: limit, selector: selector, seed: seed)
    }

    // MARK: What is left

    /// Picks not printed yet, in order. A pick also counts as done when another picture
    /// from its year was printed today (by "再来一张", say): the set is about years, and
    /// printing the same year twice would feel like a repeat.
    public var remaining: [MemoryCandidate] {
        let shown = Set(record.shown)
        let shownYears = Set(candidates.filter { shown.contains($0.id) }.map(year))
        return picks.filter { !shown.contains($0.id) && !shownYears.contains(year($0)) }
    }

    /// What to offer next, or `nil` once the set is done or the person has declined.
    public var next: MemoryCandidate? {
        record.isClosed ? nil : remaining.first
    }

    /// Something has printed today, so continuing makes sense.
    public var hasStarted: Bool { !record.shown.isEmpty }

    /// How many more pictures can be offered today.
    public var offerCount: Int { record.isClosed ? 0 : remaining.count }

    /// The years still to come, for the stub and the menu ("2019 · 2016").
    public var remainingYears: [Int] {
        record.isClosed ? [] : remaining.map(year)
    }

    /// The set after `candidate` has printed.
    public func recordingShown(_ candidate: MemoryCandidate) -> MemorySet {
        var record = record
        record.shown.removeAll { $0 == candidate.id }
        record.shown.append(candidate.id)
        return with(record)
    }

    // MARK: Decoration

    /// The frame counter for a picture of the set, or `nil` when it should not carry
    /// one: it is not one of today's picks, today's set is a single picture, or the
    /// person has declined the rest (a reprint then should not suggest more is coming).
    public func frame(of candidate: MemoryCandidate) -> Frame? {
        guard !record.isClosed, picks.count > 1, let index = picks.firstIndex(where: { $0.id == candidate.id }) else { return nil }
        return Frame(number: index + 1, total: picks.count)
    }

    public func year(_ candidate: MemoryCandidate) -> Int {
        selector.calendar.calendar.component(.year, from: candidate.date)
    }

    // MARK: Words

    /// The caption on a set picture's border: "3 年前的今天 · 1/3".
    public static func caption(_ caption: String, frame: Frame?) -> String {
        guard let frame else { return caption }
        return "\(caption) · \(frame.label)"
    }

    /// The photo's hover action naming what comes next: "下一张 · 2019".
    public static func nextTitle(year: Int) -> String {
        "下一张 · \(year)"
    }

    /// The menu entry while pictures are left: "继续那年今日（还有 2 张）".
    public static func continueTitle(count: Int) -> String {
        "继续那年今日（还有 \(count) 张）"
    }

    /// The years on the stub: "2019 · 2016".
    public static func yearsLine(_ years: [Int]) -> String {
        years.map(String.init).joined(separator: " · ")
    }
}
