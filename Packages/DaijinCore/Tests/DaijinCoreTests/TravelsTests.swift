import Foundation
import Testing
@testable import DaijinCore

@Suite("Towns and trips")
struct TravelsTests {
    private static let table = Data("""
    Chennai\tIN\t13.088\t80.278\t35
    Bengaluru\tIN\t12.972\t77.594\t35
    Goa\tIN\t15.400\t74.000\t52
    Panaji\tIN\t15.498\t73.828\t10
    Hampi\tIN\t15.335\t76.460\t12
    Maldives\tMV\t3.200\t73.220\t450
    Suva\tFJ\t-18.142\t178.442\t15
    not a town
    """.utf8)
    private let atlas = TownAtlas(table: table)
    private let calendar = Fixture.calendar

    private func stop(_ town: String, _ day: Int, _ hour: Int = 12, place: String? = nil) -> TravelStop {
        TravelStop(
            id: "\(town)-\(day)-\(hour)", at: calendar.date(byAdding: .hour, value: (day - 1) * 24 + hour, to: calendar.startOfDay(for: Fixture.date(1)))!,
            town: atlas.towns.first { $0.name == town }, spot: nil, place: place ?? town, hasPhoto: true
        )
    }

    // MARK: - Towns

    @Test("A point is in the widest town that holds it, then in the nearest, then in none", arguments: [
        (13.0067, 80.2573, "Chennai"), (15.498, 73.828, "Goa"), (15.01, 74.02, "Goa"), (4.17, 73.51, "Maldives"),
        // Outside its reach, and still nearest to it.
        (15.60, 76.60, "Hampi"), (-18.0, -179.9, nil), (28.6, 77.2, nil), (.nan, 0, nil), (91, 0, nil),
    ] as [(Double, Double, String?)])
    func lookup(latitude: Double, longitude: Double, name: String?) {
        #expect(atlas.town(at: Coordinate(latitude: latitude, longitude: longitude))?.name == name)
    }

    @Test("A line that is no town is left out, and an empty atlas still knows the launch cities")
    func tables() {
        #expect(atlas.towns.count == 7)
        #expect(TownAtlas.empty.town(at: City.bengaluru.centre)?.city == .bengaluru)
        #expect(atlas.town(.init("IN/Goa"))?.country == "IN")
    }

    // MARK: - Trips

    @Test("Days away between two visits at home are one trip, with its days counted")
    func trip() throws {
        let travels = Travels(stops: [
            stop("Chennai", 1), stop("Chennai", 2), stop("Chennai", 3), stop("Chennai", 4), stop("Chennai", 5),
            stop("Hampi", 10, 9), stop("Goa", 11, 10, place: "a"), stop("Goa", 11, 20, place: "b"), stop("Goa", 13, 9, place: "a"), stop("Chennai", 15),
        ].shuffled(), calendar: calendar)
        #expect(travels.homes.map(\.name) == ["Chennai"])
        let trip = try #require(travels.trips.first)
        #expect(travels.trips.count == 1 && trip.name == "Goa and Hampi" && trip.dayCount == 4 && trip.placeCount == 3 && !trip.isOngoing)
        #expect(trip.days.map(\.number) == [1, 2, 4] && trip.days[1].stops.count == 2)
        #expect(travels.towns.map(\.town.name) == ["Chennai", "Goa", "Hampi"] && travels.away.map(\.town.name) == ["Goa", "Hampi"])
        #expect(travels.towns[1].dayCount == 2 && travels.towns[1].visitCount == 3 && travels.towns[1].placeCount == 2)
    }

    @Test("Home, or a long pause, ends a trip, and one visit on the way is none")
    func ends() {
        let home = (1...6).map { stop("Chennai", $0) }
        let travels = Travels(stops: home + [
            stop("Goa", 8), stop("Goa", 9), stop("Chennai", 10), stop("Goa", 11), stop("Goa", 12), stop("Goa", 24), stop("Goa", 25),
        ], calendar: calendar)
        #expect(travels.trips.map(\.dayCount) == [2, 2, 2] && travels.trips.map(\.isOngoing) == [true, false, false])
        #expect(Travels(stops: home + [stop("Goa", 8), stop("Chennai", 9)], calendar: calendar).trips.isEmpty)
        #expect(Travels(stops: [], calendar: calendar) == .none)
    }

    @Test("Somebody who lives in two towns isn't travelling between them")
    func twoHomes() {
        let stops = (0..<6).flatMap { week in [stop("Chennai", 1 + week * 14), stop("Chennai", 2 + week * 14), stop("Bengaluru", 8 + week * 14)] }
        let travels = Travels(stops: stops, calendar: calendar)
        #expect(travels.homes.map(\.name) == ["Chennai", "Bengaluru"] && travels.trips.isEmpty)
        // The user knows better.
        let told = Travels(stops: stops + [stop("Bengaluru", 9)], homes: [City.chennai.town], calendar: calendar)
        #expect(told.trips.map(\.name) == ["Bengaluru"])
    }

    @Test("A visit nobody can place neither starts nor ends a trip")
    func nowhere() {
        var lost = stop("Goa", 9)
        lost.town = nil
        let travels = Travels(stops: [stop("Chennai", 1), stop("Chennai", 2), stop("Chennai", 3), stop("Goa", 8), lost, stop("Goa", 10)], calendar: calendar)
        #expect(travels.trips.map(\.stops.count) == [2] && travels.trips.first?.dayCount == 3)
    }

    @Test("Two trips meet in the same town on the same day")
    func meeting() throws {
        func trip(_ days: ClosedRange<Int>, _ town: String = "Goa") throws -> Trip {
            try #require(Travels(stops: (1...6).map { stop("Chennai", $0) } + days.map { stop(town, $0) }, calendar: calendar).trips.first)
        }
        #expect(try trip(8...10).meets(trip(10...12)) && !trip(8...10).meets(trip(11...12)) && !trip(8...10).meets(trip(8...10, "Hampi")))
    }

    @Test("The sample has been to Goa and Pondicherry")
    func sample() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "travels-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledgers = try LedgerVault(directory: folder), journals = try JournalVault(directory: folder)
        try await ledgers.loadDemo(calendar: calendar)
        try await journals.loadDemo(alongside: ledgers.demo, calendar: calendar)
        let pondy = Town(name: "Pondicherry", country: "IN", centre: Coordinate(latitude: 11.934, longitude: 79.830), reach: 15_000)
        let travels = try await journals.demo.travels(atlas: TownAtlas(towns: atlas.towns + [pondy]), calendar: calendar)
        #expect(travels.trips.map(\.name) == ["Pondicherry", "Goa"] && travels.trips.map(\.dayCount) == [2, 4])
        #expect(travels.homes.map(\.name) == ["Chennai"])
    }
}
