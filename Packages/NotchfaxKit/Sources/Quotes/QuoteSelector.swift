import Foundation

/// Picks the next quote: never one already shown until every enabled quote has been, newer
/// AI quotes a little more often than older ones, and the same pick for the same seed.
struct QuoteSelector {
    var calendar: Calendar = Calendar(identifier: .gregorian)

    struct Pick: Equatable {
        var quote: Quote
        /// The ids to remember as shown, this one included. Starts over when everything
        /// enabled had been shown.
        var shown: [String]
    }

    /// `nil` only when nothing enabled is in the book.
    func next(
        from book: QuoteBook,
        enabled: Set<QuoteCollection>,
        shown: [String],
        now: Date,
        seed: UInt64
    ) -> Pick? {
        // Sorted, so the pick does not depend on the order of the file.
        let pool = book.quotes
            .filter { $0.kind.map(enabled.contains) ?? false }
            .sorted { $0.id < $1.id }
        guard !pool.isEmpty else { return nil }

        let seen = Set(shown)
        // Quotes of a collection turned off stay remembered, for when it is turned back on.
        var remembered = Array(shown.suffix(QuoteBook.mostQuotes))
        var fresh = pool.filter { !seen.contains($0.id) }
        if fresh.isEmpty {
            // A full round: start again, but never with the one just printed.
            let last = shown.last
            remembered = []
            fresh = pool.count > 1 ? pool.filter { $0.id != last } : pool
        }

        var generator = SplitMix64(seed: seed)
        let weights = fresh.map { weight(of: $0, now: now) }
        let total = weights.reduce(0, +)
        var target = Double(generator.next() >> 11) / Double(1 << 53) * total
        var chosen = fresh[fresh.count - 1]
        for (quote, weight) in zip(fresh, weights) {
            if target < weight {
                chosen = quote
                break
            }
            target -= weight
        }
        remembered.append(chosen.id)
        return Pick(quote: chosen, shown: remembered)
    }

    /// AI quotes said in the last two years count up to twice as much, fading with age.
    /// Everything else counts once.
    func weight(of quote: Quote, now: Date) -> Double {
        guard quote.kind == .ai, let components = quote.day, let said = calendar.date(from: components) else { return 1 }
        let years = max(0, now.timeIntervalSince(said) / (365.25 * 86_400))
        return 1 + max(0, 1 - years / 2)
    }
}

/// A small, well-mixed generator, so a pick can be replayed from its seed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
