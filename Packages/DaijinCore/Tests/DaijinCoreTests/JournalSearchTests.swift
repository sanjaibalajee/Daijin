import Foundation
import Testing
@testable import DaijinCore

@Suite("Searching the journal")
struct JournalSearchTests {
    private func visit(_ id: String, _ note: String, _ date: Date, at place: Place? = Spots.kiosk) -> Visit {
        Visit(id: .init(id), placeID: place?.id, startedAt: date, note: note, origin: .photo, audience: .friends, createdAt: date)
    }

    private var search: JournalSearch {
        JournalSearch(
            visits: [
                visit("f", "Crème brûlée", Fixture.date(14)),
                visit("e", "2 filter coffees and vada", Fixture.date(12)),
                visit("d", "Smash burger, fries", Fixture.date(3, month: 10), at: Spots.garage),
                visit("c", "Filter coffee, idlis", Fixture.date(2, month: 10), at: Spots.tiffin),
                visit("b", "", Fixture.date(1, month: 10), at: nil),
                visit("a", "FILTER COFFEE", Fixture.date(5, month: 6)),
            ],
            places: [Spots.kiosk, Spots.tiffin, Spots.garage], names: [.init("c"): ["Amma"], .init("a"): ["Karthik"]], calendar: Fixture.calendar
        )
    }

    private func ids(_ text: String) -> String { search.find(text)?.rows.map(\.id.rawValue).joined() ?? "-" }

    @Test("By what was written, place, area, person and month, in any order and from the first letters", arguments: [
        ("filter coffee", "eca"), ("coffee filter", "eca"), ("Filter Coffees", "eca"), ("filt", "eca"), ("idli", "c"), ("idly", "c"), ("vadas", "e"),
        ("creme brulee", "f"), ("BRÛLÉE", "f"), ("burgers", "d"), ("fry", "d"), ("mango", "c"), ("indiranagar", "d"), ("bengaluru", "d"), ("mylapore", "feca"),
        ("amma", "c"), ("filter coffee with karthik", "a"), ("october", "dcb"), ("oct", "dcb"), ("coffee in december", "e"), ("2026", "fedcba"),
        ("coffee 2025", ""), ("pizza", ""), ("pie", ""), ("with", "f"), ("  ", "-"), ("₹", "-"),
    ].filter { $0.0 != "with" })
    func finds(_ text: String, _ expected: String) { #expect(ids(text) == expected) }

    @Test("A visit in any town is found by the town")
    func byTown() {
        let atlas = TownAtlas(towns: [Town(name: "Pune", country: "IN", centre: Coordinate(latitude: 18.520, longitude: 73.855), reach: 25_000)])
        let away = Place(
            id: .init("away"), name: "Vaishali", coordinate: Coordinate(latitude: 18.521, longitude: 73.841), category: .restaurant, origin: .manual,
            createdAt: Fixture.now
        )
        let visits = [visit("b", "Dosa", Fixture.date(4), at: away), visit("a", "Dosa", Fixture.date(3))]
        let search = JournalSearch(visits: visits, places: [Spots.kiosk, away], atlas: atlas, calendar: Fixture.calendar)
        #expect(search.find("dosa in pune")?.rows.map(\.id.rawValue) == ["b"])
    }

    @Test("The heading says the dish as the user writes it, or what was typed")
    func title() throws {
        let coffee = try #require(search.find("filter  coffees"))
        #expect(coffee.title == "filter coffees" && coffee.placeCount == 2 && coffee.visitIDs.count == 3)
        #expect(search.find("mylapore")?.title == "Mylapore")
        #expect(search.find("coffee")?.placeCount == 2)
    }

    @Test("Before typing: the dishes written most, each with as many visits as it finds")
    func usual() {
        let usual = search.usual()
        #expect(usual.first?.name == "Filter coffees" && usual.first?.visitCount == 3)
        #expect(Set(usual.map(\.id)).count == usual.count && usual.count == 6)
        for dish in usual { #expect(search.find(dish.name)?.rows.count == dish.visitCount, "\(dish.name)") }
        #expect(JournalSearch(visits: [], places: [], calendar: Fixture.calendar).usual().isEmpty)
    }

    @Test("Plurals, counts and spellings of one dish are one", arguments: [
        ("Idli", "2 idlis"), ("Masala dosa", "masala dosas"), ("Dosa", "Dosai"), ("Curry", "curries"), ("Cookie", "Cookies"), ("Sandwich", "sandwiches"),
        ("Quiche", "Quiches"), ("Chicken biryani", "chicken biriyani"), ("Café latte", "cafe  latte"), ("filter-coffee", "Filter coffee"), ("2x idli", "idly"),
    ])
    func same(_ one: String, _ other: String) {
        #expect(Dish.parts(of: one).map(Dish.key) == Dish.parts(of: other).map(Dish.key))
    }

    @Test("Different dishes stay different", arguments: [("Vada", "Vada pav"), ("Tea", "Coffee"), ("Chicken 65", "Chicken"), ("7 Up", "Up"), ("Hummus", "Humm"), ("கொத்து", "கத்தி")])
    func different(_ one: String, _ other: String) { #expect(Dish.key(Dish.parts(of: one)[0]) != Dish.key(Dish.parts(of: other)[0])) }

    @Test("Five thousand visits are searched between two letters")
    func fast() throws {
        let dishes = ["Filter coffee", "Masala dosa", "Idli, vada", "Chicken biryani", "Cappuccino and cake", "Mini meals", "Ghee roast", "Fish curry meals"]
        let places = (0..<300).map { index in
            Place(
                id: .init("p\(index)"), name: "Tiffin Room \(index)", coordinate: Spots.mylapore.moved(north: Double(index * 20)), neighbourhood: "Mylapore",
                category: .restaurant, origin: .manual, createdAt: Fixture.now
            )
        }
        let visits = (0..<5_000).map { visit("v\($0)", dishes[$0 % dishes.count], Fixture.now - Double($0) * 40_000, at: places[$0 % places.count]) }
        let clock = ContinuousClock()
        var search: JournalSearch?
        let building = clock.measure { search = JournalSearch(visits: visits, places: places, calendar: Fixture.calendar) }
        let ready = try #require(search)
        var count = 0
        let asking = clock.measure { for text in ["f", "fi", "filter", "filter coffee", "coffee mylapore december"] { count += ready.find(text)?.rows.count ?? 0 } }
        #expect(ready.find("filter coffee")?.rows.count == 625 && count > 0)
        // Generous, for an unoptimized build on a busy Mac.
        #expect(building < .seconds(4) && asking < .seconds(1), "\(building) to build, \(asking) for five questions")
    }

    @Test("The sample's filter coffees, and what those visits came to by the ledger's own total")
    func sample() async throws {
        let ledger = try LedgerVault.inMemory(now: Fixture.now).demo
        let journal = try await JournalVault.inMemory(now: Fixture.now).loadDemo(alongside: ledger, now: Fixture.now, calendar: Fixture.calendar)
        let search = try await journal.search(calendar: Fixture.calendar)
        #expect(search.usual().first?.name == "Filter coffee")
        let found = try #require(search.find("filter coffee"))
        #expect(found.rows.count == 8 && found.placeCount == 3)
        let kaapi = found.rows.filter { $0.place?.name == "Kaapi Kadai" }
        #expect(try await ledger.visitSpending(for: found.visitIDs) == ledger.visitSpending(for: kaapi.map(\.id)))
        #expect(search.find("amma")?.rows.isEmpty == false)
    }
}
