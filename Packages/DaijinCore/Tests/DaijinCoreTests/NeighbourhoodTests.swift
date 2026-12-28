import Foundation
import Testing
@testable import DaijinCore

@Suite("The areas of a city (made-up places only)")
struct NeighbourhoodTests {
    private static let north = Coordinate(latitude: 13.0600, longitude: 80.2400)

    private func seed(_ id: String, _ name: String, _ area: String?, at coordinate: Coordinate, city: City = .chennai, score: Double = 0) -> SeedPlace {
        SeedPlace(id: id, name: name, category: .cafe, coordinate: coordinate, neighbourhood: area, city: city, score: score)
    }

    /// Two known places in Mylapore, two in Nungambakkam, one in the other city.
    private var catalogue: SeedCatalogue {
        SeedCatalogue(places: [
            seed("m1", "Temple Tank Tiffin", "Mylapore", at: Spots.mylapore.moved(north: 300), score: 2),
            seed("m2", "Mada Street Coffee", "Mylapore", at: Spots.mylapore.moved(north: 500), score: 9),
            seed("n1", "Lake View Bakes", "Nungambakkam", at: Self.north),
            seed("n2", "Haddows Diner", "Nungambakkam", at: Self.north.moved(east: 200)),
            seed("b1", "Hundred Feet Brunch", "Indiranagar", at: Spots.garage.coordinate.moved(north: 400), city: .bengaluru),
        ])
    }

    private func place(_ id: String, _ name: String, _ area: String? = nil, at coordinate: Coordinate, origin: Place.Origin = .manual) -> Place {
        Place(id: .init(id), name: name, coordinate: coordinate, neighbourhood: area, category: .cafe, origin: origin, createdAt: Fixture.date(1))
    }

    private func visit(_ id: String, _ place: Place?, _ day: Int, photo: Bool = false, isDeleted: Bool = false) -> Visit {
        var visit = Visit(
            id: .init(id), placeID: place?.id, startedAt: Fixture.date(day), origin: .photo, audience: .friends,
            moment: photo ? Spots.photo(id, at: Fixture.date(day)) : nil, createdAt: Fixture.date(day)
        )
        if isDeleted { visit.deletedAt = Fixture.now }
        return visit
    }

    private func areas(_ places: [Place], _ visits: [Visit], saved: Set<Place.ID> = [], city: City = .chennai) -> [Neighbourhood] {
        Neighbourhood.areas(of: city, places: places, visits: visits, saved: saved, catalogue: catalogue)
    }

    @Test("Before the first visit every area is there with nothing in it, the one with most places first")
    func untouched() {
        let found = areas([], [])
        #expect(found.map(\.name) == ["Mylapore", "Nungambakkam"])
        #expect(found.allSatisfy { $0.visitedCount == 0 && $0.knownCount == 2 && $0.lastVisitAt == nil && $0.moment == nil })
        // The best known is the first to try.
        #expect(found[0].left.map(\.place.name) == ["Mada Street Coffee", "Temple Tank Tiffin"])
        #expect(areas([], [], city: .bengaluru).map(\.name) == ["Indiranagar"])
    }

    @Test("An area counts places and not visits, and has its last visit and newest photo")
    func counts() throws {
        let kiosk = Spots.kiosk
        let found = areas([kiosk], [visit("a", kiosk, 3, photo: true), visit("b", kiosk, 9), visit("c", kiosk, 12, isDeleted: true)])
        let mylapore = try #require(found.first)
        #expect(mylapore.name == "Mylapore")
        #expect(mylapore.visitedCount == 1 && mylapore.knownCount == 3 && mylapore.visitCount == 2)
        #expect(mylapore.lastVisitAt == Fixture.date(9))
        #expect(mylapore.moment?.fileName == "a.heic")
        #expect(mylapore.visited.map(\.id) == [kiosk.id] && mylapore.left.count == 2)
    }

    @Test("A starter place the user went to is counted once, and so is one they added under the same name next door")
    func noDoubles() throws {
        let starter = catalogue.places[0].place(now: Fixture.now)
        let twin = place("mine", "Temple Tank Tiffin", at: Spots.mylapore.moved(north: 340))
        #expect(areas([starter], [visit("a", starter, 3)]).first?.knownCount == 2)
        let added = try #require(areas([twin], [visit("a", twin, 3)]).first)
        #expect(added.knownCount == 2 && added.visitedCount == 1 && added.visited[0].id == twin.id)
        // The same name across town is another branch.
        let branch = place("far", "Temple Tank Tiffin", at: Self.north)
        #expect(areas([branch], [visit("a", branch, 3)]).reduce(0) { $0 + $1.knownCount } == 5)
    }

    @Test("A place without an area belongs to the nearest one within a kilometre, and further out to none")
    func nearest() throws {
        let near = place("near", "Corner stall", at: Self.north.moved(north: 900))
        let far = place("far", "Beach shack", at: Self.north.moved(north: 1_300))
        let found = areas([near, far], [visit("a", near, 3), visit("b", far, 8)])
        #expect(found.first { $0.name == "Nungambakkam" }?.visited.map(\.id) == [near.id])
        #expect(found.first { $0.name == nil }?.visited.map(\.id) == [far.id])
        // A place in no area stands after the areas that are as full.
        #expect(found.map(\.name) == ["Nungambakkam", nil, "Mylapore"])

        // The user's own places are known spots too.
        let named = place("named", "Shell Café", "Kasimedu", at: Self.north.moved(north: 1_500))
        #expect(AreaFinder(catalogue: catalogue, places: [named]).area(of: far) == "Kasimedu")
        // Outside both cities there is no area, whatever the place says.
        let away = place("away", "Hill café", "Ooty", at: Coordinate(latitude: 11.41, longitude: 76.70))
        #expect(AreaFinder(catalogue: catalogue).area(of: away) == nil)
    }

    @Test("Areas the user has been to come first, and a saved place leads what is left")
    func order() throws {
        let baker = catalogue.places[2].place(now: Fixture.now), saved = catalogue.places[0].place(now: Fixture.now)
        let found = areas([baker, saved], [visit("a", baker, 3)], saved: [saved.id])
        #expect(found.map(\.name) == ["Nungambakkam", "Mylapore"])
        #expect(found[1].left.map(\.isSaved) == [true, false])
        // Taken off the list and never visited, an added place is nobody's.
        let forgotten = place("old", "Old idea", "Mylapore", at: Spots.mylapore)
        #expect(areas([forgotten], [])[0].knownCount == 2)
    }

    @Test("The numbered pieces of an area are that area", arguments: [
        ("Jayanagar 4th Block", "Jayanagar"), ("Jayanagar 4T Block", "Jayanagar"), ("JP Nagar 2nd Phase", "JP Nagar"),
        ("HRBR Layout 1st Block", "HRBR Layout"), ("HSR Layout Sector 2", "HSR Layout"), ("T. Nagar", "T. Nagar"),
        ("Ambattur OT", "Ambattur OT"), ("Yelahanka New Town", "Yelahanka New Town"), ("  Adyar ", "Adyar"),
    ])
    func pieces(_ written: String, _ area: String) {
        #expect(AreaFinder.tidy(written) == area)
    }

    @Test("No name is no area")
    func blank() {
        #expect(AreaFinder.tidy(nil) == nil && AreaFinder.tidy("  ") == nil)
    }

    @Test("The first visit in an area says so once, and the next place there doesn't")
    func firstTime() {
        let kiosk = Spots.kiosk, tiffin = Spots.tiffin, brewery = Spots.brewery
        func first(_ id: String, _ visits: [Visit]) -> String? {
            Neighbourhood.firstTime(by: .init(id), among: visits, places: [kiosk, tiffin, brewery], catalogue: catalogue)
        }
        #expect(first("a", [visit("a", kiosk, 3)]) == "Mylapore")
        #expect(first("b", [visit("a", kiosk, 3), visit("b", tiffin, 4)]) == nil)
        #expect(first("b", [visit("a", kiosk, 3), visit("b", brewery, 4)]) == "Adyar")
        // A deleted visit was never there. One without a place says nothing either way.
        #expect(first("b", [visit("a", kiosk, 3, isDeleted: true), visit("b", tiffin, 4), visit("c", nil, 5)]) == "Mylapore")
        #expect(first("a", [visit("a", kiosk, 3, isDeleted: true)]) == nil)
        #expect(first("c", [visit("c", nil, 5)]) == nil)
        #expect(first("gone", []) == nil)
    }

    @Test("Two cities have an Ashok Nagar each, and one says nothing about the other")
    func sameNameElsewhere() {
        let here = place("here", "Pillar Café", "Ashok Nagar", at: Self.north)
        let there = place("there", "Brigade Bites", "Ashok Nagar", at: Spots.garage.coordinate)
        let visits = [visit("a", here, 3), visit("b", there, 4)]
        #expect(Neighbourhood.firstTime(by: .init("b"), among: visits, places: [here, there], catalogue: .empty) == "Ashok Nagar")
        #expect(areas([here, there], visits).first?.visited.map(\.id) == [here.id])
    }

    @Test("The journal answers the same from its file")
    func fromTheStore() async throws {
        let journal = try await JournalStore.fixture()
        let one = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(3), origin: .photo)
        #expect(try await journal.areaFirstSeen(by: one.id, catalogue: catalogue) == "Mylapore")
        try await journal.savePlace(Spots.brewery.id)
        let found = try await journal.neighbourhoods(of: .chennai, catalogue: catalogue)
        #expect(found.map(\.name) == ["Mylapore", "Nungambakkam", "Adyar"])
        #expect(found[2].left.first?.isSaved == true)
    }
}
