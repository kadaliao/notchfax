import Foundation
import Testing

@testable import PrintKit

@Suite struct DailyScheduleTests {
    private static let shanghai: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    let calendar = Self.shanghai
    let schedule = DailySchedule(hour: 9)

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func notDueBeforeTheHour() {
        #expect(!schedule.isDue(now: date(2026, 11, 11, 8, 59), lastPrintedDay: nil, calendar: calendar))
        #expect(schedule.nextCheck(after: date(2026, 11, 11, 8, 0), lastPrintedDay: nil, calendar: calendar) == date(2026, 11, 11, 9))
    }

    @Test func dueFromTheHourUntilMidnight() {
        #expect(schedule.isDue(now: date(2026, 11, 11, 9, 0), lastPrintedDay: "2026-11-10", calendar: calendar))
        // Mac woke up late in the evening: still today's print.
        #expect(schedule.isDue(now: date(2026, 11, 11, 23, 50), lastPrintedDay: "2026-11-10", calendar: calendar))
    }

    @Test func neverTwiceOnTheSameDay() {
        let now = date(2026, 11, 11, 14)
        #expect(!schedule.isDue(now: now, lastPrintedDay: "2026-11-11", calendar: calendar))
        #expect(schedule.nextCheck(after: now, lastPrintedDay: "2026-11-11", calendar: calendar) == date(2026, 11, 12, 9))
    }

    @Test func dayRolloverMakesItDueAgain() {
        // Printed late yesterday; the Mac slept through midnight and wakes at 10:00.
        #expect(schedule.isDue(now: date(2026, 11, 12, 10), lastPrintedDay: "2026-11-11", calendar: calendar))
        // Woken just after midnight: wait for the hour.
        #expect(!schedule.isDue(now: date(2026, 11, 12, 0, 5), lastPrintedDay: "2026-11-11", calendar: calendar))
    }

    @Test func minutesCount() {
        let evening = DailySchedule(hour: 18, minute: 30)
        #expect(!evening.isDue(now: date(2026, 11, 25, 18, 29), lastPrintedDay: nil, calendar: calendar))
        #expect(evening.isDue(now: date(2026, 11, 25, 18, 30), lastPrintedDay: nil, calendar: calendar))
        #expect(evening.nextCheck(after: date(2026, 11, 25, 12), lastPrintedDay: nil, calendar: calendar) == date(2026, 11, 25, 18, 30))
    }

    @Test func hoursAndMinutesAreClamped() {
        #expect(DailySchedule(hour: 30).hour == 23)
        #expect(DailySchedule(hour: -2).hour == 0)
        #expect(DailySchedule(hour: 9, minute: 75).minute == 59)
    }

    @Test func dayKeysAreLocal() {
        #expect(DailySchedule.dayKey(for: date(2026, 11, 25, 0, 30), calendar: calendar) == "2026-11-25")
    }
}

@Suite struct DailySchedulerTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    private static func at(_ hour: Int, _ minute: Int, day: Int = 20) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private static func decide(
        isOn: Bool = true,
        allowed: Bool = true,
        last: String? = nil,
        now: Date,
        notReady: String? = nil
    ) -> DailyScheduler.Decision {
        DailyScheduler.decide(
            state: .init(isOn: isOn, schedule: DailySchedule(hour: 18, minute: 30), lastPrintedDay: last),
            allowed: allowed,
            now: now,
            calendar: calendar,
            notReady: notReady
        )
    }

    @Test func `off, or a scripted run, never prints`() {
        #expect(Self.decide(isOn: false, now: Self.at(19, 0)) == .off)
        #expect(Self.decide(allowed: false, now: Self.at(19, 0)) == .off)
    }

    @Test func `before the time it waits for the time`() {
        #expect(Self.decide(now: Self.at(9, 0)) == .wait(until: Self.at(18, 30)))
    }

    @Test func `due and someone there: print; due and nobody there: look again shortly`() {
        #expect(Self.decide(now: Self.at(18, 30)) == .fire)
        #expect(Self.decide(now: Self.at(23, 59), notReady: "screen locked") == .postponed(reason: "screen locked"))
    }

    @Test func `printed today: nothing until tomorrow's time, whoever is there`() {
        #expect(Self.decide(last: "2026-12-20", now: Self.at(19, 0), notReady: "idle") == .wait(until: Self.at(18, 30, day: 21)))
        // Yesterday's print does not count for today.
        #expect(Self.decide(last: "2026-12-19", now: Self.at(19, 0)) == .fire)
    }

    @Test func `the time menu lists the presets and the current time, in order`() {
        let presets: [(hour: Int, minute: Int)] = [(18, 0), (9, 0)]
        let listed = DailyTimeMenu.times(presets: presets, current: DailySchedule(hour: 12, minute: 45))
        #expect(listed.map { "\($0.hour):\($0.minute)" } == ["9:0", "12:45", "18:0"])
        let same = DailyTimeMenu.times(presets: presets, current: DailySchedule(hour: 9, minute: 0))
        #expect(same.count == 2)
    }
}
