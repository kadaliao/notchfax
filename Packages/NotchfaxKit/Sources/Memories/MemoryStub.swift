import PrintKit
import SwiftUI

/// The ticket stub that asks whether to go on: "还有 2 张 · 2019 · 2016".
///
/// It feeds out a moment after the person has taken a photo of today's set off the
/// machine, and only then: a photo left to retract on its own means "not now", and gets
/// no question. The stub is small and ambient, retracts by itself after a few seconds,
/// and is never repeated for the same photo. A click on it (or its "下一张" action)
/// prints the next picture; tearing it off or ignoring it leaves the rest of the day
/// quiet.
@MainActor
enum MemoryStub {
    /// How long the question stays out.
    static let hangTime: TimeInterval = 8
    /// A narrow ticket rather than a receipt, so it reads as a question, not news.
    static let width: CGFloat = 124

    static func job(years: [Int], onNext: @escaping @MainActor (PrintHandle) -> Void) -> PrintJob {
        let content = MemoryStubContent(count: years.count, years: MemorySet.yearsLine(years))
        return PrintJob(
            PaperSheet(.thermal, size: size(for: content)) { content },
            reveal: .progressive(lineHeight: 14),
            autoRetract: .after(hangTime),
            // It can be swung and torn off, but it is not a keepsake: no file drag.
            interaction: [.grab, .detach],
            actions: [PaperAction(id: "next", title: "下一张", systemImage: "arrow.forward", handler: onNext)],
            priority: .ambient,
            onEvent: { event, handle in
                if event == .tapped { onNext(handle) }
            }
        )
    }

    /// Thermal sheets only size themselves at the default width; this one is narrower.
    static func size(for content: MemoryStubContent) -> CGSize {
        let insets = Paper.thermal.contentInsets
        let inner = width - insets.leading - insets.trailing
        let host = NSHostingController(rootView: content.frame(width: inner))
        let fitted = host.sizeThatFits(in: CGSize(width: inner, height: 1000))
        return CGSize(width: width, height: (fitted.height + insets.top + insets.bottom).rounded(.up))
    }
}

struct MemoryStubContent: View {
    let count: Int
    let years: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("还有 \(count) 张")
                .font(.system(size: 11, weight: .semibold))
            Text(years)
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .tracking(0.6)
            Rectangle()
                .frame(height: 0.75)
                .padding(.top, 3)
            Text("点一下，印下一张")
                .font(.system(size: 7.5, weight: .medium))
                .padding(.top, 1)
        }
        .foregroundStyle(.black)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
