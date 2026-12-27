import Foundation
import Testing
@testable import DaijinCore

@Suite("The year looked back on")
struct YearRecapTests {
    private static let year = Fixture.calendar.dateInterval(of: .year, for: Fixture.now)!
    private static let places = [Spots.kiosk, Spots.tiffin, Spots.brewery, Spots.garage]

    private static func date(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        Fixture.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 13))!
    }

    private func visit(_ place: Place?, _ date: Date, _ note: String = "", photo: String? = nil, isDeleted: Bool = false) -> Visit {
        var visit = Visit(
            id: .init("\(place?.id.rawValue ?? "-").\(Int(date.timeIntervalSince1970))"), placeID: place?.id, startedAt: date, note: note,
            origin: .photo, audience: .friends, moment: photo.map { Spots.photo($0, at: date) }, createdAt: date
        )
        if isDeleted { visit.deletedAt = Fixture.now }
        return visit
    }

    private func recap(_ visits: [Visit], companions: [YearRecap.Companion] = []) -> YearRecap {
        YearRecap(year: Self.year, visits: visits, places: Self.places, companions: companions, calendar: Fixture.calendar)
    }

    @Test("An empty year and a year of one visit have nothing to say beyond their count")
    func thin() {
        let empty = recap([])
        #expect(empty.visitCount == 0 && empty.placeCount == 0 && empty.months == Array(repeating: 0, count: 12))
        let one = recap([visit(Spots.kiosk, Self.date(5, 2), "Filter coffee", photo: "a")])
        #expect(one.visitCount == 1 && one.placeCount == 1 && one.photos.count == 1)
        for year in [empty, one] {
            #expect(year.first == nil && year.returned == nil && year.home == nil && year.busiest == nil && year.dish == nil && year.companion == nil)
            #expect(year.newPlaces.isEmpty && year.wall.isEmpty)
        }
    }

    @Test("Twice is chance: a place, an area and a dish need three visits")
    func twice() {
        let two = recap([visit(Spots.kiosk, Self.date(2, 1), "Chai"), visit(Spots.kiosk, Self.date(3, 1), "Chai"), visit(Spots.garage, Self.date(4, 1))])
        #expect(two.returned == nil && two.home == nil && two.dish == nil && two.busiest == nil)
        #expect(two.first?.visit.startedAt == Self.date(2, 1))
    }

    @Test("A rich year has each of its facts")
    func rich() throws {
        var visits = [
            // The year before: the kiosk is no discovery of this one.
            visit(Spots.kiosk, Self.date(12, 31, year: 2025), "Vada", photo: "old"),
            visit(Spots.brewery, Self.date(1, 4), "Stout", photo: "jan"),
            visit(Spots.garage, Self.date(8, 9), "Burger, fries", photo: "aug"),
            // The next year is no part of it either.
            visit(Spots.garage, Self.date(1, 1, year: 2027), "Burger", photo: "next"),
            visit(Spots.garage, Self.date(8, 20), "Filter coffee", isDeleted: true),
        ]
        for day in 1...4 { visits.append(visit(Spots.kiosk, Self.date(6, day), "Filter coffee and vada", photo: "june\(day)")) }
        for day in 1...2 { visits.append(visit(Spots.tiffin, Self.date(7, day), "filter coffee", photo: "july\(day)")) }
        let year = recap(visits.shuffled(), companions: [.init(name: "Asha", visitCount: 3), .init(name: "Kabir", visitCount: 5), .init(name: "Meera", visitCount: 1)])

        #expect(year.visitCount == 8 && year.placeCount == 4 && year.visitIDs.count == 8)
        #expect(year.first?.place?.id == Spots.brewery.id)
        #expect(year.returned?.place.id == Spots.kiosk.id && year.returned?.visitCount == 4 && year.returned?.moment?.fileName == "june4.heic")
        // Both places in Mylapore together.
        let home = try #require(year.home)
        #expect(home.area == "Mylapore" && home.city == .chennai && home.visitCount == 6 && home.placeCount == 2 && home.moment?.fileName == "july2.heic")
        #expect(year.months == [1, 0, 0, 0, 0, 4, 2, 1, 0, 0, 0, 0] && year.busiest == 5)
        #expect(year.newPlaces.map(\.place.id) == [Spots.brewery.id, Spots.tiffin.id, Spots.garage.id])
        #expect(year.newPlaces.last?.moment?.fileName == "aug.heic")
        // However it was spelled.
        #expect(year.dish?.visitCount == 6 && year.dish?.name.lowercased() == "filter coffee")
        #expect(year.photos.count == 8 && year.photos.first?.fileName == "aug.heic" && year.photos.last?.fileName == "jan.heic")
        #expect(year.companion == .init(name: "Kabir", visitCount: 5))
    }

    @Test("When every place was new, only the count of places says so")
    func allNew() {
        #expect(recap([visit(Spots.kiosk, Self.date(2, 1)), visit(Spots.garage, Self.date(3, 1))]).newPlaces.isEmpty)
    }

    @Test("Of two months alike neither was the busiest, and of two places alike the last one visited counts")
    func ties() {
        let year = recap((1...3).flatMap { [visit(Spots.kiosk, Self.date(4, $0)), visit(Spots.garage, Self.date(9, $0))] })
        #expect(year.busiest == nil && year.returned?.place.id == Spots.garage.id)
        // Indiranagar was that one place, which the page before has said.
        #expect(year.home == nil)
    }

    @Test("The neighbourhood shows another picture than the place gone back to most")
    func anotherPicture() throws {
        var visits = (1...4).map { visit(Spots.kiosk, Self.date(6, $0), photo: "kiosk\($0)") }
        visits += [visit(Spots.tiffin, Self.date(2, 1)), visit(Spots.garage, Self.date(3, 1))]
        let year = recap(visits)
        #expect(year.returned?.moment?.fileName == "kiosk4.heic")
        #expect(try #require(year.home).moment?.fileName == "kiosk3.heic")
    }

    @Test("A year at one address has no area to compare it with, and a visit without a place still counts")
    func oneArea() {
        let year = recap((1...4).map { visit(Spots.kiosk, Self.date($0, 1)) } + [visit(nil, Self.date(1, 1), "Chai", photo: "lost")])
        #expect(year.home == nil && year.returned?.visitCount == 4)
        #expect(year.visitCount == 5 && year.placeCount == 1)
        // It has no place to begin the year at, so the next one does.
        #expect(year.first?.place?.id == Spots.kiosk.id)
        #expect(year.photos.count == 1)
    }

    @Test("The wall is whole rows of three, from every month there is, oldest first and never the same picture twice")
    func wall() {
        func days(_ month: Int, _ count: Int) -> [Visit] { (1...count).map { visit(Spots.kiosk, Self.date(month, $0), photo: "\(month)-\($0)") } }
        #expect(recap(days(3, 5)).wall.isEmpty)
        #expect(recap(days(3, 8)).wall.count == 6)
        let long = recap(days(3, 20) + [visit(Spots.garage, Self.date(1, 9), photo: "january"), visit(Spots.garage, Self.date(11, 9), photo: "november")])
        #expect(long.wall.count == YearRecap.largestWall)
        #expect(long.wall.first?.fileName == "january.heic" && long.wall.last?.fileName == "november.heic")
        #expect(long.wall.map(\.takenAt) == long.wall.map(\.takenAt).sorted())
        // The sample shows some of its pictures twice.
        let twice = recap(days(3, 6) + days(3, 6).map { var again = $0; again.startedAt += 86_400 * 60; return again })
        #expect(twice.photos.count == 6 && Set(twice.wall.map(\.fileName)).count == twice.wall.count)
    }

    @Test("The year is offered from 15 December to 15 January", arguments: [
        (12, 14, nil), (12, 15, 2026), (12, 31, 2026), (1, 1, 2025), (1, 15, 2025), (1, 16, nil), (6, 1, nil),
    ] as [(Int, Int, Int?)])
    func offered(_ month: Int, _ day: Int, _ year: Int?) {
        let offered = YearRecap.offered(on: Self.date(month, day), calendar: Fixture.calendar)
        #expect(offered.map { Fixture.calendar.component(.year, from: $0.start) } == year)
    }

    @Test("What eating out cost is Money's own figure for the year, and nothing else is in it")
    func cost() async throws {
        let ledger = try await LedgerStore.fixture()
        try await ledger.add(paise: 240_00, merchant: "Kiosk", category: SpendingCategory.cafes, at: Self.date(3, 1))
        try await ledger.add(paise: 999_00, merchant: "Shoes", category: SpendingCategory.shopping, at: Self.date(3, 2))
        try await ledger.add(paise: 100_00, merchant: "Kiosk", category: SpendingCategory.cafes, at: Self.date(12, 31, year: 2025))
        #expect(try await ledger.eatingOutSpending(in: Self.year) == SpendingTotal(confirmed: .inr(paise: 240_00), awaiting: .zero))
    }
}
