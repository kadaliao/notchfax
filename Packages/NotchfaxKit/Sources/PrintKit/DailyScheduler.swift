import AppKit
import os

/// Runs one print a day: the loop every daily feature (那年今日, 一句话, 今日 AI 花费) shares.
///
/// It looks at the clock at launch, whenever `ClockWatcher` says the answer could have
/// changed, and at least every quarter hour, and calls `fire` the first time the print is
/// due and someone is there to see it. The feature keeps its own settings and says so
/// through `state`; after anything that changes the answer (a toggle, a new time, a
/// finished or failed print) it calls `checkSoon`.
@MainActor
public final class DailyScheduler {
    /// What the feature's settings say right now.
    public struct State: Sendable, Equatable {
        public var isOn: Bool
        public var schedule: DailySchedule
        /// The day (`yyyy-MM-dd`) the print last went out or was given up on.
        public var lastPrintedDay: String?

        public init(isOn: Bool, schedule: DailySchedule, lastPrintedDay: String?) {
            self.isOn = isOn
            self.schedule = schedule
            self.lastPrintedDay = lastPrintedDay
        }
    }

    /// What one look at the clock decides.
    public enum Decision: Sendable, Equatable {
        /// Turned off, or not allowed in this run: nothing to wait for.
        case off
        /// Due, and someone would see it.
        case fire
        /// Due, but not now; look again shortly.
        case postponed(reason: String)
        /// Not due; look again at this time at the latest.
        case wait(until: Date)
    }

    /// The longest the loop sleeps, so a missed wake-up or clock change never leaves it stale.
    public static let longestWait: TimeInterval = 15 * 60
    /// How soon to look again when the print is due but nobody would see it.
    public static let postponement: TimeInterval = 30

    /// False for scripted runs, which should print nothing by themselves.
    public var allowsAutomaticPrints = true {
        didSet { if isStarted, allowsAutomaticPrints != oldValue { checkSoon() } }
    }

    private let printer: Printer
    private let log: Logger
    private let state: @MainActor () -> State
    private let isBusy: @MainActor () -> Bool
    private let fire: @MainActor () -> Void
    private var checkTask: Task<Void, Never>?
    private var clockWatcher: ClockWatcher?
    private var isStarted = false

    /// - Parameters:
    ///   - name: the log category, e.g. `"daily-spend"`.
    ///   - state: read at every look, so it always reflects the current settings.
    ///   - isBusy: true while the feature is already producing its print; the look is
    ///     put off like any other "not now".
    ///   - fire: start today's print. Record the day (or the failure) in the feature's
    ///     settings and call `checkSoon` when that is done.
    public init(
        printer: Printer,
        name: String,
        state: @escaping @MainActor () -> State,
        isBusy: @escaping @MainActor () -> Bool = { false },
        fire: @escaping @MainActor () -> Void
    ) {
        self.printer = printer
        log = Logger(subsystem: "com.kadaliao.notchfax", category: name)
        self.state = state
        self.isBusy = isBusy
        self.fire = fire
    }

    /// Starts watching the clock; the first look happens after `delay` seconds.
    public func start(after delay: TimeInterval = 3) {
        isStarted = true
        clockWatcher = ClockWatcher { [weak self] in self?.checkSoon(after: 3) }
        checkSoon(after: delay)
    }

    /// Looks at the clock after `delay` seconds, replacing any look already planned.
    public func checkSoon(after delay: TimeInterval = 1) {
        guard isStarted else { return }
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func check() {
        let now = Date()
        let decision = Self.decide(
            state: state(),
            allowed: allowsAutomaticPrints,
            now: now,
            calendar: .autoupdatingCurrent,
            notReady: isBusy() ? "already printing" : Presence.notReady(slot: printer.activity)
        )
        switch decision {
        case .off:
            break
        case .fire:
            fire()
            // The feature calls `checkSoon` when it is done; this is only the safety net.
            checkSoon(after: Self.longestWait)
        case .postponed(let reason):
            log.debug("Daily print postponed: \(reason, privacy: .public)")
            checkSoon(after: Self.postponement)
        case .wait(let until):
            checkSoon(after: min(Self.longestWait, max(5, until.timeIntervalSince(now) + 1)))
        }
    }

    /// The rule itself, free of clocks and windows.
    public nonisolated static func decide(
        state: State,
        allowed: Bool,
        now: Date,
        calendar: Calendar,
        notReady: String?
    ) -> Decision {
        guard state.isOn, allowed else { return .off }
        if state.schedule.isDue(now: now, lastPrintedDay: state.lastPrintedDay, calendar: calendar) {
            if let notReady { return .postponed(reason: notReady) }
            return .fire
        }
        return .wait(until: state.schedule.nextCheck(after: now, lastPrintedDay: state.lastPrintedDay, calendar: calendar))
    }
}

/// The 「打印时间」 submenu the daily features share: a few preset times, the current one
/// if it is not among them, and 「其他时间…」 to type any other.
@MainActor
public enum DailyTimeMenu {
    public static func clock(_ hour: Int, _ minute: Int) -> String {
        String(format: "%d:%02d", hour, minute)
    }

    /// - Parameters:
    ///   - question: the title of the 「其他时间…」 dialog, e.g. 「每天几点打印 AI 花费？」.
    ///   - choose: called with the time picked, from a preset or the dialog.
    public static func entry(
        presets: [(hour: Int, minute: Int)],
        current: DailySchedule,
        question: String,
        choose: @escaping @MainActor (_ hour: Int, _ minute: Int) -> Void
    ) -> MenuEntry {
        var entries: [MenuEntry] = times(presets: presets, current: current).map { time in
            .action(clock(time.hour, time.minute), isOn: time == (current.hour, current.minute)) {
                choose(time.hour, time.minute)
            }
        }
        entries.append(.separator)
        entries.append(.action("其他时间…") {
            if let time = ask(question, current: current) { choose(time.hour, time.minute) }
        })
        return .submenu(title: "打印时间：\(clock(current.hour, current.minute))", items: entries)
    }

    /// The presets in order, with the current time added if it is none of them.
    nonisolated static func times(presets: [(hour: Int, minute: Int)], current: DailySchedule) -> [(hour: Int, minute: Int)] {
        var times = presets
        if !times.contains(where: { $0 == (current.hour, current.minute) }) {
            times.append((current.hour, current.minute))
        }
        return times.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    private static func ask(_ question: String, current: DailySchedule) -> (hour: Int, minute: Int)? {
        let calendar = Calendar.autoupdatingCurrent
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = .hourMinute
        picker.dateValue = current.dueTime(on: Date(), calendar: calendar)
        picker.sizeToFit()

        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "到点时如果没人在电脑前，会等你回来再打。"
        alert.accessoryView = picker
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let time = calendar.dateComponents([.hour, .minute], from: picker.dateValue)
        return (time.hour ?? current.hour, time.minute ?? current.minute)
    }
}
