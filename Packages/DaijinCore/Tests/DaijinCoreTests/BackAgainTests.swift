import Foundation
import Testing
@testable import DaijinCore

@Suite("Back after a long time")
struct BackAgainTests {
    private static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Fixture.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 13))!
    }

    private func visits(_ dates: [Date], at place: Place = Spots.kiosk) -> [Visit] {
        dates.enumerated().map { Visit(id: .init("v\($0)"), placeID: place.id, startedAt: $1, origin: .photo, audience: .friends, createdAt: $1) }
    }

    private func words(_ last: Date, _ now: Date, count: Int = 3) -> String? {
        let earlier = (0..<count).map { last - Double($0) * 86_400 }
        return BackAgain.words(at: Spots.kiosk.id, on: now, among: visits(earlier), calendar: Fixture.calendar)
    }

    @Test("The words", arguments: [
        (day(2026, 12, 16), nil), (day(2026, 10, 18), nil), (day(2026, 10, 17), "Back after 2 months"), (day(2026, 9, 1), "Back after 3 months"),
        (day(2026, 4, 16), "Back after 8 months"), (day(2025, 12, 20), "Back after 11 months"), (day(2025, 12, 16), "Back after a year"),
        (day(2025, 1, 2), "Back after a year"), (day(2024, 12, 16), "Back after 2 years"), (day(2021, 6, 1), "Back after 5 years"),
    ] as [(Date, String?)])
    func wording(_ last: Date, _ expected: String?) { #expect(words(last, Self.day(2026, 12, 16).addingTimeInterval(3 * 3600)) == expected) }

    @Test("Only at a place visited three times, counting neither this visit nor a deleted one")
    func threeTimes() {
        let now = Fixture.date(16, 18), old = Self.day(2026, 4, 16)
        #expect(words(old, now, count: 2) == nil)
        var some = visits([old, old - 86_400, old - 2 * 86_400])
        // The visit just kept is one of the journal's by now.
        let this = Visit(id: .init("now"), placeID: Spots.kiosk.id, startedAt: now, origin: .photo, audience: .friends, createdAt: now)
        #expect(BackAgain.words(at: Spots.kiosk.id, on: now, leavingOut: this.id, among: some + [this], calendar: Fixture.calendar) == "Back after 8 months")
        some[0].deletedAt = now
        #expect(BackAgain.words(at: Spots.kiosk.id, on: now, among: some, calendar: Fixture.calendar) == nil)
        #expect(BackAgain.words(at: Spots.garage.id, on: now, among: visits([old, old, old]), calendar: Fixture.calendar) == nil)
    }

    @Test("The second visit after coming back is just a visit")
    func onlyOnce() async throws {
        let store = try await JournalStore.fixture(), old = Self.day(2026, 4, 16)
        for (index, date) in [old, old - 86_400, old - 2 * 86_400].enumerated() {
            try await store.addVisit(id: .init("\(index)"), at: Spots.kiosk.id, startedAt: date, origin: .payment, now: Fixture.now)
        }
        #expect(try await store.backAgain(at: Spots.kiosk.id, on: Fixture.date(15), calendar: Fixture.calendar) == "Back after 8 months")
        try await store.addVisit(id: .init("back"), at: Spots.kiosk.id, startedAt: Fixture.date(15), origin: .photo, now: Fixture.now)
        #expect(try await store.backAgain(at: Spots.kiosk.id, on: Fixture.date(15), leavingOut: .init("back"), calendar: Fixture.calendar) == "Back after 8 months")
        #expect(try await store.backAgain(at: Spots.kiosk.id, on: Fixture.date(16), calendar: Fixture.calendar) == nil)
    }
}
