import Foundation
import Testing
@testable import DaijinCore

@Suite("What the journal's pages are made of (made-up places only)")
struct JournalRecordsTests {
    private let calendar = Fixture.calendar

    private func visit(_ id: String, at place: Place? = Spots.kiosk, _ date: Date, note: String = "", audience: Visit.Audience = .friends, photo: Bool = true) -> Visit {
        Visit(
            id: .init(id), placeID: place?.id, startedAt: date, note: note, origin: .photo, audience: audience,
            moment: photo ? Spots.photo(id, at: date) : nil, createdAt: date
        )
    }

    @Test("The months are those with a visit or a payment to place, newest first")
    func months() {
        var gone = visit("gone", Fixture.date(3, month: 8))
        gone.deletedAt = Fixture.now
        let records = JournalRecords(visits: [visit("a", Fixture.date(3)), visit("b", Fixture.date(1)), visit("c", at: nil, Fixture.date(3, month: 6)), gone], places: [])
        let months = records.months(alongside: [Fixture.date(9, month: 10), Fixture.date(9)], calendar: calendar)
        #expect(months.map(\.start) == [Fixture.date(1, 0), Fixture.date(1, 0, month: 10), Fixture.date(1, 0, month: 6)])
        #expect(JournalRecords(visits: [], places: []).months(calendar: calendar).isEmpty)
    }

    @Test("Handed the same records, a page says what it says by itself")
    func handedOn() async throws {
        let store = try await JournalStore.fixture()
        for day in 1...3 {
            try await store.addVisit(id: .init("v\(day)"), at: Spots.kiosk.id, startedAt: Fixture.date(day), note: "Chai", origin: .photo, moment: Spots.photo("v\(day)"), now: Fixture.now)
        }
        let records = try await store.records()
        #expect(records.visits.map(\.id.rawValue) == ["v3", "v2", "v1"] && records.places.count == 4)
        let ids = records.visits.map(\.id)
        #expect(try await store.rows(of: ids, records: records) == store.rows(of: ids))
        #expect(try await store.travels(atlas: .empty, calendar: calendar, records: records) == store.travels(atlas: .empty, calendar: calendar))
        #expect(try await store.neighbourhoods(of: .chennai, catalogue: .empty, records: records) == store.neighbourhoods(of: .chennai, catalogue: .empty))
        #expect(
            try await store.yearRecap(containing: Fixture.now, catalogue: .empty, calendar: calendar, records: records)
                == store.yearRecap(containing: Fixture.now, catalogue: .empty, calendar: calendar)
        )
    }

    @Test("The page of stamps and its count are one list: places, seasons and towns")
    func heldStamps() async throws {
        let store = try await JournalStore.fixture()
        for day in 1...5 {
            try await store.addVisit(id: .init("v\(day)"), at: Spots.kiosk.id, startedAt: Fixture.date(day, month: 3), origin: .photo, now: Fixture.now)
        }
        func held() async throws -> [HeldStamp] {
            try await store.heldStamps(travels: try await store.travels(atlas: .empty, calendar: calendar), calendar: calendar)
        }
        let all = try await held()
        #expect(all.map(\.id) == ["place.kiosk", "town.IN/Chennai"])
        guard case .place(let kiosk) = all.first else { Issue.record("The kiosk's stamp comes first"); return }
        #expect(kiosk.visitCount == 5 && kiosk.isRegular && kiosk.newest == Fixture.date(5, month: 3))
        _ = try await store.deleteVisit(.init("v5"), now: Fixture.now)
        guard case .place(let left) = try await held().first(where: { $0.id == "place.kiosk" }) else { Issue.record("Still been there"); return }
        #expect(left.visitCount == 4 && !left.isRegular)
    }

    // MARK: - What others may see

    @Test("A picture to share leaves out what friends don't see until the user puts it back")
    func sharePhotos() {
        let visits = [
            visit("all", Fixture.date(3)), visit("mine", Fixture.date(4), audience: .onlyMe), visit("close", at: nil, Fixture.date(5), audience: .closeFriends),
            visit("bare", Fixture.date(6), photo: false),
        ]
        let year = YearRecap(year: calendar.dateInterval(of: .year, for: Fixture.now)!, visits: visits, places: [Spots.kiosk], calendar: calendar)
        #expect(year.photos.count == 3, "The user's own page has them all")
        #expect(year.sharePhotos.held.map(\.id.rawValue) == ["close", "mine"])
        #expect(year.sharePhotos.shared().map(\.id.rawValue) == ["all"])
        #expect(year.sharePhotos.shared(puttingBack: [.init("mine")]).map(\.id.rawValue) == ["mine", "all"])
        let rows = visits.map { JournalRow(visit: $0, place: $0.placeID == nil ? nil : Spots.kiosk) }
        #expect(rows.compactMap(\.sharePhoto).map(\.place) == ["Kaapi Kiosk", "Kaapi Kiosk", nil])
    }

    @Test("A guide knows a place by what friends may see of it")
    func guidePlaces() {
        var shut = Spots.garage
        shut.closedAt = Fixture.now
        let places = GuidePlace.all(visits: [
            visit("k1", Fixture.date(3), note: "Filter coffee"), visit("k2", Fixture.date(4), note: "Surprise cake", audience: .onlyMe),
            visit("b1", at: Spots.brewery, Fixture.date(5), note: "Stout", audience: .onlyMe), visit("g1", at: shut, Fixture.date(6)),
        ], places: [Spots.brewery, Spots.kiosk, Spots.tiffin, shut])
        #expect(places.map(\.id) == [Spots.kiosk.id, Spots.brewery.id])
        #expect(places[0].visitCount == 2 && !places[0].isPrivate && places[0].usual == ["Filter coffee"] && places[0].moment?.fileName == "k1.heic")
        #expect(places[1].isPrivate && places[1].usual.isEmpty && places[1].moment == nil)
    }

    @Test("A guide can be made of any town with three places, and of a part of it where that is known")
    func guideTowns() {
        let atlas = TownAtlas(towns: [
            City.chennai.town, Town(name: "Pune", country: "IN", centre: Coordinate(latitude: 18.520, longitude: 73.855), reach: 25_000),
            Town(name: "Goa", country: "IN", centre: Coordinate(latitude: 15.4, longitude: 74), reach: 52_000),
        ])
        func place(_ id: String, _ latitude: Double, _ longitude: Double, _ area: String? = nil) -> Place {
            Place(
                id: .init(id), name: id, coordinate: Coordinate(latitude: latitude, longitude: longitude), neighbourhood: area, category: .cafe,
                origin: .manual, createdAt: Fixture.date(1)
            )
        }
        let places = [
            place("p1", 18.536, 73.894, "Koregaon Park"), place("p2", 18.537, 73.895, "Koregaon Park"), place("p3", 18.538, 73.896, "Koregaon Park"),
            place("p4", 18.507, 73.807), place("g1", 15.5, 73.8), place("g2", 15.51, 73.81), Spots.kiosk, Spots.tiffin, Spots.brewery,
        ]
        let visits = places.enumerated().map { index, place in visit("v\(index)", at: place, Fixture.date(3 + index)) } + [
            visit("again", at: places[3], Fixture.date(14)),
        ]
        let towns = GuideTown.all(of: GuidePlace.all(visits: visits, places: places, atlas: atlas))
        #expect(towns.map(\.town.name) == ["Pune", "Chennai"], "Goa has two")
        #expect(towns.first?.places.map(\.id.rawValue) == ["p4", "p1", "p2", "p3"] && towns.first?.areas == ["Koregaon Park"])
        #expect(towns.last?.areas.isEmpty == true)
        #expect(Guide.title(areas: [nil, "Koregaon Park"], towns: towns[0].places.prefix(2).map(\.town)) == "My Pune")
        #expect(GuideTown.all(of: GuidePlace.all(visits: [], places: places, atlas: atlas)).isEmpty)
    }

    // MARK: - Want to go

    @Test("Going there ends a wish, a deleted visit gives it back, and it can be wished for again")
    func wishes() async throws {
        let store = try await JournalStore.fixture()
        // Been there before it was saved: that is a wish to go again.
        try await store.addVisit(id: .init("before"), at: Spots.kiosk.id, startedAt: Fixture.date(8), origin: .photo, now: Fixture.now)
        try await store.savePlace(Spots.kiosk.id, now: Fixture.date(10))
        #expect(try await store.savedPlaces().map(\.id) == [Spots.kiosk.id])

        try await store.addVisit(id: .init("went"), at: Spots.kiosk.id, startedAt: Fixture.date(12), origin: .photo, now: Fixture.now)
        #expect(try await store.savedPlaces().isEmpty)
        #expect(try await store.wantedPlaces().isEmpty)
        #expect(try await store.placePage(Spots.kiosk.id)?.isSaved == false)
        #expect(try await store.mapPins().map(\.isSaved) == [false])
        #expect(try await store.export(now: Fixture.now).wantToGo.isEmpty)

        let undo = try await store.deleteVisit(.init("went"), now: Fixture.now)
        #expect(try await store.wantedPlaces().map(\.savedAt) == [Fixture.date(10)])
        try await store.undo(undo, now: Fixture.now)
        try await store.savePlace(Spots.kiosk.id, now: Fixture.date(14))
        #expect(try await store.wantedPlaces().map(\.savedAt) == [Fixture.date(14)])
    }
}
