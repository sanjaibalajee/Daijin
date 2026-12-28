import Foundation
import Testing
@testable import DaijinCore

@Suite("Finding a place by what people type (made-up places only)")
struct PlaceSearchTests {
    private static let indiranagar = Coordinate(latitude: 12.9719, longitude: 77.6412)

    private static let catalogue = SeedCatalogue(places: [
        SeedPlace(
            id: "blr_1", name: "Anand Bhavan Sweets", altNames: ["A2B"], category: .restaurant, coordinate: indiranagar.moved(north: 900),
            neighbourhood: "Indiranagar", city: .bengaluru, score: 2
        ),
        SeedPlace(id: "blr_2", name: "Frosty Scoops", category: .dessert, coordinate: indiranagar.moved(north: 100), neighbourhood: "Indiranagar", city: .bengaluru, score: 1),
        SeedPlace(id: "blr_3", name: "Snow Cup", category: .dessert, coordinate: indiranagar.moved(north: 5_000), neighbourhood: "Hebbal", city: .bengaluru, score: 9),
        SeedPlace(id: "che_1", name: "Third Lane", category: .cafe, coordinate: Spots.mylapore, neighbourhood: "Mylapore", brand: "Lane Roasters", city: .chennai, score: 5),
        SeedPlace(id: "che_2", name: "Café Lane End", category: .cafe, coordinate: Spots.mylapore.moved(north: 300), neighbourhood: "Mylapore", city: .chennai, score: 1),
    ])

    private func ids(_ typed: String, near: Coordinate? = nil) -> [String] { Self.catalogue.search(typed, near: near).map(\.id) }

    @Test("By another name, a brand, a kind of place, a part of town and an older name of the city", arguments: [
        ("A2B", ["blr_1"]), ("a2b indiranagar", ["blr_1"]), ("roasters", ["che_1"]), ("ice cream", ["blr_3", "blr_2"]), ("Ice Cream Indiranagar", ["blr_2"]),
        ("Indiranagar", ["blr_1", "blr_2"]), ("bangalore dessert", ["blr_3", "blr_2"]), ("cafe lane", ["che_2", "che_1"]), ("scoop", ["blr_2"]),
        ("  ", []), ("nothing like it", []),
    ] as [(String, [String])])
    func found(typed: String, expected: [String]) { #expect(ids(typed) == expected) }

    @Test("The better match first, then the nearer one, then the better known")
    func order() {
        // Both are only in Indiranagar: from the middle of it the nearer one wins over the better known.
        #expect(ids("Indiranagar", near: Self.indiranagar) == ["blr_2", "blr_1"])
        #expect(ids("ice cream", near: Self.indiranagar) == ["blr_2", "blr_3"])
        // A name that begins with it comes before a nearer one that only has the word.
        #expect(ids("lane", near: Spots.mylapore.moved(north: 300)) == ["che_1", "che_2"])
        #expect(Self.catalogue.search("lane", limit: 1).count == 1)
    }

    @Test("The user's own places are found the same way, a starter place by its other names too")
    func ownPlaces() throws {
        let starter = try #require(Self.catalogue.place(id: "blr_1")).place(now: Fixture.now)
        let own = [Spots.kiosk, Spots.tiffin, Spots.garage, starter]
        #expect(PlaceSearch.places(own, matching: "a2b", catalogue: Self.catalogue).map(\.id) == [starter.id])
        #expect(PlaceSearch.places(own, matching: "indiranagar", near: Self.indiranagar).map(\.id) == [Spots.garage.id, starter.id])
        #expect(PlaceSearch.places(own, matching: "mango").map(\.id) == [Spots.tiffin.id])
        #expect(PlaceSearch.places(own, matching: "").isEmpty)
        // One outside the launch cities by its town, under its older name as well.
        let atlas = TownAtlas(towns: [Town(name: "Pune", country: "IN", centre: Coordinate(latitude: 18.520, longitude: 73.855), reach: 25_000)])
        let away = Place(
            id: .init("away"), name: "Vaishali", coordinate: Coordinate(latitude: 18.521, longitude: 73.841), category: .restaurant, origin: .manual,
            createdAt: Fixture.now
        )
        for typed in ["pune", "poona restaurant"] {
            #expect(PlaceSearch.places(own + [away], matching: typed, atlas: atlas).map(\.id) == [away.id])
        }
    }
}

@Suite("Towns by the names people use")
struct TownNameTests {
    private static let atlas = TownAtlas(table: Data("""
    Adoni\tIN\t15.628\t77.275\t12
    Bengaluru\tIN\t12.972\t77.594\t35
    Chennai\tIN\t13.088\t80.278\t35
    Delhi\tIN\t28.652\t77.231\t35
    Mumbai\tIN\t19.073\t72.883\t35
    Noida\tIN\t28.580\t77.330\t0
    Pondicherry\tIN\t11.934\t79.830\t15
    Vadodara\tIN\t22.300\t73.200\t20
    Visakhapatnam\tIN\t17.687\t83.218\t25
    Madras\tUS\t44.633\t-121.130\t10
    """.utf8))

    @Test("An older name finds the town", arguments: [
        ("Bangalore", "Bengaluru"), ("bomb", "Mumbai"), ("Pondy", "Pondicherry"), ("Baroda", "Vadodara"), ("vizag", "Visakhapatnam"), ("New Delhi", "Delhi"), ("madras", "Chennai"),
    ])
    func older(typed: String, name: String) {
        #expect(Self.atlas.towns(matching: typed, country: "IN").first?.name == name)
        #expect(Self.atlas.towns(in: "IN", matching: typed).map(\.name) == [name])
    }

    @Test("The big cities come first while nothing is typed, and none twice")
    func bigFirst() {
        #expect(Self.atlas.towns(in: "IN").map(\.name) == [
            "Bengaluru", "Chennai", "Mumbai", "Delhi", "Adoni", "Noida", "Pondicherry", "Vadodara", "Visakhapatnam",
        ])
    }

    @Test("Who lives in a part of a larger town isn't away in the rest of it")
    func around() async throws {
        let noida = try #require(Self.atlas.town(.init("IN/Noida")))
        #expect(Self.atlas.town(at: noida.centre)?.name == "Delhi" && Self.atlas.around(noida).name == "Delhi")
        let store = try await JournalStore.fixture()
        let stall = Place(id: .init("stall"), name: "Chaat Stall", coordinate: Coordinate(latitude: 28.63, longitude: 77.22), category: .restaurant, origin: .manual, createdAt: Fixture.date(1))
        try await store.upsertPlace(stall)
        for day in 1...3 { try await store.addVisit(at: stall.id, startedAt: Fixture.date(day), origin: .photo, now: Fixture.now) }
        let travels = try await store.travels(atlas: Self.atlas, homes: [noida], calendar: Fixture.calendar)
        #expect(travels.homes.map(\.name) == ["Delhi"] && travels.trips.isEmpty && travels.away.isEmpty)
    }

    @Test("The list the app ships has the big cities, one town a line")
    func shipped() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../Daijin/Resources/Places/towns.tsv").standardizedFileURL
        let table = try Data(contentsOf: file), atlas = TownAtlas(table: table)
        #expect(atlas.towns.count == String(decoding: table, as: UTF8.self).split(separator: "\n").count)
        #expect(Set(atlas.towns.map(\.id)).count == atlas.towns.count)
        for name in ["Bangalore", "Bombay", "Madras", "Calcutta", "Gurgaon", "Mysore", "Trivandrum", "Cochin", "Pondy", "Baroda", "Vizag", "Thane", "Navi Mumbai", "Noida"] {
            #expect(!atlas.towns(in: "IN", matching: name).isEmpty, "\(name)")
        }
        #expect(atlas.towns(in: "IN").prefix(4).map(\.name) == ["Bengaluru", "Chennai", "Mumbai", "Delhi"])
        let gurugram = try #require(atlas.town(.init("IN/Gurugram")))
        #expect(atlas.around(gurugram).name == "Delhi")
    }
}
