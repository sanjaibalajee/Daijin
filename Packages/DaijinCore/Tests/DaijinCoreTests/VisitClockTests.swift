import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("The clock where a visit was (made-up places only)")
struct VisitClockTests {
    private let calendar = Fixture.calendar
    private static let singapore = 8 * 3_600
    /// Half past midnight on 1 December in Singapore, ten in the evening on 30 November in India.
    private let supper = Fixture.date(30, 22, month: 11)
    private let hawker = Place(
        id: .init("hawker"), name: "Laksa Corner", coordinate: Coordinate(latitude: 1.304, longitude: 103.832), category: .restaurant,
        origin: .manual, createdAt: Fixture.date(1)
    )

    private func visit(_ id: String, _ date: Date, offset: Int? = nil, at place: Place = Spots.kiosk) -> Visit {
        Visit(id: .init(id), placeID: place.id, startedAt: date, origin: .photo, audience: .friends, moment: Spots.photo(id, at: date), createdAt: date, utcOffset: offset)
    }

    @Test("Its day and hour are the ones there, and without an offset the calendar's own")
    func ownClock() {
        let away = visit("away", supper, offset: Self.singapore), home = visit("home", supper)
        let days = [away, home].map { $0.localDay(in: calendar) }
        #expect(days.map(\.month) == [12, 11] && days.map(\.day) == [1, 30])
        #expect(away.localStart(in: calendar) == Fixture.date(1, 0, 30) && home.localStart(in: calendar) == supper)
        #expect(away.calendar(calendar).component(.hour, from: supper) == 0 && away.timeZone?.secondsFromGMT() == Self.singapore)
        #expect(home.timeZone == nil && home.calendar(calendar) == calendar)
    }

    @Test("An offset no clock has, from a damaged backup, counts as none", arguments: [Int.min, Int.max, 19 * 3_600])
    func impossibleOffset(_ offset: Int) {
        let odd = visit("odd", supper, offset: offset)
        #expect(odd.timeZone == nil && odd.localStart(in: calendar) == supper)
    }

    @Test("The offset is kept, taken from the iPhone only where it was told to, and an older journal has none")
    func kept() async throws {
        let store = try await JournalStore.fixture()
        let plain = try await store.addVisit(at: Spots.kiosk.id, startedAt: supper, origin: .photo, now: Fixture.now)
        #expect(plain.utcOffset == nil)
        store.currentZone = { TimeZone(secondsFromGMT: Self.singapore)! }
        let away = try await store.addVisit(at: Spots.kiosk.id, startedAt: supper, origin: .photo, now: Fixture.now)
        let told = try await store.addVisit(at: Spots.kiosk.id, startedAt: supper, origin: .photo, utcOffset: 0, now: Fixture.now)
        #expect(try await store.visit(away.id)?.utcOffset == Self.singapore)
        #expect(try await store.visit(told.id)?.utcOffset == 0)
    }

    @Test("Months, weeks and recaps count a visit on the day it was there")
    func grouping() async throws {
        let store = try await JournalStore.fixture()
        try await store.upsertPlace(hawker)
        try await store.addVisit(id: .init("supper"), at: hawker.id, startedAt: supper, origin: .photo, utcOffset: Self.singapore, now: Fixture.now)
        let november = Fixture.date(10, month: 11), december = Fixture.date(10)
        #expect(try await store.journal(monthContaining: november, calendar: calendar).isEmpty)
        let days = try await store.journal(monthContaining: december, calendar: calendar)
        #expect(days.map(\.date) == [Fixture.date(1, 0)] && days.first?.rows.map(\.id.rawValue) == ["supper"])
        #expect(try await store.recap(monthContaining: november, calendar: calendar).visitCount == 0)
        let recap = try await store.recap(monthContaining: december, calendar: calendar)
        #expect(recap.visitCount == 1 && recap.newPlaceCount == 1)
        #expect(try await store.weekSummary(containing: Fixture.date(1), calendar: calendar).visitIDs.map(\.rawValue) == ["supper"])
        #expect(try await store.records().months(calendar: calendar).map(\.start) == [Fixture.date(1, 0)])
        let year = try await store.yearRecap(containing: december, catalogue: .empty, calendar: calendar)
        #expect(year.months[11] == 1 && year.months[10] == 0)
    }

    @Test("Two meals on one evening away are one day of the trip")
    func trips() async throws {
        let store = try await JournalStore.fixture()
        try await store.upsertPlace(hawker)
        for day in 1...4 { try await store.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(day, month: 11), origin: .photo, now: Fixture.now) }
        // Half past midnight and noon of the same day there, two days by India's clock.
        for (id, date) in [("late", supper), ("noon", Fixture.date(1, 9, 30))] {
            try await store.addVisit(id: .init(id), at: hawker.id, startedAt: date, origin: .photo, utcOffset: Self.singapore, now: Fixture.now)
        }
        let singapore = Town(name: "Singapore", country: "SG", centre: Coordinate(latitude: 1.352, longitude: 103.82), reach: 30_000)
        let travels = try await store.travels(atlas: TownAtlas(towns: [City.chennai.town, singapore]), calendar: calendar)
        let trip = try #require(travels.trips.first)
        #expect(travels.trips.count == 1 && trip.name == "Singapore" && trip.dayCount == 1 && trip.days.map(\.date) == [Fixture.date(1, 0)])
        #expect(trip.start == Fixture.date(1, 0, 30))
        let december = try #require(calendar.dateInterval(of: .month, for: Fixture.now)), november = try #require(calendar.dateInterval(of: .month, for: supper))
        #expect(travels.trips(beginningIn: december).count == 1 && travels.trips(during: november).isEmpty)
    }

    // MARK: - When the user said who sees it

    @Test("Only the user's own choice has a date")
    func choice() async throws {
        let store = try await JournalStore.fixture()
        let follows = try await store.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(15), origin: .photo, moment: Spots.photo(), now: Fixture.now)
        #expect(follows.audienceChosenAt == nil)
        let told = try await store.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(15), origin: .photo, audience: .onlyMe, now: Fixture.now)
        #expect(told.audienceChosenAt == Fixture.now)
        try await store.setNote("Chai", for: told.id, now: Fixture.now + 60)
        #expect(try await store.visit(told.id)?.audienceChosenAt == Fixture.now)
        try await store.setAudience(.closeFriends, for: follows.id, now: Fixture.now + 120)
        #expect(try await store.visit(follows.id)?.audienceChosenAt == Fixture.now + 120)
    }

    @Test("An older journal's choices are dated by their last change")
    func migration() throws {
        let queue = try DatabaseQueue()
        try JournalSchema.migrator.migrate(queue, upTo: "visits.by.hand")
        try queue.write { db in
            for (id, isChosen) in [("a", true), ("b", false)] {
                try db.execute(sql: """
                    INSERT INTO visit (id, startedAt, note, origin, audience, audienceChosen, createdAt, updatedAt)
                    VALUES (?, '2026-01-02 10:00:00.000', '', 'photo', 'onlyMe', ?, '2026-01-02 10:00:00.000', '2026-01-03 10:00:00.000')
                    """, arguments: [id, isChosen])
            }
        }
        try JournalSchema.migrator.migrate(queue)
        let visits = try queue.read { db in try Visit.order(Column("id")).fetchAll(db) }
        #expect(visits.map(\.audienceChosenAt) == [visits[0].updatedAt, nil])
        #expect(visits.allSatisfy { $0.utcOffset == nil })
    }
}
