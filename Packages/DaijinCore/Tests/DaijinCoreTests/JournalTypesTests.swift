import Foundation
import Testing
@testable import DaijinCore

@Suite("Places, visits and their values (made-up places only)")
struct JournalTypesTests {
    // MARK: - Coordinates and cities

    @Test("Distance is in metres, from next door to the next city")
    func distance() {
        let here = Spots.mylapore
        #expect(here.distance(to: here) == 0)
        #expect(abs(here.distance(to: here.moved(north: 100)) - 100) < 0.5)
        #expect(abs(here.distance(to: here.moved(east: 12)) - 12) < 0.1)
        let apart = City.chennai.centre.distance(to: City.bengaluru.centre)
        #expect((288_000...292_000).contains(apart))
        #expect(City.bengaluru.centre.distance(to: City.chennai.centre) == apart)
    }

    @Test("A point belongs to the launch city it lies in, or to none")
    func cities() {
        #expect(City.containing(Spots.mylapore) == .chennai)
        #expect(City.containing(Spots.garage.coordinate) == .bengaluru)
        #expect(City.containing(Coordinate(latitude: 19.076, longitude: 72.8777)) == nil)
        #expect(City.containing(City.chennai.centre.moved(north: 34_000)) == .chennai)
        #expect(City.containing(City.chennai.centre.moved(north: 36_000)) == nil)
        #expect(City.allCases.map(\.name) == ["Chennai", "Bengaluru"])
        #expect(Spots.kiosk.city == .chennai && Spots.garage.city == .bengaluru)
    }

    @Test("Only a café, a restaurant, a bakery or a dessert place goes to friends unless the user says otherwise")
    func categories() {
        #expect(PlaceCategory.allCases.filter(\.sharesByDefault) == [.cafe, .restaurant, .bakery, .dessert])
        #expect(PlaceCategory.allCases.filter { !$0.sharesByDefault } == [.bar, .brewery, .other])
        #expect(PlaceCategory.allCases.allSatisfy { !$0.symbol.isEmpty && !$0.symbol.hasSuffix(".fill") && !$0.name.isEmpty })
        #expect(Set(PlaceCategory.allCases.map(\.symbol)).count == PlaceCategory.allCases.count)
        #expect(Visit.defaultAudience(at: .cafe) == .friends)
        #expect(Visit.defaultAudience(at: .brewery) == .onlyMe)
        // A clinic and a friend's home are both "other".
        #expect(Visit.defaultAudience(at: .other) == .onlyMe)
        #expect(Visit.defaultAudience(at: nil) == .onlyMe)
    }

    // MARK: - Nothing about money

    @Test("A place, a visit and its photo have nowhere to put an amount")
    func noAmountKeys() throws {
        let visit = Visit(
            placeID: Spots.kiosk.id, startedAt: Fixture.date(15, 13), note: "Filter coffee", origin: .photo, audience: .friends,
            moment: Spots.photo(where: Spots.mylapore), createdAt: Fixture.now
        )
        var seeded = Spots.kiosk
        seeded.origin = .seed("che_0042")
        seeded.appleID = "I0000000000000000"
        for keys in [try AmountWords.keys(of: visit), try AmountWords.keys(of: seeded), try AmountWords.keys(of: Spots.photo(where: Spots.mylapore))] {
            #expect(!keys.isEmpty && AmountWords.found(in: keys).isEmpty)
        }
        // The check itself can tell.
        #expect(try !AmountWords.found(in: AmountWords.keys(of: Money.inr(paise: 425_00))).isEmpty)
        #expect(AmountWords.found(in: ["totalPaise", "note", "Rupees", "moment"]) == ["totalPaise", "Rupees"])

        let decoder = JSONDecoder()
        #expect(try decoder.decode(Visit.self, from: JSONEncoder().encode(visit)) == visit)
        #expect(try decoder.decode(Place.self, from: JSONEncoder().encode(seeded)) == seeded)
    }

    // MARK: - Starter places

    private static let chennai = """
        {
          "schema": 1, "city": "chennai", "generated": "2026-12-25", "license": "ODbL-1.0",
          "sources": {"overture": "2026-11-19.0", "osm": "2026-12-01"},
          "somethingNew": [1, 2, 3],
          "places": [
            {"id": "che_0001", "name": "Kaapi Kiosk", "altNames": ["Kaapi Kiosk Foods Pvt Ltd"], "category": "cafe",
             "lat": 13.0339, "lon": 80.2676, "neighbourhood": "Mylapore", "brand": null, "chain": false,
             "refs": {"gers": null, "osm": "node/1", "wikidata": null}, "score": 71.5, "curated": true, "verifiedOn": "2026-12-20"},
            {"id": "che_0002", "name": "Mango Tree Tiffin Room", "category": "restaurant", "lat": 13.0339, "lon": 80.26771},
            {"id": "che_0003", "name": "Hop Yard Brewing", "category": "brewery", "lat": 13.0067, "lon": 80.2573, "chain": true,
             "brand": "Hop Yard", "futureField": {"a": 1}},
            {"id": "che_0004", "name": "Kulfi Corner", "category": "kulfi-cart", "lat": 13.0418, "lon": 80.2341}
          ]
        }
        """

    private static let bengaluru = """
        {"schema": 1, "city": "bengaluru", "places": [
          {"id": "blr_0001", "name": "Lakeside Burger Garage", "category": "restaurant", "lat": 12.9719, "lon": 77.6412, "score": 3},
          {"id": "che_0001", "name": "A second che_0001", "category": "cafe", "lat": 12.97, "lon": 77.64}
        ]}
        """

    private func catalogue() throws -> SeedCatalogue {
        try SeedCatalogue(files: [Data(Self.chennai.utf8), Data(Self.bengaluru.utf8)])
    }

    @Test("The catalogue reads what it knows, skips what it doesn't, and fills in what is missing")
    func readsCatalogue() throws {
        let catalogue = try catalogue()
        #expect(catalogue.places.map(\.id) == ["che_0001", "che_0002", "che_0003", "che_0004", "blr_0001"])

        let kiosk = try #require(catalogue.place(id: "che_0001"))
        #expect(kiosk.name == "Kaapi Kiosk" && kiosk.altNames == ["Kaapi Kiosk Foods Pvt Ltd"] && kiosk.category == .cafe)
        #expect(kiosk.neighbourhood == "Mylapore" && kiosk.city == .chennai && kiosk.score == 71.5 && kiosk.isCurated && !kiosk.isChain)

        let bare = try #require(catalogue.place(id: "che_0002"))
        #expect(bare.altNames.isEmpty && bare.neighbourhood == nil && bare.brand == nil && !bare.isChain && bare.score == 0 && !bare.isCurated)
        #expect(catalogue.place(id: "che_0003")?.isChain == true && catalogue.place(id: "che_0003")?.brand == "Hop Yard")
        #expect(catalogue.place(id: "che_0004")?.category == .other, "A kind this version doesn't know is still a place")
        #expect(catalogue.place(id: "nope") == nil)
    }

    @Test("Starter places are found by city, by distance and by a name as a bank would print it")
    func lookups() throws {
        let catalogue = try catalogue()
        #expect(catalogue.places(in: .chennai).count == 4 && catalogue.places(in: .bengaluru).map(\.id) == ["blr_0001"])

        #expect(catalogue.nearest(to: Spots.mylapore, within: 50).map(\.id) == ["che_0001", "che_0002"])
        #expect(catalogue.nearest(to: Spots.mylapore, within: 50, limit: 1).map(\.id) == ["che_0001"])
        #expect(catalogue.nearest(to: Spots.mylapore.moved(east: 11), within: 50).map(\.id) == ["che_0002", "che_0001"])
        #expect(catalogue.nearest(to: Spots.mylapore, within: 5_000).count == 4)
        #expect(catalogue.nearest(to: Coordinate(latitude: 19.076, longitude: 72.8777), within: 5_000).isEmpty)

        #expect(catalogue.places(named: "KAAPI KIOSK").map(\.id) == ["che_0001"])
        #expect(catalogue.places(named: "kaapi kiosk foods private limited").map(\.id) == ["che_0001"])
        #expect(catalogue.places(named: "Hop Yard Brewing Pvt Ltd").map(\.id) == ["che_0003"])
        #expect(catalogue.places(named: "Kaapi").isEmpty)
    }

    @Test("A starter place becomes the same journal place every time")
    func seedToPlace() throws {
        let seed = try #require(try catalogue().place(id: "che_0003"))
        let place = seed.place(now: Fixture.now)
        #expect(place.id == seed.placeID && place.origin == .seed("che_0003") && place.city == .chennai && place.category == .brewery)
        #expect(seed.place(now: Fixture.date(20)).id == place.id)
        #expect(try catalogue().place(for: place.id) == seed)
        #expect(try catalogue().place(for: Spots.kiosk.id) == nil)
        #expect(seed.candidate.altNames == ["Hop Yard"])
    }

    @Test("A file from a newer tool, or one that isn't a catalogue, is refused whole")
    func refusesWhatItCannotRead() {
        #expect(throws: SeedCatalogueError.unsupportedSchema(2)) {
            try SeedCatalogue(files: [Data(#"{"schema": 2, "city": "chennai", "places": []}"#.utf8)])
        }
        #expect(throws: DecodingError.self) {
            try SeedCatalogue(files: [Data(#"{"schema": 1, "city": "chennai", "places": [{"id": "x", "name": "No coordinates"}]}"#.utf8)])
        }
        #expect(throws: DecodingError.self) {
            try SeedCatalogue(files: [Data(#"{"schema": 1, "city": "atlantis", "places": []}"#.utf8)])
        }
        #expect(SeedCatalogue.empty.places.isEmpty)
    }

    // MARK: - Capture window

    @Test("A window is open for thirty minutes from the payment, until it is used or sent away")
    func window() {
        let paid = Fixture.date(15, 13)
        var window = CaptureWindow(sourceItemID: "t1", openedAt: paid, merchantKey: "kaapi kiosk")
        #expect(window.isOpen(at: paid) && window.remaining(at: paid) == 30 * 60)
        #expect(window.isOpen(at: paid + 29 * 60 + 59) && window.remaining(at: paid + 29 * 60) == 60)
        #expect(!window.isOpen(at: paid + 30 * 60) && window.remaining(at: paid + 30 * 60) == 0)
        #expect(window.remaining(at: paid + 3_600) == 0)
        // The tap's clock may run a little ahead of this iPhone's.
        #expect(window.isOpen(at: paid - 5) && window.remaining(at: paid - 5) == 30 * 60)
        #expect(window.closesAt == paid + CaptureWindow.length && window.fix == nil)

        var used = window
        used.visitID = .init("v1")
        #expect(!used.isOpen(at: paid + 60) && used.remaining(at: paid + 60) == 0)
        window.closedAt = paid + 120
        #expect(!window.isOpen(at: paid + 180) && window.remaining(at: paid + 180) == 0)

        let located = CaptureWindow(sourceItemID: "t2", openedAt: paid, coordinate: Spots.mylapore, accuracy: 20)
        #expect(located.fix == PlaceMatcher.Fix(coordinate: Spots.mylapore, accuracy: 20))
    }

    // MARK: - Stamps

    private func visits(_ count: Int, at place: Place = Spots.kiosk) -> [Visit] {
        (1...count).map { day in
            Visit(id: .init("\(place.id.rawValue)-\(day)"), placeID: place.id, startedAt: Fixture.date(day, 9), origin: .photo, audience: .friends, createdAt: Fixture.date(day, 9))
        }
    }

    @Test("The first visit earns a stamp, the fifth another, and nothing else does")
    func stamps() {
        #expect(Stamp.stamps(from: []).isEmpty)
        #expect(Stamp.stamps(from: visits(1)).map(\.kind) == [.firstVisit])
        #expect(Stamp.stamps(from: visits(4)).map(\.kind) == [.firstVisit])

        let five = Stamp.stamps(from: visits(5).shuffled())
        #expect(five.map(\.kind) == [.firstVisit, .regular])
        #expect(five.map(\.visitID.rawValue) == ["kiosk-1", "kiosk-5"] && five.map(\.earnedAt) == [Fixture.date(1, 9), Fixture.date(5, 9)])
        #expect(Stamp.stamps(from: visits(9)).map(\.visitID.rawValue) == ["kiosk-1", "kiosk-5"])

        let two = Stamp.stamps(from: visits(5) + visits(2, at: Spots.tiffin))
        #expect(two.count == 3 && Set(two.map(\.id)).count == 3)
    }

    @Test("Deleted visits and visits without a place earn nothing")
    func stampsNeedLiveVisits() {
        var visits = visits(5)
        visits[2].deletedAt = Fixture.now
        #expect(Stamp.stamps(from: visits).map(\.kind) == [.firstVisit])
        visits[0].deletedAt = Fixture.now
        #expect(Stamp.stamps(from: visits).map(\.visitID.rawValue) == ["kiosk-2"])
        let unplaced = Visit(placeID: nil, startedAt: Fixture.date(1), origin: .photo, audience: .onlyMe, createdAt: Fixture.date(1))
        #expect(Stamp.stamps(from: [unplaced]).isEmpty && Stamp.earned(by: unplaced.id, among: [unplaced]).isEmpty)
    }

    @Test("Two visits on one day are one day of the five")
    func stampsCountDays() {
        let evening = Visit(id: .init("evening"), placeID: Spots.kiosk.id, startedAt: Fixture.date(4, 20), origin: .photo, audience: .friends, createdAt: Fixture.date(4, 20))
        let four = visits(4) + [evening]
        #expect(Stamp.stamps(from: four, calendar: Fixture.calendar).map(\.kind) == [.firstVisit])
        #expect(Stamp.earned(by: evening.id, among: four, calendar: Fixture.calendar).isEmpty)
        let five = visits(5) + [evening]
        #expect(Stamp.stamps(from: five, calendar: Fixture.calendar).map(\.visitID.rawValue) == ["kiosk-1", "kiosk-5"])
        #expect(Stamp.earned(by: .init("kiosk-5"), among: five, calendar: Fixture.calendar).map(\.kind) == [.regular])
    }

    @Test("A visit just added earns a stamp only when it is the place's first or fifth")
    func earned() {
        let all = visits(6)
        func earned(_ index: Int, among count: Int) -> [Stamp.Kind] {
            Stamp.earned(by: all[index].id, among: Array(all.prefix(count))).map(\.kind)
        }
        #expect(earned(0, among: 1) == [.firstVisit])
        #expect(earned(1, among: 2).isEmpty && earned(3, among: 4).isEmpty)
        #expect(earned(4, among: 5) == [.regular])
        #expect(earned(5, among: 6).isEmpty)
        // An older payment that turns up later is the fifth by count, not the first again.
        #expect(earned(0, among: 5) == [.regular])
        #expect(Stamp.earned(by: .init("unknown"), among: all).isEmpty)
    }
}
