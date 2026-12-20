import Foundation
import PrintKit

/// Offscreen renders of quote slips, for checking the layout without printing
/// (`--quotes-render-samples <dir>`).
@MainActor
enum QuoteSamples {
    static func render(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let book = QuoteFeed.bundled() else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "the bundled quotes could not be read"])
        }
        var samples: [(name: String, quote: Quote)] = []
        func add(_ name: String, _ pick: (Quote) -> Bool) {
            if let quote = book.quotes.first(where: pick) { samples.append((name, quote)) }
        }
        // The shortest and the longest of each kind, and one of each shape.
        let ai = book.quotes.filter { $0.kind == .ai }
        let classic = book.quotes.filter { $0.kind == .classic }
        if let shortest = ai.min(by: { $0.text.count < $1.text.count }) { samples.append(("ai-shortest", shortest)) }
        if let longest = book.quotes.max(by: { ($0.text.count + ($0.original?.count ?? 0)) < ($1.text.count + ($1.original?.count ?? 0)) }) {
            samples.append(("longest", longest))
        }
        add("ai-chinese") { $0.kind == .ai && $0.original == nil }
        add("classic-chinese") { $0.kind == .classic && $0.original == nil }
        if let latin = classic.first(where: { $0.original != nil }) { samples.append(("classic-translated", latin)) }
        // An original too long to print: the slip marks the translation instead.
        if var long = ai.first(where: { $0.original != nil }) {
            long.original = String(repeating: "A very long original sentence. ", count: 12)
            samples.append(("translation-mark", long))
        }

        var written: [URL] = []
        for (name, quote) in samples {
            guard let data = QuoteSlip.sheet(for: quote).pngData(scale: 2) else { continue }
            let url = directory.appendingPathComponent("quote-\(name)").appendingPathExtension("png")
            try data.write(to: url)
            written.append(url)
        }
        return written
    }
}
