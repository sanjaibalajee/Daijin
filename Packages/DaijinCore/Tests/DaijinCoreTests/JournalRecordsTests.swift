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
