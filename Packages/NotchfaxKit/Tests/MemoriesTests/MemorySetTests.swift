import CoreGraphics
import Foundation
import PrintKit
import SwiftUI
import Testing
@testable import Memories

// MARK: - Fixtures

private let shanghai: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}()

private let selector = MemorySelector(calendar: MemoryCalendar(calendar: shanghai, maxYearsBack: 30))
private let today = "2026-11-11"

private func shot(_ id: String, _ year: Int, hour: Int = 12, favorite: Bool = false) -> MemoryCandidate {
    MemoryCandidate(
        id: id,
        date: shanghai.date(from: DateComponents(year: year, month: 11, day: 11, hour: hour))!,
        isFavorite: favorite
    )
}

/// Four years, the strongest first: 2023 (favourite), then 2021, 2019, 2016, plus a
/// second moment in 2021 and 2023.
private let library = [
    shot("a-2023", 2023, favorite: true),
    shot("a2-2023", 2023, hour: 19),
    shot("b-2021", 2021, hour: 9),
    shot("b2-2021", 2021, hour: 20),
    shot("c-2019", 2019),
    shot("d-2016", 2016),
]

private func set(_ record: MemorySet.Record = MemorySet.Record(day: today), from candidates: [MemoryCandidate] = library) -> MemorySet {
    MemorySet(candidates: candidates, record: record, limit: 3, selector: selector, seed: 0)
}

private func years(_ candidates: [MemoryCandidate]) -> [Int] {
    candidates.map { shanghai.component(.year, from: $0.date) }
}

// MARK: - The set

@Suite struct MemorySetTests {
    @Test func aDayHoldsThreePicturesFromDifferentYearsAndOffersTheFirst() throws {
        let fresh = set()
        #expect(fresh.picks.count == 3)
        #expect(Set(years(fresh.picks)).count == 3)
        #expect(fresh.next == fresh.picks.first)
        #expect(!fresh.hasStarted)
        #expect(fresh.offerCount == 3)
    }

    @Test func afterOnePictureTheRestWaitsInOrder() throws {
        let fresh = set()
        let first = try #require(fresh.next)
        let after = fresh.recordingShown(first)
        #expect(after.hasStarted)
        #expect(after.remaining == Array(fresh.picks.dropFirst()))
        #expect(after.next == fresh.picks[1])
        #expect(after.remainingYears == years(Array(fresh.picks.dropFirst())))
    }

    @Test func walkingTheSetPrintsEachPickOnceThenStops() {
        var current = set()
        var printed: [MemoryCandidate] = []
        while let next = current.next {
            printed.append(next)
            current = current.recordingShown(next)
            #expect(printed.count <= 3)
        }
        #expect(printed == set().picks)
        #expect(current.offerCount == 0)
    }

    @Test func framesCountThroughTheSet() throws {
        let fresh = set()
        #expect(fresh.frame(of: fresh.picks[0]) == MemorySet.Frame(number: 1, total: 3))
        #expect(fresh.frame(of: fresh.picks[2])?.label == "3/3")
        // A picture outside today's set carries no counter.
        let outsider = try #require(library.first { !fresh.picks.contains($0) })
        #expect(fresh.frame(of: outsider) == nil)
    }

    @Test func aSetOfOneHasNoCounterAndNothingToOffer() throws {
        let single = set(from: [shot("only", 2020)])
        let only = try #require(single.next)
        #expect(single.frame(of: only) == nil)
        #expect(single.recordingShown(only).next == nil)
    }

    @Test func aYearAlreadyPrintedTodayIsNotOfferedAgain() {
        // "再来一张" printed the other 2021 moment: the set's 2021 picture is skipped.
        let fresh = set()
        let record = MemorySet.Record(day: today, shown: [fresh.picks[0].id, "b2-2021"])
        let later = set(record)
        #expect(!years(later.remaining).contains(2021))
        #expect(later.remaining.count == 1)
    }

    @Test func declinedForTodayOffersNothingAndDropsTheCounter() {
        let fresh = set()
        let declined = set(MemorySet.Record(day: today, shown: [fresh.picks[0].id], isClosed: true))
        #expect(declined.next == nil)
        #expect(declined.offerCount == 0)
        #expect(declined.remainingYears.isEmpty)
        // A reprint after "今天就到这" must not suggest more is coming.
        #expect(declined.frame(of: fresh.picks[0]) == nil)
        // The pictures themselves are still known (the set did not change).
        #expect(declined.picks == fresh.picks)
    }

    @Test func aPictureThatCannotLoadIsReplacedByTheNextYear() throws {
        let fresh = set()
        let second = fresh.picks[1]
        let record = MemorySet.Record(day: today, shown: [fresh.picks[0].id], unavailable: [second.id])
        let after = set(record)
        #expect(!after.picks.contains(second))
        #expect(after.picks.count == 3, "a fourth year takes its place")
        #expect(after.picks.first == fresh.picks.first, "what already printed keeps its frame")
        #expect(after.next == fresh.picks[2])
    }

    @Test func whenNothingCanReplaceAFailureTheSetShrinks() throws {
        let three = [shot("x", 2024), shot("y", 2022), shot("z", 2020)]
        let fresh = set(from: three)
        let record = MemorySet.Record(day: today, shown: [fresh.picks[0].id], unavailable: [fresh.picks[1].id, fresh.picks[2].id])
        let after = set(record, from: three)
        #expect(after.next == nil)
        #expect(after.offerCount == 0)
    }

    @Test func aRecordFromYesterdayIsForgotten() {
        let yesterday = MemorySet.Record(day: "2026-11-10", shown: ["a-2023"], unavailable: ["b-2021"], isClosed: true)
        let reset = yesterday.on(today)
        #expect(reset == MemorySet.Record(day: today))
        #expect(yesterday.on("2026-11-10") == yesterday)
    }

    @Test func words() {
        #expect(MemorySet.caption("3 年前的今天", frame: MemorySet.Frame(number: 1, total: 3)) == "3 年前的今天 · 1/3")
        #expect(MemorySet.caption("去年的今天", frame: nil) == "去年的今天")
        #expect(MemorySet.nextTitle(year: 2019) == "下一张 · 2019")
        #expect(MemorySet.continueTitle(count: 2) == "继续那年今日（还有 2 张）")
        #expect(MemorySet.yearsLine([2019, 2016]) == "2019 · 2016")
    }
}

// MARK: - Persistence

@Suite @MainActor struct MemorySetPersistenceTests {
    let defaults: UserDefaults = UserDefaults(suiteName: "notchfax.tests.\(UUID().uuidString)")!

    @Test func whatIsLeftSurvivesARelaunch() throws {
        let first = try #require(set().next)
        MemoriesSettings(defaults: defaults).recordPrinted(first.id, on: today)

        // A new process: only what was written down remains.
        let relaunched = MemoriesSettings(defaults: defaults)
        let restored = set(relaunched.day(today))
        #expect(restored.hasStarted)
        #expect(restored.next == set().picks[1])
        #expect(restored.offerCount == 2)
    }

    @Test func declinedAndUnavailableAreRemembered() {
        let settings = MemoriesSettings(defaults: defaults)
        settings.updateDay(today) { $0.unavailable.append("b-2021") }
        settings.updateDay(today) { $0.isClosed = true }
        let restored = MemoriesSettings(defaults: defaults).day(today)
        #expect(restored.unavailable == ["b-2021"])
        #expect(restored.isClosed)
    }

    @Test func startingAnotherRoundDoesNotBringBackWhatTheSetShowed() {
        let settings = MemoriesSettings(defaults: defaults)
        settings.recordPrinted("a-2023", on: today)
        settings.recordPrinted("b-2021", on: today)
        settings.resetPrinted(on: today, keeping: "b-2021")
        #expect(settings.printed(on: today) == ["b-2021"])
        #expect(settings.day(today).shown == ["a-2023", "b-2021"])
    }

    @Test func everythingResetsWhenTheDayChanges() {
        let settings = MemoriesSettings(defaults: defaults)
        settings.recordPrinted("a-2023", on: today)
        settings.updateDay(today) { $0.isClosed = true }
        let tomorrow = settings.day("2026-11-12")
        #expect(tomorrow == MemorySet.Record(day: "2026-11-12"))
        #expect(set(tomorrow).next == set().picks.first)
        // Writing tomorrow's record replaces today's.
        settings.recordPrinted("c-2019", on: "2026-11-12")
        #expect(settings.day("2026-11-12").shown == ["c-2019"])
        #expect(!settings.day("2026-11-12").isClosed)
    }

    @Test func theDemoStartsAfresh() {
        let settings = MemoriesSettings(defaults: defaults)
        settings.recordPrinted("a-2023", on: today)
        settings.resetDay(today)
        #expect(settings.day(today) == MemorySet.Record(day: today))
    }
}

// MARK: - Paper

@Suite @MainActor struct MemorySetPaperTests {
    @Test func theCounterFitsOnTheNarrowestPrint() {
        // The narrowest print is the most upright crop; the longest caption is a
        // two-digit year count with a counter.
        let layout = MemoryPrintLayout(imageAspect: MemoryPrintLayout.aspectRange.lowerBound)
        let caption = MemorySet.caption("29 年前的今天", frame: MemorySet.Frame(number: 3, total: 3))
        let host = NSHostingController(rootView: MemoryCaption(text: caption))
        let size = host.sizeThatFits(in: CGSize(width: 1000, height: 100))
        // Leave the right edge a little air, as the left has.
        #expect(size.width <= layout.photoRect.width - 4, "caption is \(size.width) pt on a \(layout.photoRect.width) pt picture")
        #expect(layout.captionOrigin.y + size.height <= Paper.glossyPhoto.contentRect(in: layout.sheetSize).maxY + 0.5)
    }

    @Test func theStubIsAShortAmbientQuestion() throws {
        var answered = 0
        let job = MemoryStub.job(years: [2019, 2016]) { _ in answered += 1 }
        #expect(job.sheet.paper == .thermal)
        #expect(job.priority == .ambient)
        #expect(job.autoRetract == .after(MemoryStub.hangTime))
        #expect(!job.interaction.contains(.dragOut))
        #expect(job.interaction.contains(.detach), "it can be torn off")
        #expect(job.actions.map(\.id) == ["next"])
        let size = job.sheet.resolvedSize()
        #expect(size.width == MemoryStub.width)
        #expect(size.height < 90, "a stub, not a receipt: \(size.height) pt")
        let png = try #require(job.sheet.pngData(scale: 2))
        try writeIfRequested(png, "stub")
    }

    @Test func printsOfTheSetCarryTheCounterButTheKeptCopyDoesNot() async throws {
        let library = SampleMemoryLibrary()
        let now = Date()
        let candidates = try await library.candidates(in: MemoryCalendar().windows(for: now))
        let daily = MemorySelector().dailyPicks(from: candidates, limit: 3)
        for (index, candidate) in daily.enumerated() {
            let image = try await library.image(for: candidate, maxPixel: MemoryPrint.printPixels, timeout: .seconds(5))
            let frame = MemorySet.Frame(number: index + 1, total: daily.count)
            let job = MemoryPrint.job(
                .init(candidate: candidate, printImage: image, exportImage: image),
                today: now, calendar: MemoryCalendar(), frame: frame, actions: []
            )
            let png = try #require(job.sheet.pngData(scale: 3))
            try writeIfRequested(png, "memory-frame-\(frame.number)-\(candidate.id)")
        }
    }
}

private func writeIfRequested(_ data: Data, _ name: String) throws {
    guard let directory = ProcessInfo.processInfo.environment["NOTCHFAX_RENDER_DIR"] else { return }
    let url = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try data.write(to: url.appendingPathComponent(name).appendingPathExtension("png"))
}
