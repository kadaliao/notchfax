import AppKit
import PrintKit
import SwiftUI

/// A quote on thermal paper: a large opening mark, the words in Chinese, the original
/// under them when they were said in another language, who said it, and where and when.
@MainActor
enum QuoteSlip {
    /// Originals longer than this are not printed; the slip says 「译」 instead.
    nonisolated static let longestPrintedOriginal = 300

    struct Layout: Equatable {
        var quote: Quote

        var printsOriginal: Bool {
            guard let original = quote.original, !original.isEmpty else { return false }
            return original.count <= QuoteSlip.longestPrintedOriginal
        }

        /// Translated, and the original is not on the paper to show it.
        var marksTranslation: Bool { quote.isTranslation && !printsOriginal }

        /// Large type for short lines, a step down for long ones so the slip stays a slip.
        var textSize: CGFloat {
            switch quote.text.count {
            case ..<28: 15
            case ..<60: 13
            default: 11.5
            }
        }

        var attribution: String {
            [quote.author, quote.role].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        }

        var source: String? {
            let parts = [quote.occasion, quote.printedDate].compactMap { $0?.isEmpty == false ? $0 : nil }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }

        /// Roughly how long it takes to read, original included.
        var readingTime: TimeInterval {
            let chinese = Double(quote.text.count + attribution.count + (source?.count ?? 0))
            let latin = printsOriginal ? Double(quote.original?.count ?? 0) / 5 : 0
            return min(30, max(8, (chinese + latin) / 8))
        }

        var exportName: String {
            let author = quote.author.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            return "一句话 \(author)"
        }

        /// What 拷贝 puts on the pasteboard.
        var pasteboardText: String {
            var lines = [quote.text]
            if let original = quote.original, !original.isEmpty { lines.append(original) }
            lines.append("— \(attribution)")
            return lines.joined(separator: "\n")
        }
    }

    static func sheet(for quote: Quote) -> PaperSheet {
        PaperSheet(.thermal) { QuotePage(layout: Layout(quote: quote)) }
    }

    static func job(
        for quote: Quote,
        priority: PrintJob.Priority,
        another: (@MainActor () -> Void)?
    ) -> PrintJob {
        let layout = Layout(quote: quote)
        var actions: [PaperAction] = []
        if let another {
            actions.append(PaperAction(id: "another", title: "换一句", systemImage: "arrow.triangle.2.circlepath") { handle in
                handle.retract()
                another()
            })
        }
        actions.append(PaperAction(id: "copy", title: "拷贝", systemImage: "doc.on.doc") { _ in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(layout.pasteboardText, forType: .string)
        })
        if let url = quote.url {
            actions.append(PaperAction(id: "source", title: "出处", systemImage: "link") { _ in
                NSWorkspace.shared.open(url)
            })
        }
        return PrintJob(
            sheet(for: quote),
            reveal: .progressive(lineHeight: 15),
            autoRetract: .after(45),
            export: PNGExport(filename: layout.exportName),
            actions: actions,
            priority: priority,
            readingTime: layout.readingTime
        )
    }
}

private struct QuotePage: View {
    let layout: QuoteSlip.Layout

    private var quote: Quote { layout.quote }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("NOTCHFAX").font(.system(size: 8, weight: .heavy, design: .monospaced)).tracking(1.2)
                Spacer()
                Text("一句话")
                    .font(.system(size: 7, weight: .medium, design: .monospaced))
            }
            Rule().padding(.top, 7)

            // The mark hangs above the text and overlaps the space under the rule.
            Text("\u{201C}")
                .font(.system(size: 46, weight: .black, design: .serif))
                .frame(height: 30, alignment: .top)
                .padding(.top, 6)
                .padding(.leading, -2)

            Text(quote.text)
                .font(.system(size: layout.textSize, weight: .semibold))
                .lineSpacing(layout.textSize * 0.32)
                .padding(.top, 2)

            if layout.printsOriginal, let original = quote.original {
                Text(original)
                    .font(.system(size: 7.5, weight: .medium, design: .serif))
                    .italic()
                    .lineSpacing(1.5)
                    .padding(.leading, 6)
                    .overlay(alignment: .leading) { Rectangle().frame(width: 1.5) }
                    .padding(.top, 9)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("—").font(.system(size: 10, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(quote.author).font(.system(size: 10.5, weight: .bold))
                    if let role = quote.role, !role.isEmpty {
                        Text(role).font(.system(size: 8, weight: .medium)).lineSpacing(1.5)
                    }
                }
            }
            .padding(.top, 10)

            if quote.occasion != nil || quote.printedDate != nil || layout.marksTranslation {
                Rule().padding(.top, 9)
                HStack(alignment: .top, spacing: 5) {
                    if layout.marksTranslation {
                        Text("译")
                            .font(.system(size: 7, weight: .bold))
                            .padding(.horizontal, 2)
                            .overlay { Rectangle().stroke(lineWidth: 0.8) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if let occasion = quote.occasion, !occasion.isEmpty {
                            Text(occasion).font(.system(size: 7.5, weight: .medium)).lineSpacing(2)
                        }
                        if let date = quote.printedDate {
                            Text(date).font(.system(size: 7, weight: .medium))
                        }
                    }
                }
                .padding(.top, 7)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.black)
    }

    private struct Rule: View {
        var body: some View {
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            .frame(height: 1)
        }
    }
}
