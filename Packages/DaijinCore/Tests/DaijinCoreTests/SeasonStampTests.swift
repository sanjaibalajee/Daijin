import Foundation
import Testing
@testable import DaijinCore

@Suite("Season stamps")
struct SeasonStampTests {
    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        Fixture.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test("The first and the last minute of each season, and the minute outside it", arguments: [
        (Season.monsoon, City.bengaluru, (6, 1), (9, 30)), (.monsoon, .chennai, (10, 1), (12, 31)), (.pongal, .chennai, (1, 14), (1, 17)),
        (.mango, .chennai, (4, 1), (6, 30)), (.mango, .bengaluru, (4, 1), (6, 30)), (.rajyotsava, .bengaluru, (11, 1), (11, 7)),
    ])
    func edges(_ season: Season, _ city: City, _ first: (Int, Int), _ last: (Int, Int)) {
        let start = Self.date(2026, first.0, first.1, 0, 0), end = Self.date(2026, last.0, last.1, 23, 59)
        #expect(season.year(of: start, in: city) == 2026 && season.year(of: end, in: city) == 2026)
        #expect(season.year(of: start - 60, in: city) == nil && season.year(of: end + 60, in: city) == nil)
        #expect(season.label(year: 2026) == "2026")
    }

    @Test("Margazhi is one season over New Year, named by both years, and Pongal follows it")
    func margazhi() {
        #expect(Season.margazhi.year(of: Self.date(2026, 12, 16, 0), in: .chennai) == 2026)
        #expect(Season.margazhi.year(of: Self.date(2027, 1, 13, 23, 59), in: .chennai) == 2026)
        #expect(Season.margazhi.year(of: Self.date(2026, 12, 15, 23, 59), in: .chennai) == nil)
        #expect(Season.margazhi.year(of: Self.date(2027, 1, 14, 0), in: .chennai) == nil)
        #expect(Season.pongal.year(of: Self.date(2027, 1, 14, 0), in: .chennai) == 2027)
        #expect(Season.margazhi.label(year: 2026) == "2026–27" && Season.margazhi.label(year: 2099) == "2099–00")
    }

    @Test("A city has only its own seasons")
    func cities() {
        for day in 1...28 {
            #expect(Season.margazhi.year(of: Self.date(2026, 12, day), in: .bengaluru) == nil && Season.rajyotsava.year(of: Self.date(2026, 11, day), in: .chennai) == nil)
            #expect(Season.pongal.year(of: Self.date(2026, 1, day), in: .bengaluru) == nil)
        }
    }

    private func visit(_ id: String, _ date: Date, at place: Place = Spots.kiosk, photo: Bool = true) -> Visit {
        Visit(id: .init(id), placeID: place.id, startedAt: date, origin: .photo, audience: .onlyMe, moment: photo ? Spots.photo(id, at: date) : nil, createdAt: date)
    }

    private let places = [Spots.kiosk, Spots.garage]

    @Test("The first photographed visit earns it, once a season, a city and a year, also long after")
    func first() {
        let stamps = SeasonStamp.stamps(from: [
            visit("late", Self.date(2025, 11, 20)), visit("bare", Self.date(2025, 10, 2), photo: false), visit("first", Self.date(2025, 10, 9)),
            visit("next", Self.date(2026, 10, 1)), visit("south", Self.date(2025, 7, 1), at: Spots.garage), visit("both", Self.date(2025, 12, 20)),
            visit("same", Self.date(2026, 1, 2)), visit("nothing", Self.date(2026, 2, 10)),
        ], places: places)
        #expect(stamps.map(\.id) == ["monsoon.bengaluru.2025", "monsoon.chennai.2025", "margazhi.chennai.2025", "monsoon.chennai.2026"])
        #expect(stamps.map(\.visitID.rawValue) == ["south", "first", "both", "next"])
        #expect(stamps[2].whereAndWhen == "Chennai 2025–26")
    }

    @Test("A deleted visit takes its stamp along, or leaves it to the next one; no place, no stamp")
    func deleted() {
        var first = visit("first", Self.date(2026, 4, 2))
        let second = visit("second", Self.date(2026, 5, 2))
        first.deletedAt = Fixture.now
        #expect(SeasonStamp.stamps(from: [first, second], places: places).map(\.visitID) == [second.id])
        #expect(SeasonStamp.stamps(from: [first], places: places).isEmpty && SeasonStamp.stamps(from: [second], places: []).isEmpty)
    }

    @Test("The sample holds some, whatever the day")
    func sample() async throws {
        let ledger = try LedgerVault.inMemory(now: Fixture.now).demo
        let journal = try await JournalVault.inMemory(now: Fixture.now).loadDemo(alongside: ledger, now: Fixture.now, calendar: Fixture.calendar)
        let stamps = SeasonStamp.stamps(from: try await journal.visits(), places: try await journal.places())
        #expect(stamps.count >= 3 && Set(stamps.map(\.season)).isSuperset(of: [.monsoon, .mango]))
    }
}
