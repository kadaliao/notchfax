import AppKit
import os
import PrintKit

/// 那年今日: prints a photo taken on this day in an earlier year.
///
/// Each day has a small set of pictures from different years (`MemorySet`). Only the
/// first prints by itself; every later one waits until the person asks for it, from
/// the photo's hover bar, the ticket stub that follows a photo they took off the
/// machine, or the menu. Ignoring the offer means a quiet rest of the day.
///
/// Launch arguments, for development:
/// - `--memories-sample`: use procedural sample pictures instead of the Photos library.
/// - `--memories-demo`: implies `--memories-sample`, and prints today's memories at launch.
/// - `--memories-sample-unavailable <years back,…>`: sample pictures from those years
///   fail to load, to try what happens when an iCloud original does not arrive.
@MainActor
public final class MemoriesFeature: FeatureModule {
    /// How many pictures today's set holds at most. Only the first prints by itself.
    static let dailyLimit = 3
    /// How many pictures one request tries before giving up on iCloud.
    static let loadAttempts = 4
    /// Long side of the picture loaded for a print and its export.
    static let exportPixels = 2048
    /// How long to wait for an original that has to come down from iCloud.
    static let downloadTimeout: Duration = .seconds(25)

    private let printer: Printer
    private let library: any MemoryLibrary
    private let settings: MemoriesSettings
    private let calendar = MemoryCalendar()
    private let selector: MemorySelector
    private let options: LaunchOptions
    private let log = Logger(subsystem: "com.kadaliao.notchfax", category: "memories")

    private var checkTask: Task<Void, Never>?
    private var clockWatcher: ClockWatcher?
    /// A request is fetching or downloading.
    private var isLoading = false
    private var sampleCursor = 0
    /// Candidates of the last fetch, for "is there another one?" questions.
    private var lastFetch: (day: String, candidates: [MemoryCandidate])?
    /// The next picture of the set, loading while the current one hangs so that saying
    /// yes prints it without a wait.
    private var prefetched: (id: String, task: Task<MemoryPrint.Prepared?, Never>)?
    /// The stub asking about the next picture, from the moment it is planned until it
    /// is answered or gone.
    private var stub: (offer: Offer, handle: PrintHandle?)?

    /// One question about the next picture (a photo's hover bar, or a stub). It is
    /// answered at most once: a second click, or a sheet ending after "下一张" was
    /// chosen, changes nothing.
    @MainActor
    final class Offer {
        let day: String
        var isSettled = false
        init(day: String) { self.day = day }
    }

    struct LaunchOptions {
        var useSamples = false
        var demo = false
        var unavailableYearsBack: Set<Int> = []

        init(arguments: [String] = ProcessInfo.processInfo.arguments) {
            demo = arguments.contains("--memories-demo")
            if let index = arguments.firstIndex(of: "--memories-sample-unavailable"), index + 1 < arguments.count {
                unavailableYearsBack = Set(arguments[index + 1].split(separator: ",").compactMap { Int($0) })
            }
            useSamples = demo || arguments.contains("--memories-sample") || !unavailableYearsBack.isEmpty
        }
    }

    public init(printer: Printer) {
        self.printer = printer
        options = LaunchOptions()
        library = options.useSamples ? SampleMemoryLibrary(unavailableYearsBack: options.unavailableYearsBack) : PhotoKitLibrary()
        settings = MemoriesSettings(prefix: options.useSamples ? "memories.sample." : "memories.")
        selector = MemorySelector(calendar: calendar)
        printer.menu.addSection(id: "memories", order: 10) { [weak self] in self?.menuEntries() ?? [] }
    }

    public func start() {
        clockWatcher = ClockWatcher { [weak self] in self?.scheduleCheck(after: 3) }
        if options.demo {
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                let today = calendar.dayKey(for: Date())
                settings.resetPrinted(on: today, keeping: nil)
                settings.resetDay(today)
                await run(.daily)
            }
        } else {
            refreshSetIfStarted()
        }
        scheduleCheck(after: options.demo ? 5 : 2)
    }

    /// After a relaunch, today's set is worked out again so the menu can offer to
    /// continue it. Only fetches when something has already printed today.
    private func refreshSetIfStarted() {
        let day = calendar.dayKey(for: Date())
        let record = settings.day(day)
        guard !record.shown.isEmpty, !record.isClosed, library.access().canRead, lastFetch?.day != day else { return }
        Task { [weak self] in
            guard let self, let candidates = try? await self.library.candidates(in: self.calendar.windows(for: Date())) else { return }
            if self.lastFetch?.day != day { self.lastFetch = (day, candidates) }
            let set = self.makeSet(candidates, day: day)
            self.log.notice("Today's set restored: \(set.record.shown.count, privacy: .public) shown, \(set.offerCount, privacy: .public) more on offer")
        }
    }

    // MARK: Menu

    private func menuEntries() -> [MenuEntry] {
        let access = library.access()
        let today = calendar.dayKey(for: Date())
        var entries: [MenuEntry] = [
            .action("打印那年今日", systemImage: "photo.on.rectangle.angled", isEnabled: !isLoading) { [weak self] in
                self?.request(.today)
            },
        ]
        if access.canRead, let set = cachedSet(on: today), set.hasStarted, set.offerCount > 0 {
            entries.append(.action(MemorySet.continueTitle(count: set.offerCount), systemImage: "arrow.forward", isEnabled: !isLoading) { [weak self] in
                self?.request(.next(day: today))
            })
        }
        if !settings.printed(on: today).isEmpty, access.canRead {
            entries.append(.action("再来一张", systemImage: "photo.stack", isEnabled: !isLoading) { [weak self] in
                self?.request(.another)
            })
        }
        if isLoading {
            entries.append(.label("正在取出照片…"))
        }
        entries.append(.action("每天自动打印", isOn: settings.autoPrint) { [weak self] in self?.toggleAutoPrint() })
        if settings.autoPrint {
            let hours = [7, 8, 9, 10, 12, 18, 21]
            entries.append(.submenu(title: "打印时间：\(settings.hour):00 以后", items: hours.map { hour in
                .action(String(format: "%d:00 以后", hour), isOn: settings.hour == hour) { [weak self] in self?.setHour(hour) }
            }))
        }
        if options.useSamples {
            entries.append(.label("正在使用样张图库"))
        }
        #if DEBUG
        entries.append(.action("打印样张（那年今日）", systemImage: "hammer") { [weak self] in self?.printSample() })
        #endif
        if access == .denied, let url = MemorySlip.privacySettings {
            entries.append(.action("允许访问照片…", systemImage: "lock") { NSWorkspace.shared.open(url) })
        }
        return entries
    }

    private func toggleAutoPrint() {
        settings.autoPrint.toggle()
        // Turning it on is the moment the person asks for it: the right time to ask for access.
        if settings.autoPrint, library.access() == .notDetermined {
            Task { _ = await library.requestAccess() }
        }
        scheduleCheck(after: 1)
    }

    private func setHour(_ hour: Int) {
        settings.hour = hour
        scheduleCheck(after: 1)
    }

    // MARK: Requests

    enum Request: Equatable {
        /// The automatic print: the first picture of today's set, and nothing more.
        case daily
        /// Today's best memory, again if it was printed already.
        case today
        /// The next memory not printed yet today.
        case another
        /// The next picture of today's set, asked for by the person. Carries the day the
        /// offer was made on: an offer left hanging past midnight is stale.
        case next(day: String)
    }

    private func request(_ request: Request) {
        Task { await run(request) }
    }

    func run(_ request: Request) async {
        guard !isLoading else {
            log.debug("Memory request dropped while another is loading: \(String(describing: request), privacy: .public)")
            return
        }
        isLoading = true
        defer { isLoading = false }

        let now = Date()
        let day = calendar.dayKey(for: now)
        let isAutomatic = request == .daily
        if case .next(let offered) = request, offered != day {
            log.notice("Ignoring an offer of the next memory made on another day")
            return
        }
        if !isAutomatic {
            // Asked for by hand: a stub still asking the same question has its answer.
            cancelStub()
        }
        var access = library.access()
        if access == .notDetermined {
            // The daily print never interrupts with a permission prompt.
            guard !isAutomatic else { return }
            access = await library.requestAccess()
        }
        guard access.canRead else {
            if isAutomatic {
                settings.lastPrintedDay = day
            } else {
                printer.enqueue(MemorySlip.job(.noAccess, today: now))
            }
            return
        }

        let candidates: [MemoryCandidate]
        do {
            candidates = try await library.candidates(in: calendar.windows(for: now))
        } catch {
            log.error("Fetching memories failed: \(error.localizedDescription, privacy: .public)")
            if !isAutomatic { printer.enqueue(MemorySlip.job(.noAccess, today: now)) }
            return
        }
        lastFetch = (day, candidates)
        let seed = Self.seed(for: day)
        let printed = Set(settings.printed(on: day))
        settings.lastPrintedDay = day

        // Best first; later entries are fallbacks if a picture cannot be loaded.
        let queue: [MemoryCandidate]
        switch request {
        case .daily, .next:
            let set = makeSet(candidates, day: day)
            guard set.next != nil else {
                log.notice("Today's set has nothing more to print (\(set.picks.count, privacy: .public) picks, closed: \(set.record.isClosed, privacy: .public))")
                if !isAutomatic, set.picks.isEmpty {
                    printer.enqueue(MemorySlip.job(.nothingToday(limited: access == .limited), today: now))
                }
                return
            }
            if await printFromSet(set, today: now, priority: isAutomatic ? .ambient : .normal) { return }
            // Nothing could be loaded. The daily print stays quiet; a request says so.
            log.notice("No picture of today's set could be loaded")
            if !isAutomatic { printer.enqueue(MemorySlip.job(.unavailable, today: now)) }
            return
        case .today:
            queue = selector.ranking(candidates, seed: seed)
        case .another:
            let ranking = selector.ranking(candidates, seed: seed)
            var fresh = ranking.filter { !printed.contains($0.id) }
            if fresh.isEmpty, ranking.count > 1 {
                // Every one has been shown: start over, but not with the one just printed.
                let last = settings.printed(on: day).last
                settings.resetPrinted(on: day, keeping: last)
                fresh = ranking.filter { $0.id != last }
            }
            queue = fresh.isEmpty ? ranking : fresh
        }

        if queue.isEmpty {
            printer.enqueue(MemorySlip.job(.nothingToday(limited: access == .limited), today: now))
            return
        }
        for candidate in queue.prefix(Self.loadAttempts) {
            if let item = await load(candidate) {
                printMemory(item, today: now, set: makeSet(candidates, day: day))
                return
            }
            settings.updateDay(day) { $0.unavailable.append(candidate.id) }
        }
        printer.enqueue(MemorySlip.job(.unavailable, today: now))
    }

    /// Prints the next picture of today's set. A picture that cannot be loaded is noted
    /// for the day and the set moves on to the following one. False if none could be.
    private func printFromSet(_ set: MemorySet, today: Date, priority: PrintJob.Priority) async -> Bool {
        var set = set
        let day = set.record.day
        for _ in 0..<Self.loadAttempts {
            guard let next = set.next else { return false }
            if let item = await load(next) {
                printMemory(item, today: today, priority: priority, set: set.with(settings.day(day)))
                return true
            }
            settings.updateDay(day) { $0.unavailable.append(next.id) }
            set = set.with(settings.day(day))
        }
        return false
    }

    private func makeSet(_ candidates: [MemoryCandidate], day: String) -> MemorySet {
        MemorySet(candidates: candidates, record: settings.day(day), limit: Self.dailyLimit, selector: selector, seed: Self.seed(for: day))
    }

    /// Today's set from the last fetch, for the menu and the stub, without touching the library.
    private func cachedSet(on day: String) -> MemorySet? {
        guard let lastFetch, lastFetch.day == day else { return nil }
        return makeSet(lastFetch.candidates, day: day)
    }

    /// The picture, ready to print: from the prefetch if it is the one waiting there.
    private func load(_ candidate: MemoryCandidate) async -> MemoryPrint.Prepared? {
        if let prefetched, prefetched.id == candidate.id {
            self.prefetched = nil
            // A failed prefetch has already waited out the download timeout; do not wait twice.
            return await prefetched.task.value
        }
        do {
            return try await prepare(candidate)
        } catch {
            log.notice("Skipping a memory that could not be loaded: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func prefetch(_ candidate: MemoryCandidate) {
        guard prefetched?.id != candidate.id else { return }
        prefetched?.task.cancel()
        prefetched = (candidate.id, Task { [weak self] in
            do {
                return try await self?.prepare(candidate)
            } catch {
                self?.log.notice("Prefetching the next memory failed: \(String(describing: error), privacy: .public)")
                return nil
            }
        })
    }

    /// "今天就到这": nothing more is offered today, by bar, stub or menu.
    private func endToday(_ day: String) {
        settings.updateDay(day) { $0.isClosed = true }
        prefetched?.task.cancel()
        prefetched = nil
        cancelStub()
        log.notice("Today's set ended by the person")
    }

    /// Debug: prints the next sample picture, whatever library is in use, without
    /// touching the real library's record of what was printed.
    private func printSample() {
        let sample = SampleMemoryLibrary()
        let now = Date()
        Task { [weak self] in
            guard let self else { return }
            let candidates = (try? await sample.candidates(in: self.calendar.windows(for: now))) ?? []
            let ranking = self.selector.ranking(candidates)
            guard !ranking.isEmpty else { return }
            let pick = ranking[self.sampleCursor % ranking.count]
            self.sampleCursor += 1
            guard let image = try? await sample.image(for: pick, maxPixel: Self.exportPixels, timeout: .seconds(5)) else { return }
            let printImage = await Self.downscale(image, to: MemoryPrint.printPixels)
            let item = MemoryPrint.Prepared(candidate: pick, printImage: printImage, exportImage: image)
            self.printer.enqueue(MemoryPrint.job(item, today: now, calendar: self.calendar, actions: []))
        }
    }

    // MARK: Printing

    @discardableResult
    private func printMemory(_ item: MemoryPrint.Prepared, today: Date, priority: PrintJob.Priority = .normal, set: MemorySet) -> PrintHandle {
        let day = calendar.dayKey(for: today)
        let candidate = item.candidate
        cancelStub()
        settings.recordPrinted(candidate.id, on: day)
        let frame = set.frame(of: candidate)
        let after = set.recordingShown(candidate)
        // Only a picture of the set asks about the next one.
        let upNext = frame == nil ? nil : after.next

        var actions: [PaperAction] = []
        let offer = upNext == nil ? nil : Offer(day: day)
        if let upNext, let current = offer {
            actions = [
                PaperAction(id: "next", title: MemorySet.nextTitle(year: after.year(upNext)), systemImage: "arrow.forward") { [weak self] handle in
                    handle.retract()
                    guard !current.isSettled else { return }
                    current.isSettled = true
                    self?.request(.next(day: day))
                },
                PaperAction(id: "enough", title: "今天就到这") { [weak self] handle in
                    handle.retract()
                    current.isSettled = true
                    self?.endToday(day)
                },
            ]
        } else if hasAnother(than: candidate, day: day) {
            actions.append(PaperAction(id: "another", title: "再来一张", systemImage: "photo.stack") { [weak self] handle in
                handle.retract()
                self?.request(.another)
            })
        }
        let job = MemoryPrint.job(
            item, today: today, calendar: calendar, frame: frame, actions: actions, priority: priority,
            onEvent: { [weak self] event, _ in
                if event == .finishedFeeding, let upNext, offer?.isSettled == false { self?.prefetch(upNext) }
            }
        )
        let handle = printer.enqueue(job)
        log.notice("Printing a memory: frame \(frame?.label ?? "-", privacy: .public), \(priority == .ambient ? "by itself" : "asked for", privacy: .public), \(upNext == nil ? 0 : after.offerCount, privacy: .public) more on offer")
        if let offer {
            Task { [weak self] in
                let outcome = await handle.outcome()
                self?.photoEnded(outcome, offer: offer)
            }
        }
        return handle
    }

    /// A picture of the set is gone. Only a hands-on ending (taken off the machine, kept
    /// or thrown away) earns the stub; a photo left to retract by itself means "not now".
    private func photoEnded(_ outcome: PrintOutcome, offer: Offer) {
        guard !offer.isSettled else { return }
        offer.isSettled = true
        switch outcome {
        case .torn, .draggedOut:
            offerStub(day: offer.day)
        case .retracted:
            log.notice("Memory retracted untouched: no stub, nothing more unless asked")
        case .cancelled:
            break
        }
    }

    /// Feeds the ticket stub asking whether to print the next picture.
    private func offerStub(day: String) {
        guard day == calendar.dayKey(for: Date()), library.access().canRead,
              let set = cachedSet(on: day), set.next != nil else { return }
        cancelStub()
        let offer = Offer(day: day)
        stub = (offer, nil)
        let years = set.remainingYears
        Task { [weak self] in
            // A moment after the photo has gone, as if the machine had thought about it.
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !offer.isSettled, !self.isLoading else { return }
            let handle = self.printer.enqueue(MemoryStub.job(years: years) { [weak self] handle in
                handle.retract()
                guard !offer.isSettled else { return }
                offer.isSettled = true
                self?.log.notice("Stub answered: printing the next memory")
                if self?.stub?.offer === offer { self?.stub = nil }
                self?.request(.next(day: day))
            })
            self.stub = (offer, handle)
            self.log.notice("Stub offered: \(years.count, privacy: .public) left")
            Task { [weak self] in
                for await event in handle.events {
                    self?.log.debug("Stub event: \(String(describing: event), privacy: .public)")
                }
            }
            Task { [weak self] in
                // A question is only worth asking right away. If something else holds
                // the slot, drop it rather than ask out of context later.
                try? await Task.sleep(for: .seconds(3))
                if handle.state == .queued {
                    self?.log.notice("Stub dropped: the slot was busy")
                    handle.cancel()
                }
            }
            let outcome = await handle.outcome()
            if !offer.isSettled {
                offer.isSettled = true
                self.log.notice("Stub ended unanswered (\(String(describing: outcome), privacy: .public)): quiet for the rest of the day")
            }
            if self.stub?.offer === offer { self.stub = nil }
        }
    }

    /// Withdraws the stub, planned or out, when the question has been answered some other way.
    private func cancelStub() {
        guard let stub else { return }
        self.stub = nil
        stub.offer.isSettled = true
        stub.handle?.cancel()
    }

    private func hasAnother(than candidate: MemoryCandidate, day: String) -> Bool {
        guard let lastFetch, lastFetch.day == day else { return false }
        return selector.ranking(lastFetch.candidates).contains { $0.id != candidate.id }
    }

    private func prepare(_ candidate: MemoryCandidate) async throws -> MemoryPrint.Prepared {
        let image = try await library.image(for: candidate, maxPixel: Self.exportPixels, timeout: Self.downloadTimeout)
        let printImage = await Self.downscale(image, to: MemoryPrint.printPixels)
        return MemoryPrint.Prepared(candidate: candidate, printImage: printImage, exportImage: image)
    }

    @concurrent
    private static func downscale(_ image: CGImage, to pixels: Int) async -> CGImage {
        ImageTools.downscaled(image, maxPixel: pixels)
    }

    private static func seed(for day: String) -> UInt64 {
        UInt64(truncatingIfNeeded: MemorySelector.jitter(day, seed: 0x5eed).bitPattern)
    }

    // MARK: Daily schedule

    private var schedule: DailySchedule { DailySchedule(hour: settings.hour) }

    /// Looks at the clock now (after a short grace period) and again whenever the answer
    /// could change. Re-checks at least every quarter hour so a missed wake-up or a
    /// clock change never leaves the timer stale.
    private func scheduleCheck(after delay: TimeInterval) {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func check() {
        let now = Date()
        guard settings.autoPrint else { return }
        if schedule.isDue(now: now, lastPrintedDay: settings.lastPrintedDay, calendar: calendar.calendar) {
            if let reason = Presence.notReady(slot: printer.activity) {
                // Nobody to see it yet; look again shortly.
                log.debug("Daily memory postponed: \(reason, privacy: .public)")
                scheduleCheck(after: 30)
                return
            }
            request(.daily)
        }
        let next = schedule.nextCheck(after: now, lastPrintedDay: calendar.dayKey(for: now), calendar: calendar.calendar)
        scheduleCheck(after: min(15 * 60, max(5, next.timeIntervalSince(now) + 1)))
    }
}
