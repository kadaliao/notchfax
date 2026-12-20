import AppKit
import os
import PrintKit

/// Switches for trying quotes out:
///
/// - `--quotes-demo`: print one at launch.
/// - `--quotes-feed <url>`: read newer quotes from here instead of the repository, right
///   after launch; `file://` works.
/// - `--quotes-render-samples <dir>`: draw sample slips to PNG offscreen, then quit.
struct QuotesLaunchOptions: Equatable {
    var demo = false
    var feed: URL?
    var renderSamplesDirectory: String?

    init(arguments: [String]) {
        var iterator = arguments.dropFirst().makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "--quotes-demo": demo = true
            case "--quotes-feed": feed = iterator.next().flatMap(URL.init(string:))
            case "--quotes-render-samples": renderSamplesDirectory = iterator.next()
            default: break
            }
        }
    }
}

/// 一句话: a slip with one quote, mostly things people in AI have said lately, some older
/// lines too. Printed when asked, or once a day at a time the person picks (off until
/// turned on). No quote comes back until every enabled one has been printed.
@MainActor
public final class QuotesFeature: FeatureModule {
    /// Times offered in the menu; any other can be typed in.
    static let presetTimes: [(hour: Int, minute: Int)] = [
        (8, 0), (9, 0), (10, 0), (11, 0), (13, 30), (15, 0), (17, 0), (21, 0),
    ]

    /// False for scripted runs, which should print and download nothing by themselves.
    public var allowsAutomaticPrints: Bool {
        get { scheduler.allowsAutomaticPrints }
        set { scheduler.allowsAutomaticPrints = newValue }
    }

    private let printer: Printer
    private let launch: QuotesLaunchOptions
    private let settings = QuotesSettings()
    private let selector = QuoteSelector()
    private let calendar = Calendar.autoupdatingCurrent
    private let log = Logger(subsystem: "com.kadaliao.notchfax", category: "quotes")
    private let cacheURL = QuoteFeed.cacheURL()
    private var book: QuoteBook?
    private var refreshTask: Task<Void, Never>?
    private lazy var scheduler = DailyScheduler(
        printer: printer,
        name: "quotes",
        state: { [weak self, settings] in
            // Nothing to print until the quotes have been read.
            DailyScheduler.State(isOn: settings.isOn && self?.book != nil, schedule: settings.schedule, lastPrintedDay: settings.lastPrintedDay)
        },
        fire: { [weak self] in self?.printDaily() }
    )

    public init(printer: Printer) {
        self.printer = printer
        launch = QuotesLaunchOptions(arguments: CommandLine.arguments)
        printer.menu.addSection(id: "quotes", order: 35) { [weak self] in self?.menuEntries() ?? [] }
    }

    public func start() {
        if let directory = launch.renderSamplesDirectory {
            do {
                for url in try QuoteSamples.render(to: URL(fileURLWithPath: directory, isDirectory: true)) {
                    print(url.path)
                }
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("渲染一句话样张失败：\(error.localizedDescription)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        book = QuoteFeed.newer(bundled: QuoteFeed.bundled(), cached: QuoteFeed.cached(at: cacheURL))
        if let book {
            log.info("\(book.quotes.count, privacy: .public) quotes, version \(book.version, privacy: .public)")
        } else {
            log.error("No quotes could be read")
        }
        if launch.demo {
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                printQuote(priority: .normal)
            }
        }
        if let feed = launch.feed {
            refresh(from: feed, after: 1)
        } else if allowsAutomaticPrints, QuoteFeed.isRefreshDue(lastAttempt: settings.lastFeedAttempt, now: Date()) {
            // Not while launching: the slot and everything else come first.
            refresh(from: QuoteFeed.defaultURL, after: 30)
        }
        scheduler.start(after: 4)
    }

    // MARK: Menu

    private func menuEntries() -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .action("打印一句话", systemImage: "quote.opening", isEnabled: book != nil) { [weak self] in
                self?.printQuote(priority: .normal)
            },
            .action("每天自动打印", isOn: settings.isOn) { [weak self] in self?.toggle() },
        ]
        if settings.isOn {
            entries.append(DailyTimeMenu.entry(
                presets: Self.presetTimes,
                current: settings.schedule,
                question: "每天几点打印一句话？"
            ) { [weak self] hour, minute in self?.setTime(hour: hour, minute: minute) })
        }
        let enabled = settings.collections
        entries.append(.submenu(title: "内容", items: QuoteCollection.allCases.map { collection in
            let isOn = enabled.contains(collection)
            // The last one left stays on: a quote has to come from somewhere.
            return .action(collection.title, isOn: isOn, isEnabled: !isOn || enabled.count > 1) { [weak self] in
                self?.toggle(collection)
            }
        }))
        return entries
    }

    private func toggle() {
        settings.isOn.toggle()
        scheduler.checkSoon(after: 1)
    }

    private func toggle(_ collection: QuoteCollection) {
        var enabled = settings.collections
        if enabled.contains(collection) {
            guard enabled.count > 1 else { return }
            enabled.remove(collection)
        } else {
            enabled.insert(collection)
        }
        settings.collections = enabled
    }

    private func setTime(hour: Int, minute: Int) {
        settings.hour = hour
        settings.minute = minute
        scheduler.checkSoon(after: 1)
    }

    // MARK: Printing

    private func printQuote(priority: PrintJob.Priority) {
        guard let book else { return }
        guard let pick = selector.next(
            from: book,
            enabled: settings.collections,
            shown: settings.shown,
            now: Date(),
            seed: UInt64.random(in: .min ... .max)
        ) else { return }
        settings.shown = pick.shown
        printer.enqueue(QuoteSlip.job(for: pick.quote, priority: priority) { [weak self] in
            self?.printQuote(priority: .normal)
        })
    }

    // MARK: Newer quotes

    private func refresh(from url: URL, after delay: TimeInterval) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            // A test feed given at launch does not count as today's look at the real one.
            if url == QuoteFeed.defaultURL { self.settings.lastFeedAttempt = Date() }
            do throws(QuoteFeed.Failure) {
                let (fetched, data) = try await QuoteFeed.fetch(url)
                let current = self.book?.version ?? 0
                guard fetched.version > current else {
                    self.log.info("Quotes are up to date (version \(current, privacy: .public))")
                    return
                }
                try? QuoteFeed.store(data, at: self.cacheURL)
                self.book = fetched
                self.log.info("Quotes updated to version \(fetched.version, privacy: .public), \(fetched.quotes.count, privacy: .public) quotes")
            } catch {
                self.log.notice("Quote feed not used: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: Daily print

    /// Today's automatic quote; `DailyScheduler` calls this when it is due and someone is there.
    private func printDaily() {
        settings.lastPrintedDay = DailySchedule.dayKey(for: Date(), calendar: calendar)
        printQuote(priority: .ambient)
        scheduler.checkSoon()
    }
}
