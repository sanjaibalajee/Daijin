import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("A place that shut stays remembered (made-up places only)")
struct ClosedPlaceTests {
    private let calendar = Fixture.calendar
    private let shutOn = Fixture.date(20)

    private func seed(_ id: String, _ name: String, north: Double) -> SeedPlace {
        SeedPlace(id: id, name: name, category: .cafe, coordinate: Spots.mylapore.moved(north: north), neighbourhood: "Mylapore", city: .chennai, score: 50)
    }

    @Test("Closing keeps the visits, and opening again leaves no trace")
    func closing() async throws {
        let store = try await JournalStore.fixture()
        for day in [3, 9] { try await store.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(day), origin: .photo, now: Fixture.date(day)) }
        let closed = try await store.closePlace(Spots.kiosk, now: shutOn)
        #expect(closed.closedAt == shutOn && closed.isClosed)
        // Said twice, the first time stands.
        #expect(try await store.closePlace(Spots.kiosk, now: Fixture.date(25)).closedAt == shutOn)
        #expect(try await store.closedPlaces() == [closed])
        #expect(try await store.placePage(Spots.kiosk.id)?.visits.count == 2)

        // Renaming it, or finding it again in a list that doesn't know, doesn't open it.
        var renamed = Spots.kiosk
        renamed.name = "Kiosk"
        #expect(try await store.changePlace(renamed).closedAt == shutOn)
        #expect(try await store.upsertPlace(Spots.kiosk).closedAt == shutOn)

        try await store.reopenPlace(Spots.kiosk.id)
        #expect(try await store.place(Spots.kiosk.id) == Spots.kiosk)
        #expect(try await store.closedPlaces().isEmpty)
        await #expect(throws: JournalError.placeNotFound) { try await store.reopenPlace(.init("nowhere")) }
    }

    @Test("What its pin stands for: been to or not, a closed place is a closed one")
    func pins() async throws {
        let store = try await JournalStore.fixture()
        try await store.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(3), origin: .photo, moment: Spots.photo())
        try await store.savePlace(Spots.tiffin.id, now: Fixture.date(4))
        #expect(try await store.mapPins().map(\.standing) == [.visited, .saved])
        #expect(try await store.closedPins().isEmpty)

        for place in [Spots.kiosk, Spots.tiffin] { try await store.closePlace(place, now: shutOn) }
        // Been to, it keeps its place among the user's own.
        let own = try await store.mapPins()
        #expect(own.map(\.id) == [Spots.kiosk.id] && own[0].standing == .closed && own[0].visitCount == 1)
        #expect(try await store.closedPins().map(\.id) == [Spots.tiffin.id])
        #expect(try await store.closedPins().map(\.standing) == [.closed])
    }

    @Test("It is nowhere to go, and is on the list again once it is open")
    func wanted() async throws {
        let store = try await JournalStore.fixture()
        try await store.savePlace(Spots.kiosk.id, now: Fixture.date(4))
        try await store.closePlace(Spots.kiosk, now: shutOn)
        #expect(try await store.savedPlaces().isEmpty)
        #expect(try await store.wantedPlaces().isEmpty)
        #expect(try await store.placePage(Spots.kiosk.id)?.isSaved == false)
        try await store.reopenPlace(Spots.kiosk.id)
        #expect(try await store.savedPlaces().map(\.id) == [Spots.kiosk.id])
        #expect(try await store.wantedPlaces().map(\.savedAt) == [Fixture.date(4)])
    }

    @Test("A starter place the user never went to can be closed, and leaves what is left to try")
    func starter() async throws {
        let store = try JournalStore.inMemory(now: Fixture.now)
        let shut = seed("m1", "Temple Tank Tiffin", north: 300), open = seed("m2", "Mada Street Coffee", north: 600)
        let catalogue = SeedCatalogue(places: [shut, open])
        try await store.closePlace(shut.place(now: Fixture.now), now: shutOn)
        let area = try #require(try await store.neighbourhoods(of: .chennai, catalogue: catalogue).first)
        #expect(area.left.map(\.id) == [open.placeID] && area.knownCount == 1)

        // Been to, it still counts as seen.
        try await store.addVisit(at: shut.placeID, startedAt: Fixture.date(3), origin: .photo)
        let seen = try #require(try await store.neighbourhoods(of: .chennai, catalogue: catalogue).first)
        #expect(seen.visited.map(\.id) == [shut.placeID] && seen.left.map(\.id) == [open.placeID])
    }

    @Test("The round picks something else, also when today's place shuts")
    func round() {
        let all = (0..<12).map { PickCandidate(Place.ID("s\($0)"), .starter) }
        var plan = PickPlan()
        plan.extend(from: all, now: Fixture.now, calendar: calendar)
        let shut = Set(plan.days.prefix(3).map(\.place))
        plan.extend(from: all, closed: shut, now: Fixture.now, calendar: calendar)
        #expect(plan.days.count == PickPlan.length && shut.isDisjoint(with: plan.days.map(\.place)))
        #expect(plan.pick(on: Fixture.now, calendar: calendar) != nil)
    }

    @Test("It is no idea for a plan, not even where a friend wants to go")
    func plans() {
        let asha = SocialProfile(id: .init("a"), handle: "asha", displayName: "Asha")
        var shut = Spots.kiosk
        let told = [ToldPlace(spot: TogetherPlace(Spots.kiosk), friend: asha, isWant: true, at: Fixture.now)]
        #expect(PlanIdeas.best(for: [asha.id], told: told, own: [OwnPlace(place: shut)]).count == 1)
        shut.closedAt = shutOn
        #expect(PlanIdeas.best(for: [asha.id], told: told, own: [OwnPlace(place: shut)]).isEmpty)
        #expect(PlanIdeas.best(for: [asha.id], told: [], own: [OwnPlace(place: shut, visitCount: 9)]).isEmpty)
    }

    @Test("Its header says how often and in which years")
    func header() async throws {
        let store = try await JournalStore.fixture()
        func facts() async throws -> [String]? { try await store.placePage(Spots.kiosk.id)?.closedFacts(calendar: calendar) }
        #expect(try await facts() == [])
        try await store.closePlace(Spots.kiosk, now: shutOn)
        #expect(try await facts() == ["Closed"])
        let last = Fixture.date(3), first = try #require(calendar.date(byAdding: .year, value: -2, to: last))
        try await store.addVisit(at: Spots.kiosk.id, startedAt: last, origin: .photo)
        let year = calendar.component(.year, from: last)
        #expect(try await facts() == ["Closed", "1 visit", "\(year)"])
        try await store.addVisit(at: Spots.kiosk.id, startedAt: first, origin: .photo)
        #expect(try await facts() == ["Closed", "2 visits", "\(year - 2)–\(year)"])
    }

    @Test("The export says so and reads back, an older export has nothing to say, and erasing leaves nothing")
    func carried() async throws {
        let store = try await JournalStore.fixture()
        try await store.savePlace(Spots.kiosk.id, now: Fixture.date(4))
        try await store.closePlace(Spots.kiosk, now: shutOn)
        let export = try await store.export(now: Fixture.now)
        #expect(export.places.first { $0.id == Spots.kiosk.id }?.closedAt == shutOn)
        #expect(export.wantToGo.map(\.placeID) == [Spots.kiosk.id])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(JournalExport.self, from: export.jsonData()) == export)
        // An open place is written as it was before there was such a thing.
        #expect(try !AmountWords.keys(of: Spots.kiosk).contains("closedAt"))
        #expect(try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(Spots.kiosk)) == Spots.kiosk)
        try await store.eraseAllRecords()
        #expect(try await store.contents().isEmpty)
    }

    @Test("A journal from before this keeps its places, all of them open")
    func migration() throws {
        let queue = try DatabaseQueue()
        try JournalSchema.migrator.migrate(queue, upTo: "v2.pairing")
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO place (id, name, latitude, longitude, category, city, origin, createdAt)
                VALUES ('old', 'Old Kiosk', 13.03, 80.26, 'cafe', 'chennai', 'manual', '2026-01-02 10:00:00.000')
                """)
        }
        try JournalSchema.migrator.migrate(queue)
        let place = try #require(try queue.read { db in try Place.fetchOne(db) })
        #expect(place.name == "Old Kiosk" && !place.isClosed)
    }
}
