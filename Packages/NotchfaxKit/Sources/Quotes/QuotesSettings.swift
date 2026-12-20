import Foundation
import PrintKit

/// What 一句话 remembers between launches.
@MainActor
final class QuotesSettings {
    private let defaults: UserDefaults
    private let prefix = "quotes."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Print one by itself every day. Off by default: nobody asked for paper yet.
    var isOn: Bool {
        get { defaults.bool(forKey: prefix + "autoPrint") }
        set { defaults.set(newValue, forKey: prefix + "autoPrint") }
    }

    var hour: Int {
        get { defaults.object(forKey: prefix + "hour") as? Int ?? 10 }
        set { defaults.set(min(23, max(0, newValue)), forKey: prefix + "hour") }
    }

    var minute: Int {
        get { defaults.object(forKey: prefix + "minute") as? Int ?? 0 }
        set { defaults.set(min(59, max(0, newValue)), forKey: prefix + "minute") }
    }

    var schedule: DailySchedule { DailySchedule(hour: hour, minute: minute) }

    /// The day (`yyyy-MM-dd`) the automatic print last went out.
    var lastPrintedDay: String? {
        get { defaults.string(forKey: prefix + "lastPrintedDay") }
        set { defaults.set(newValue, forKey: prefix + "lastPrintedDay") }
    }

    /// Never empty: turning off the last collection is refused by the menu, and a stored
    /// value that names none falls back to all of them.
    var collections: Set<QuoteCollection> {
        get {
            let stored = (defaults.stringArray(forKey: prefix + "collections") ?? []).compactMap(QuoteCollection.init(rawValue:))
            return stored.isEmpty ? Set(QuoteCollection.allCases) : Set(stored)
        }
        set {
            let values = QuoteCollection.allCases.filter(newValue.contains).map(\.rawValue)
            defaults.set(values.isEmpty ? nil : values, forKey: prefix + "collections")
        }
    }

    /// Ids already printed in this round, oldest first.
    var shown: [String] {
        get { defaults.stringArray(forKey: prefix + "shown") ?? [] }
        set { defaults.set(newValue, forKey: prefix + "shown") }
    }

    /// When the feed was last tried, whether it worked or not.
    var lastFeedAttempt: Date? {
        get { defaults.object(forKey: prefix + "feedCheckedAt") as? Date }
        set { defaults.set(newValue, forKey: prefix + "feedCheckedAt") }
    }
}
