import AppKit

/// When an automatic daily print is due.
///
/// The print happens the first time the app is running at or after `hour:minute` on a
/// given day, and never twice on the same day. The rule is evaluated whenever anything
/// could have changed the answer (launch, a timer, wake from sleep, the clock or the
/// time zone changing), so it does not depend on a timer surviving sleep.
public struct DailySchedule: Sendable, Equatable {
    /// Hour of the day (0–23) from which the print is due.
    public var hour: Int
    public var minute: Int

    public init(hour: Int = 9, minute: Int = 0) {
        self.hour = min(23, max(0, hour))
        self.minute = min(59, max(0, minute))
    }

    /// A stable key for a calendar day, e.g. `2026-11-11`.
    public static func dayKey(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The moment on `date`'s day from which the print is due.
    public func dueTime(on date: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
            ?? calendar.startOfDay(for: date)
    }

    /// True if the print should happen now: past the time today and not done today.
    public func isDue(now: Date, lastPrintedDay: String?, calendar: Calendar) -> Bool {
        guard lastPrintedDay != Self.dayKey(for: now, calendar: calendar) else { return false }
        return now >= dueTime(on: now, calendar: calendar)
    }

    /// When to look again. Already done today, or past the time: tomorrow's due time.
    /// Before the time: today's.
    public func nextCheck(after now: Date, lastPrintedDay: String?, calendar: Calendar) -> Date {
        let today = dueTime(on: now, calendar: calendar)
        if now < today { return today }
        if lastPrintedDay != Self.dayKey(for: now, calendar: calendar) { return now }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        return dueTime(on: tomorrow, calendar: calendar)
    }
}

/// Whether someone is likely to see a print right now.
public enum Presence {
    /// Why nobody would see paper come out.
    public enum Absence: Sendable, Equatable, CustomStringConvertible {
        case displayAsleep
        case screenLocked
        /// No pointer movement or key press for this many seconds.
        case idle(seconds: Int)

        public var description: String {
            switch self {
            case .displayAsleep: "display asleep"
            case .screenLocked: "screen locked"
            case .idle(let seconds): "idle for \(seconds) s"
            }
        }

        /// The Mac says when this ends (`ClockWatcher` hears the wake or the unlock);
        /// idleness has to be looked at again.
        public var endsWithNotification: Bool {
            if case .idle = self { return false }
            return true
        }
    }

    /// Input older than this means nobody is looking.
    public static let idleLimit: TimeInterval = 120

    /// Why nobody is at the Mac, or `nil` if someone is.
    @MainActor
    public static func absence() -> Absence? {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return .displayAsleep }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           session["CGSSessionScreenIsLocked"] as? Bool == true {
            return .screenLocked
        }
        let idle = min(
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved),
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        )
        if idle > idleLimit { return .idle(seconds: Int(idle)) }
        return nil
    }

    /// Why a print nobody asked for should not go out now, or `nil` if the coast is clear:
    /// nobody is there, or something is open under the slot.
    @MainActor
    public static func notReady(slot: SlotActivity) -> String? {
        // The booth, or a fax being written: a daily print can wait until it is put away.
        if slot.isPresenting { return "something is open under the slot" }
        return absence()?.description
    }
}

/// Calls back whenever the answer to "is a daily print due?" could have changed without a
/// timer firing: the Mac or its screens waking, the session coming back, the screen being
/// unlocked, the day rolling over, the clock or the time zone changing.
@MainActor
public final class ClockWatcher {
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    public init(_ handler: @escaping @MainActor () -> Void) {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let events: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification),
            (NotificationCenter.default, .NSCalendarDayChanged),
            (NotificationCenter.default, .NSSystemClockDidChange),
            (NotificationCenter.default, .NSSystemTimeZoneDidChange),
            (distributed, Notification.Name("com.apple.screenIsUnlocked")),
        ]
        for (center, name) in events {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler() }
            }
            observers.append((center, token))
        }
    }
}
