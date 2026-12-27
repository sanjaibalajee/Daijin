import Foundation
import Testing
@testable import DaijinCore

@Suite("What Spotlight and Siri may know")
struct FindableTests {
    private func journal() async throws -> JournalStore {
        let store = try await JournalStore.fixture()
        try await store.addVisit(id: .init("open"), at: Spots.kiosk.id, startedAt: Fixture.date(10), note: "Filter coffee, ₹40", origin: .photo, moment: Spots.photo("open"), with: ["Amma"], now: Fixture.now)
        try await store.addVisit(id: .init("mine"), at: Spots.kiosk.id, startedAt: Fixture.date(11), note: "Secret cake", origin: .photo, audience: .onlyMe, moment: Spots.photo("mine"), now: Fixture.now)
        // A brewery keeps to the user by itself, and nothing else happened there.
        try await store.addVisit(id: .init("beer"), at: Spots.brewery.id, startedAt: Fixture.date(12), note: "Stout", origin: .photo, moment: Spots.photo("beer"), now: Fixture.now)
        try await store.savePlace(Spots.brewery.id, now: Fixture.now)
        try await store.savePlace(Spots.garage.id, now: Fixture.now)
        return store
    }

    @Test("Visits and places that aren't “Only me”, without a price, a person or that photo")
    func cards() async throws {
        let cards = try await journal().findable()
        #expect(cards.visits.map(\.id.rawValue) == ["open"] && cards.visits[0].had == "Filter coffee" && cards.visits[0].area == "Mylapore")
        #expect(cards.places.map(\.id) == [Spots.kiosk.id, Spots.garage.id])
        #expect(cards.places[0].thumbName == "open.thumb.heic" && cards.places[0].dishes == ["Filter coffee"])
        #expect(cards.dishes.map(\.name) == ["Filter coffee"])
        let encoded = [try JSONEncoder().encode(cards.visits), try JSONEncoder().encode(cards.places)]
        for data in encoded {
            let text = String(decoding: data, as: UTF8.self)
            for secret in ["₹", "40", "Secret", "Stout", "Hop Yard", "Amma", "mine"] { #expect(!text.contains(secret), "\(secret)") }
        }
        // By their keys there is no room for money, for a friend or for company.
        #expect(try AmountWords.keys(of: cards.visits) == ["id", "place", "area", "had", "startedAt", "thumbName"])
        #expect(try AmountWords.keys(of: cards.places).isSubset(of: ["id", "name", "area", "dishes", "thumbName"]))
    }

    @Test("Only what changed is handed over, and “Only me”, deleting and erasing take it back")
    func changes() async throws {
        let store = try await journal()
        let first = try Findable.changes(to: try await store.findable(), since: .init())
        #expect(first.places.count == 2 && first.visits.count == 1 && first.gonePlaces.isEmpty)
        #expect(try Findable.changes(to: try await store.findable(), since: first.after).isEmpty)
        // Kept between launches as fingerprints, with no name in them.
        let kept = try JSONEncoder().encode(first.after)
        #expect(try JSONDecoder().decode(Findable.Fingerprints.self, from: kept) == first.after)
        #expect(!String(decoding: kept, as: UTF8.self).contains("Kaapi"))

        try await store.setNote("Chai", for: .init("open"), now: Fixture.now)
        let second = try Findable.changes(to: try await store.findable(), since: first.after)
        #expect(second.visits.map(\.had) == ["Chai"] && second.places.map(\.id) == [Spots.kiosk.id] && second.goneVisits.isEmpty)

        try await store.setAudience(.onlyMe, for: .init("open"), now: Fixture.now)
        let third = try Findable.changes(to: try await store.findable(), since: second.after)
        #expect(third.goneVisits.map(\.rawValue) == ["open"] && third.gonePlaces == [Spots.kiosk.id] && third.visits.isEmpty)

        try await store.setAudience(.friends, for: .init("open"), now: Fixture.now)
        _ = try await store.deleteVisit(.init("open"), now: Fixture.now)
        #expect(try Findable.changes(to: try await store.findable(), since: second.after).goneVisits.map(\.rawValue) == ["open"])
        try await store.eraseAllRecords()
        let last = try Findable.changes(to: try await store.findable(), since: second.after)
        #expect(last.after.isEmpty && last.gonePlaces.count == 2 && last.goneVisits.count == 1)
    }

    @Test("Cut short, everything that may be out there is handed over again or taken back")
    func interrupted() async throws {
        let store = try await journal()
        let first = try Findable.changes(to: try await store.findable(), since: .init())
        // Nothing says how far it came, so all of it goes once more.
        let again = try Findable.changes(to: try await store.findable(), since: first.during)
        #expect(again.places == first.places && again.visits == first.visits && again.after == first.after)
        // Erased in between: what may have got there is taken back.
        _ = try await store.deleteVisit(.init("open"), now: Fixture.now)
        let gone = try Findable.changes(to: try await store.findable(), since: first.during)
        #expect(gone.goneVisits.map(\.rawValue) == ["open"] && gone.gonePlaces == [Spots.kiosk.id])
        // And while that is under way, it still counts as there.
        let still = try Findable.changes(to: try await store.findable(), since: gone.during)
        #expect(still.goneVisits == gone.goneVisits && still.gonePlaces == gone.gonePlaces)
        // What didn't change isn't sent twice.
        #expect(try Findable.changes(to: try await store.findable(), since: first.after).during.isEmpty == false)
    }

    @Test("The sample is refused")
    func sample() async throws {
        let store = try await JournalStore.fixture(kind: .demo)
        await #expect(throws: JournalError.wrongJournalKind) { try await store.findable() }
    }
}
