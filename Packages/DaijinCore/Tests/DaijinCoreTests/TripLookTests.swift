import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("A trip's name, its cover and its story (made-up places only)")
struct TripLookTests {
    private static let goa = Town(name: "Goa", country: "IN", centre: Coordinate(latitude: 15.4, longitude: 74.0), reach: 52_000)
    private static let hut = Place(
        id: .init("hut"), name: "Palm Hut", coordinate: Coordinate(latitude: 15.5, longitude: 73.8), category: .restaurant,
        origin: .manual, createdAt: Fixture.date(1)
    )
    private static let fort = Place(
        id: .init("fort"), name: "Fort Café", coordinate: Coordinate(latitude: 15.49, longitude: 73.77), category: .cafe,
        origin: .manual, createdAt: Fixture.date(1)
    )
    private let atlas = TownAtlas(towns: City.allCases.map(\.town) + [Self.goa])
    private let calendar = Fixture.calendar

    /// Three days in Goa between days at home. The visit on the 6th has no photo.
    private func journal() async throws -> JournalStore {
        let store = try await JournalStore.fixture()
        for place in [Self.hut, Self.fort] { try await store.upsertPlace(place) }
        for day in [1, 2, 3, 9] { try await add(store, "home-\(day)", at: Spots.kiosk, day, photo: false) }
        try await add(store, "goa-5", at: Self.hut, 5, note: "Prawn curry", with: ["Divya", "Karthik"])
        try await add(store, "goa-6", at: Self.fort, 6, photo: false, with: ["Divya"])
        try await add(store, "goa-7", at: Self.hut, 7, note: "Poi, ₹80", audience: .friends)
        return store
    }

    private func add(
        _ store: JournalStore, _ id: String, at place: Place, _ day: Int, note: String = "", photo: Bool = true, audience: Visit.Audience = .onlyMe,
        with: [String] = []
    ) async throws {
        try await store.addVisit(
            id: .init(id), at: place.id, startedAt: Fixture.date(day, 13), note: note, origin: .photo, audience: audience,
            moment: photo ? Spots.photo(id, at: Fixture.date(day, 13)) : nil, now: Fixture.now
        )
        if !with.isEmpty { try await store.setCompanions(with, at: .init(id), now: Fixture.now) }
    }

    private func trip(_ store: JournalStore) async throws -> Trip {
        try #require(try await store.travels(atlas: atlas, homes: [City.chennai.town], calendar: calendar).trips.first)
    }

    private func look(_ store: JournalStore) async throws -> TripLook {
        let trip = try await trip(store)
        return try await store.tripLooks(for: [trip])[trip.id] ?? .none
    }

    // MARK: - Name and cover

    @Test("A trip takes the name it is given, and nothing or its own name takes it away again", arguments: ["", "  ", "Goa"])
    func naming(cleared: String) async throws {
        let store = try await journal(), trip = try await trip(store)
        #expect(trip.name == "Goa" && trip.id == "goa-5")
        #expect(try await look(store) == .none)
        try await store.nameTrip(trip, "  The  long\nweekend ", now: Fixture.now)
        #expect(try await look(store).name == "The long weekend")
        try await store.nameTrip(trip, String(repeating: "a", count: 90), now: Fixture.now)
        #expect(try await look(store).name?.count == TripLook.longestName)
        try await store.nameTrip(trip, cleared, now: Fixture.now)
        #expect(try await look(store) == .none)
        // Nothing is left behind.
        #expect(try await store.contents().looks.isEmpty)
    }

    @Test("The name stays when an earlier visit is added, and when the first one is deleted")
    func moves() async throws {
        let store = try await journal()
        try await store.nameTrip(trip(store), "Long weekend", now: Fixture.now)
        try await add(store, "goa-4", at: Self.fort, 4)
        #expect(try await trip(store).id == "goa-4")
        #expect(try await look(store).name == "Long weekend")

        // The cover goes to the same row, which now hangs on the new first visit.
        try await store.setTripCover(.init("goa-7"), for: trip(store), now: Fixture.now)
        let looks = try await store.contents().looks
        #expect(looks.map(\.tripID) == [.init("goa-4")] && looks.first?.name == "Long weekend")

        _ = try await store.deleteVisit(.init("goa-4"), now: Fixture.now)
        #expect(try await trip(store).id == "goa-5")
        #expect(try await look(store) == TripLook(name: "Long weekend", cover: .init("goa-7"), isSeen: false))
    }

    @Test("Another trip keeps out of it, and a trip that is gone can't be named")
    func others() async throws {
        let store = try await journal(), first = try await trip(store)
        try await store.nameTrip(first, "Long weekend", now: Fixture.now)
        for day in [11, 12] { try await add(store, "goa-\(day)", at: Self.hut, day) }
        #expect(try await trip(store).id == "goa-11")
        #expect(try await look(store) == .none)
        _ = try await store.deleteVisit(.init("goa-5"), now: Fixture.now)
        await #expect(throws: JournalError.visitNotFound) { try await store.nameTrip(first, "Gone", now: Fixture.now) }
        #expect(try await look(store) == .none)
    }

    // MARK: - Home again

    @Test("A trip is offered once it is over, for two weeks, until it was looked at")
    func justBack() async throws {
        let store = try await journal()
        let travels = try await store.travels(atlas: atlas, homes: [City.chennai.town], calendar: calendar)
        #expect(travels.justBack(on: Fixture.date(9, 20))?.id == "goa-5")
        #expect(travels.justBack(on: Fixture.date(28, 20)) == nil)
        // Before it was over.
        #expect(travels.justBack(on: Fixture.date(6)) == nil)
        try await store.sawTrip(trip(store), now: Fixture.now)
        #expect(try await look(store).isSeen)

        // Still there, and then not heard of for longer than a trip pauses.
        _ = try await store.deleteVisit(.init("home-9"), now: Fixture.now)
        let away = try await store.travels(atlas: atlas, homes: [City.chennai.town], calendar: calendar)
        #expect(away.trips.first?.isOngoing == true && away.justBack(on: Fixture.date(8)) == nil)
        #expect(away.justBack(on: Fixture.date(14))?.id == "goa-5")
    }

    @Test("A month and a year find their trips and towns")
    func periods() async throws {
        let travels = try await journal().travels(atlas: atlas, homes: [City.chennai.town], calendar: calendar)
        let month = try #require(calendar.dateInterval(of: .month, for: Fixture.date(5)))
        let next = DateInterval(start: month.end, duration: 86_400 * 30)
        #expect(travels.trips(during: month).count == 1 && travels.trips(beginningIn: month).count == 1)
        #expect(travels.away(during: month).map(\.name) == ["Goa"] && travels.trips(to: Self.goa.id).count == 1)
        #expect(travels.trips(during: next).isEmpty && travels.away(during: next).isEmpty)
    }

    // MARK: - The story

    @Test("A story has its days in order, who was there most, and the chosen cover")
    func story() async throws {
        let store = try await journal(), trip = try await trip(store)
        var story = try #require(try await store.stories(of: [trip]).first)
        #expect(story.days.map(\.number) == [1, 2, 3] && story.visitIDs.map(\.rawValue) == ["goa-5", "goa-6", "goa-7"])
        #expect(story.company == ["Divya", "Karthik"] && story.entries[0].with == ["Divya", "Karthik"])
        // The first one friends may see, until the user picks.
        #expect(story.cover?.id == .init("goa-7") && story.photos.count == 2)
        #expect(story.highlights(3).map(\.id.rawValue) == ["goa-7", "goa-5"])
        #expect(story.highlights(3, onlyShared: true).map(\.id.rawValue) == ["goa-7"])
        try await store.setTripCover(.init("goa-5"), for: trip, now: Fixture.now)
        try await store.nameTrip(trip, "Long weekend", now: Fixture.now)
        story = try #require(try await store.stories(of: [trip]).first)
        #expect(story.cover?.id == .init("goa-5") && story.name == "Long weekend")
        // A cover that was deleted gives way.
        _ = try await store.deleteVisit(.init("goa-7"), now: Fixture.now)
        try await store.setTripCover(.init("goa-7"), for: self.trip(store), now: Fixture.now)
        #expect(try await store.stories(of: [self.trip(store)]).first?.cover?.id == .init("goa-5"))
        #expect(try await store.rows(of: [.init("goa-6"), .init("goa-7"), .init("goa-5")]).map(\.id.rawValue) == ["goa-6", "goa-5"])
    }

    @Test("A picture to share has no amount, no place and no day, and names only those it is given")
    func picture() async throws {
        let store = try await journal(), trip = try await trip(store)
        try await store.nameTrip(trip, "Beach, ₹12,000", now: Fixture.now)
        let story = try #require(try await store.stories(of: [trip]).first)
        let english = Locale(identifier: "en_IN")
        let alone = TripPicture(story, calendar: calendar, locale: english)
        #expect(alone.title == "Beach" && alone.with == nil && alone.counts == ["3 days", "2 places"])
        #expect(alone.month == Fixture.date(5).formatted(Date.FormatStyle(locale: english, calendar: calendar, timeZone: calendar.timeZone).month(.wide).year()))
        let together = TripPicture(story, with: story.company, calendar: calendar, locale: english)
        #expect(together.with == "With Divya and Karthik")
        #expect(try AmountWords.keys(of: together) == ["title", "month", "counts", "with"])
        #expect(!together.words.joined().contains { "₹".contains($0) } && !together.words.contains { $0.contains("Palm Hut") })
        // Nothing but a price: its towns.
        try await store.nameTrip(trip, "₹12,000", now: Fixture.now)
        let priced = try #require(try await store.stories(of: [trip]).first)
        #expect(TripPicture(priced, calendar: calendar).title == "Goa")
        let two = TripPicture(of: "Amma", visits: 9, places: 1, since: story.trip.start, calendar: calendar, locale: english)
        #expect(two.title == "Amma and me" && two.counts == ["9 visits", "1 place"] && two.with == nil)
        #expect(two.month.hasPrefix("Since ") && !two.month.contains(","))
    }

    // MARK: - The file

    @Test("A name and a cover are in the copy, that it was seen isn't, and erasing takes both")
    func carried() async throws {
        let store = try await journal(), trip = try await trip(store)
        try await store.sawTrip(trip, now: Fixture.now)
        #expect(try await store.export(now: Fixture.now).trips.isEmpty)
        try await store.nameTrip(trip, "Long weekend", now: Fixture.now)
        try await store.setTripCover(.init("goa-7"), for: trip, now: Fixture.now)
        let export = try await store.export(now: Fixture.now)
        #expect(export.trips == [.init(firstVisitID: .init("goa-5"), startedAt: Fixture.date(5, 13), name: "Long weekend", coverVisitID: .init("goa-7"))])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(JournalExport.self, from: export.jsonData()) == export)
        #expect(AmountWords.found(in: try AmountWords.keys(of: export)).isEmpty)
        try await store.eraseAllRecords()
        #expect(try await store.contents().isEmpty)
    }

    @Test("A journal from before this keeps its visits and has no trip named")
    func migration() throws {
        let queue = try DatabaseQueue()
        try JournalSchema.migrator.migrate(queue, upTo: "v3.companions")
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO place (id, name, latitude, longitude, category, city, origin, createdAt)
                VALUES ('old', 'Old Kiosk', 13.03, 80.26, 'cafe', 'chennai', 'manual', '2026-01-02 10:00:00.000')
                """)
        }
        try JournalSchema.migrator.migrate(queue)
        #expect(try queue.read { db in try Place.fetchCount(db) } == 1)
        #expect(try queue.read { db in try TripLookRow.fetchCount(db) } == 0)
    }

    // MARK: - Home towns

    @Test("A town is found by the start of its name or of a word in it, the user's country first")
    func search() {
        let atlas = TownAtlas(table: Data("""
        Chennai\tIN\t13.088\t80.278\t35
        Goa\tIN\t15.400\t74.000\t52
        Goodyear\tUS\t33.435\t-112.358\t15
        New Delhi\tIN\t28.614\t77.209\t30
        Delhi\tUS\t42.278\t-74.916\t10
        Málaga\tES\t36.721\t-4.421\t15
        """.utf8))
        #expect(atlas.towns(matching: "go", country: "IN").map(\.name) == ["Goa", "Goodyear"])
        #expect(atlas.towns(matching: " Delhi ", country: "IN").map(\.name) == ["Delhi", "New Delhi"])
        #expect(atlas.towns(matching: "mala").map(\.name) == ["Málaga"])
        #expect(atlas.towns(matching: "  ").isEmpty && atlas.towns(matching: "zz").isEmpty)
        #expect(atlas.towns(matching: "g", limit: 1).count == 1)
        // One country only, as at the first start: all of it by name before anything is typed.
        #expect(atlas.towns(in: "IN").map(\.name) == ["Chennai", "Goa", "New Delhi"])
        #expect(atlas.towns(in: "IN", matching: "delhi").map(\.name) == ["New Delhi"])
        #expect(atlas.towns(in: "IN", matching: "goodyear").isEmpty)
    }
}
