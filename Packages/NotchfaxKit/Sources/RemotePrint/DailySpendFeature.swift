import AppKit
import os
import PrintKit

/// 今日 AI 花费: once a day, at a time the person picks, a receipt of what this Mac spent on
/// AI models since midnight, by model and by agent. Off until turned on in the menu, and only
/// offered on a Mac that keeps a usage history (`UsageHistory`).
///
/// Launch argument, for development: `--daily-spend-demo` prints today's receipt at launch.
@MainActor
public final class DailySpendFeature: FeatureModule {
    /// Times offered in the menu; any other can be typed in.
    static let presetTimes: [(hour: Int, minute: Int)] = [
        (17, 0), (17, 30), (18, 0), (18, 30), (19, 0), (20, 0), (21, 0), (22, 0),
    ]
    /// A history that cannot be read is tried this many times on a day, ten minutes apart.
    static let attemptsPerDay = 3

    /// False for scripted runs, which should print nothing by themselves.
    public var allowsAutomaticPrints: Bool {
        get { scheduler.allowsAutomaticPrints }
        set { scheduler.allowsAutomaticPrints = newValue }
    }

    private let printer: Printer
    private let settings = DailySpendSettings()
    private let calendar = Calendar.autoupdatingCurrent
    private let log = Logger(subsystem: "com.kadaliao.notchfax", category: "daily-spend")
    private lazy var scheduler = DailyScheduler(
        printer: printer,
        name: "daily-spend",
        state: { [settings] in
            DailyScheduler.State(isOn: settings.isOn, schedule: settings.schedule, lastPrintedDay: settings.lastPrintedDay)
        },
        isBusy: { [weak self] in self?.isLoading ?? false },
        // It looks at the clock again once it is done.
        fire: { [weak self] in Task { await self?.printToday(automatic: true) } }
    )
    private var isLoading = false
    private var failures: (day: String, count: Int) = ("", 0)
    private var mac: ThisMac?

    public init(printer: Printer) {
        self.printer = printer
        printer.menu.addSection(id: "daily-spend", order: 40) { [weak self] in self?.menuEntries() ?? [] }
    }

    public func start() {
        if CommandLine.arguments.contains("--daily-spend-demo") {
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                await printToday(automatic: false)
            }
        }
        scheduler.start(after: 4)
    }

    // MARK: Menu

    private func menuEntries() -> [MenuEntry] {
        let available = UsageHistory.executable() != nil
        // Nothing to offer on a Mac without a history, unless it was turned on before.
        guard available || settings.isOn else { return [] }
        var entries: [MenuEntry] = [
            .action("打印今日 AI 花费", systemImage: "chart.bar.doc.horizontal", isEnabled: available && !isLoading) { [weak self] in
                Task { await self?.printToday(automatic: false) }
            },
        ]
        if isLoading {
            entries.append(.label("正在汇总今天的用量…"))
        }
        entries.append(.action("每天打印 AI 花费", isOn: settings.isOn) { [weak self] in self?.toggle() })
        if settings.isOn {
            entries.append(DailyTimeMenu.entry(
                presets: Self.presetTimes,
                current: settings.schedule,
                question: "每天几点打印 AI 花费？"
            ) { [weak self] hour, minute in self?.setTime(hour: hour, minute: minute) })
            if !available {
                entries.append(.label("找不到这台 Mac 的用量记录"))
            }
        }
        return entries
    }

    private func toggle() {
        settings.isOn.toggle()
        scheduler.checkSoon(after: 1)
    }

    private func setTime(hour: Int, minute: Int) {
        settings.hour = hour
        settings.minute = minute
        scheduler.checkSoon(after: 1)
    }

    // MARK: Printing

    private func printToday(automatic: Bool) async {
        guard !isLoading else {
            // One asked for by hand got there first; the daily one is still owed.
            if automatic { scheduler.checkSoon(after: 5) }
            return
        }
        isLoading = true
        defer { isLoading = false }

        let now = Date()
        let day = DailySchedule.dayKey(for: now, calendar: calendar)
        let mac = await thisMac()
        let text: String
        do throws(UsageHistory.Failure) {
            guard let executable = UsageHistory.executable() else {
                throw UsageHistory.Failure(message: "no usage history on this Mac")
            }
            let records = try await UsageHistory.today(using: executable)
            text = DailySpendReceipt.text(DaySpend(records, on: now, calendar: calendar), mac: mac, now: now, calendar: calendar)
        } catch {
            log.error("Reading today's usage failed: \(error.message, privacy: .public)")
            if automatic {
                failures = (day, failures.day == day ? failures.count + 1 : 1)
                if failures.count >= Self.attemptsPerDay {
                    // Not today, then; tomorrow it tries again.
                    settings.lastPrintedDay = day
                    scheduler.checkSoon(after: 1)
                } else {
                    scheduler.checkSoon(after: 10 * 60)
                }
            } else {
                enqueue(DailySpendReceipt.unavailable(mac: mac, now: now, calendar: calendar), day: day, priority: .normal)
            }
            return
        }
        if automatic {
            settings.lastPrintedDay = day
            scheduler.checkSoon(after: 1)
        }
        enqueue(text, day: day, priority: automatic ? .ambient : .normal)
    }

    private func enqueue(_ text: String, day: String, priority: PrintJob.Priority) {
        do {
            var job = try RemoteJobs.job(for: PrintRequest(text: text, name: "AI 花费 \(day)"))
            job.priority = priority
            printer.enqueue(job)
        } catch {
            log.error("Today's spending does not fit on a sheet: \(error.message, privacy: .public)")
        }
    }

    private func thisMac() async -> ThisMac {
        if let mac { return mac }
        let current = await ThisMac.current()
        mac = current
        return current
    }

}

/// What 今日 AI 花费 remembers between launches.
@MainActor
final class DailySpendSettings {
    private let defaults: UserDefaults
    private let prefix = "dailySpend."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Print by itself once a day. Off by default: it is an extra, not the point of the app.
    var isOn: Bool {
        get { defaults.bool(forKey: prefix + "autoPrint") }
        set { defaults.set(newValue, forKey: prefix + "autoPrint") }
    }

    var hour: Int {
        get { defaults.object(forKey: prefix + "hour") as? Int ?? 18 }
        set { defaults.set(min(23, max(0, newValue)), forKey: prefix + "hour") }
    }

    var minute: Int {
        get { defaults.object(forKey: prefix + "minute") as? Int ?? 30 }
        set { defaults.set(min(59, max(0, newValue)), forKey: prefix + "minute") }
    }

    var schedule: DailySchedule { DailySchedule(hour: hour, minute: minute) }

    /// The day (`yyyy-MM-dd`) the automatic print last went out, or was given up on.
    var lastPrintedDay: String? {
        get { defaults.string(forKey: prefix + "lastPrintedDay") }
        set { defaults.set(newValue, forKey: prefix + "lastPrintedDay") }
    }
}
