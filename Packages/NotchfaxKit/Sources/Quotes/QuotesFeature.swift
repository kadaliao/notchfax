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
    public var allowsAutomaticPrints = true

    private let printer: Printer
    private let launch: QuotesLaunchOptions
    private let settings = QuotesSettings()
    private let selector = QuoteSelector()
    private let calendar = Calendar.autoupdatingCurrent
    private let log = Logger(subsystem: "com.kadaliao.notchfax", category: "quotes")
    private let cacheURL = QuoteFeed.cacheURL()
    private var book: QuoteBook?
    private var checkTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var clockWatcher: ClockWatcher?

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
        clockWatcher = ClockWatcher { [weak self] in self?.scheduleCheck(after: 3) }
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
        scheduleCheck(after: 4)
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
            entries.append(.submenu(title: "打印时间：\(Self.clock(settings.hour, settings.minute))", items: timeEntries()))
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

    private func timeEntries() -> [MenuEntry] {
        var times = Self.presetTimes
        if !times.contains(where: { $0 == (settings.hour, settings.minute) }) {
            times.append((settings.hour, settings.minute))
            times.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        }
        var entries: [MenuEntry] = times.map { time in
            .action(Self.clock(time.hour, time.minute), isOn: (time.hour, time.minute) == (settings.hour, settings.minute)) { [weak self] in
                self?.setTime(hour: time.hour, minute: time.minute)
            }
        }
        entries.append(.separator)
        entries.append(.action("其他时间…") { [weak self] in self?.chooseTime() })
        return entries
    }

    private func toggle() {
        settings.isOn.toggle()
        scheduleCheck(after: 1)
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
        scheduleCheck(after: 1)
    }

    private func chooseTime() {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = .hourMinute
        picker.dateValue = settings.schedule.dueTime(on: Date(), calendar: calendar)
        picker.sizeToFit()

        let alert = NSAlert()
        alert.messageText = "每天几点打印一句话？"
        alert.informativeText = "到点时如果没人在电脑前，会等你回来再打。"
        alert.accessoryView = picker
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let time = calendar.dateComponents([.hour, .minute], from: picker.dateValue)
        setTime(hour: time.hour ?? settings.hour, minute: time.minute ?? settings.minute)
    }

    static func clock(_ hour: Int, _ minute: Int) -> String {
        String(format: "%d:%02d", hour, minute)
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

    // MARK: Daily schedule

    /// Looks at the clock after `delay`, and again whenever the answer could change (see
    /// `ClockWatcher`). Re-checks at least every quarter hour so a missed wake-up or a clock
    /// change never leaves the timer stale.
    private func scheduleCheck(after delay: TimeInterval) {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func check() {
        guard settings.isOn, allowsAutomaticPrints, book != nil else { return }
        let now = Date()
        let schedule = settings.schedule
        if schedule.isDue(now: now, lastPrintedDay: settings.lastPrintedDay, calendar: calendar) {
            if let reason = Presence.notReady(slot: printer.activity) {
                // Nobody to see it yet; look again shortly.
                log.debug("Today's quote postponed: \(reason, privacy: .public)")
                scheduleCheck(after: 30)
                return
            }
            settings.lastPrintedDay = DailySchedule.dayKey(for: now, calendar: calendar)
            printQuote(priority: .ambient)
        }
        let next = schedule.nextCheck(after: now, lastPrintedDay: settings.lastPrintedDay, calendar: calendar)
        scheduleCheck(after: min(15 * 60, max(5, next.timeIntervalSince(now) + 1)))
    }
}
