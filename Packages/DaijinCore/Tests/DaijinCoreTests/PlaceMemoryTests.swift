import CoreGraphics
import Foundation
import Testing
@testable import DaijinCore

@Suite("The first photo and the newest")
struct FirstAndLatestTests {
    private func visit(_ id: String, _ day: Double, photo: Bool = true, isDeleted: Bool = false) -> Visit {
        let date = Fixture.date(1) + day * 86_400
        var visit = Visit(
            id: .init(id), placeID: Spots.kiosk.id, startedAt: date, origin: .photo, audience: .friends,
            moment: photo ? Spots.photo(id, at: date) : nil, createdAt: date
        )
        if isDeleted { visit.deletedAt = date }
        return visit
    }

    @Test("The oldest and the newest with a photo, whatever order they come in")
    func pair() throws {
        let found = try #require(FirstAndLatest([visit("c", 60), visit("bare", 90, photo: false), visit("a", 2), visit("gone", 0, isDeleted: true), visit("b", 30)]))
        #expect(found.visits.map(\.id.rawValue) == ["a", "b", "c"])
        #expect(found.first.id == .init("a") && found.latest.id == .init("c"))
    }

    @Test("No pair without two photos, or within three weeks")
    func none() {
        #expect(FirstAndLatest([]) == nil)
        #expect(FirstAndLatest([visit("a", 0), visit("b", 90, photo: false)]) == nil)
        #expect(FirstAndLatest([visit("a", 0), visit("b", 20.9)]) == nil)
        #expect(FirstAndLatest([visit("a", 0), visit("b", 21)]) != nil)
    }

    @Test("A finger across the pair goes through every visit after the first, and stays inside")
    func drag() throws {
        let four = try #require(FirstAndLatest((0..<4).map { visit("v\($0)", Double($0) * 30) }))
        #expect([0, 0.2, 0.34, 0.6, 0.67, 1].map(four.index) == [1, 1, 2, 2, 3, 3])
        #expect([-4, 7].map(four.index) == [1, 3])
        #expect(four.index(at: .nan) == 3)
        let two = try #require(FirstAndLatest([visit("a", 0), visit("b", 40)]))
        #expect([0, 0.5, 1].map(two.index) == [1, 1, 1])
    }
}

@Suite("The cat picks from Want to go")
struct CatPicksTests {
    private let t = Fixture.now
    private let ids = (0..<5).map { Place.ID("seed.che_000\($0)") }

    @Test("Every place once before any comes again, and never the same twice in a row")
    func rounds() throws {
        for seed in UInt64(0)..<40 {
            var cat = CatPicks(seed: seed)
            let picks = (0..<20).compactMap { _ in cat.next(from: ids) }
            try #require(picks.count == 20)
            for round in 0..<4 { #expect(Set(picks[(round * 5)..<(round * 5 + 5)]).count == 5) }
            #expect(zip(picks, picks.dropFirst()).allSatisfy { $0 != $1 })
        }
    }

    @Test("The same seed picks the same, whatever order the list is in")
    func seeded() {
        var one = CatPicks(seed: 7), other = CatPicks(seed: 7)
        let these = (0..<9).map { _ in one.next(from: ids) }, those = (0..<9).map { _ in other.next(from: ids.reversed()) }
        #expect(these == those)
    }

    @Test("Each place has the same chance to be the first")
    func fair() throws {
        var counts: [Place.ID: Int] = [:]
        for seed in UInt64(0)..<5_000 {
            var cat = CatPicks(seed: seed)
            let first = cat.next(from: ids)
            counts[try #require(first), default: 0] += 1
        }
        // A thousand each, give or take five standard deviations.
        #expect(ids.allSatisfy { (850...1_150).contains(counts[$0] ?? 0) }, "\(counts.values.sorted())")
    }

    @Test("A list that changes meanwhile, one place, and none")
    func changing() {
        var cat = CatPicks(seed: 3)
        let first = cat.next(from: ids)
        let rest = ids.filter { $0 != first }
        // Been there since: the others still come, and only they.
        let others = Set((0..<4).compactMap { _ in cat.next(from: rest) })
        #expect(others == Set(rest))
        var alone = CatPicks(seed: 3)
        let same = (0..<3).map { _ in alone.next(from: [ids[0]]) }, none = alone.next(from: [])
        #expect(same == [ids[0], ids[0], ids[0]] && none == nil)
    }

    // MARK: - Why

    private var wanted: WantedPlace { WantedPlace(place: Spots.brewery, savedAt: Fixture.date(2)) }
    private let nextDoor = Place(
        id: .init("next"), name: "Next Door", coordinate: Spots.brewery.coordinate.moved(north: 300), category: .cafe, origin: .manual, createdAt: Fixture.date(1)
    )

    private func why(here: Coordinate? = nil, friends: [CatPickReason.Friend] = [], visits: [Visit] = []) -> CatPickReason {
        .best(for: wanted, here: here, friends: friends, visits: visits, places: [Spots.kiosk, Spots.brewery, nextDoor], now: t)
    }

    private func visits(_ count: Int, at place: Place, before date: Date? = nil) -> [Visit] {
        (0..<count).map { index in
            let day = (date ?? t) - Double(index + 1) * 86_400
            // Taken right at the wanted place: where a photo was is nobody's reason.
            return Visit(
                id: .init("\(place.id.rawValue)\(index)"), placeID: place.id, startedAt: day, origin: .photo, audience: .friends,
                moment: Spots.photo("p\(index)", at: day, where: Spots.brewery.coordinate), createdAt: day
            )
        }
    }

    @Test("Near the user only when they asked where they are, then a friend, then their own habits")
    func reasons() {
        let near = Spots.brewery.coordinate.moved(east: 200)
        let asha = CatPickReason.Friend(name: "Asha", visitCount: 1, isFavourite: true), bala = CatPickReason.Friend(name: "Bala", visitCount: 3)
        let kabir = CatPickReason.Friend(name: "Kabir", visitCount: 1)
        #expect(why() == .saved(Fixture.date(2)))
        #expect(why(here: near, friends: [asha]) == .nearHere)
        #expect(why(here: Spots.kiosk.coordinate) == .saved(Fixture.date(2)))
        #expect(why(friends: [bala, asha]) == .loved(by: "Asha"))
        #expect(why(friends: [kabir, bala]) == .goesBack("Bala"))
        #expect(why(friends: [kabir], visits: visits(3, at: nextDoor)) == .nearUsual)
        #expect(why(friends: [kabir]) == .hasBeen("Kabir"))
    }

    @Test("Often is three visits around it in half a year, not at it, and not to a place across town")
    func usual() {
        #expect(why(visits: visits(2, at: nextDoor)) == .saved(Fixture.date(2)))
        #expect(why(visits: visits(5, at: Spots.kiosk)) == .saved(Fixture.date(2)))
        #expect(why(visits: visits(5, at: Spots.brewery)) == .saved(Fixture.date(2)))
        #expect(why(visits: visits(5, at: nextDoor, before: t - 200 * 86_400)) == .saved(Fixture.date(2)))
    }

    @Test("In few words")
    func words() throws {
        let calendar = Fixture.calendar, locale = Locale(identifier: "en_IN")
        func said(_ reason: CatPickReason) -> String { reason.words(now: t, calendar: calendar, locale: locale) }
        #expect(said(.loved(by: "Asha")) == "Asha loves it")
        #expect(said(.saved(t)) == "Saved this month")
        let march = try #require(calendar.date(from: DateComponents(year: calendar.component(.year, from: t), month: 3, day: 9)))
        #expect(said(.saved(march)) == "Saved in March")
        let before = try #require(calendar.date(byAdding: .year, value: -1, to: march))
        #expect(said(.saved(before)) == "Saved in March \(calendar.component(.year, from: before))")
    }
}

@Suite("A guide to share")
struct GuideTests {
    private func stop(_ number: Int, _ name: String, _ area: String? = "Mylapore", _ usual: [String] = []) -> Guide.Stop {
        Guide.Stop(number: number, name: name, area: area, usual: usual)
    }

    @Test("Named after the area, or the city when there are several")
    func titles() {
        #expect(Guide.title(areas: ["Indiranagar", "Indiranagar"], towns: [City.bengaluru.town, City.bengaluru.town]) == "My Indiranagar")
        #expect(Guide.title(areas: ["Indiranagar", nil], towns: [City.bengaluru.town, City.bengaluru.town]) == "My Bengaluru")
        #expect(Guide.title(areas: ["Adyar", "Indiranagar"], towns: [City.chennai.town, City.bengaluru.town]) == "My places")
        #expect(Guide.title(areas: [], towns: []) == "My places")
        #expect(Guide(title: "  \n ", fallback: "My Adyar", stops: []).title == "My Adyar")
        #expect(Guide(title: " Filter\ncoffee first ", fallback: "", stops: []).title == "Filter coffee first")
        #expect(Guide(title: String(repeating: "a", count: 90), fallback: "", stops: []).title.count == Guide.longestTitle)
    }

    @Test("What is usual there leaves a price behind, and nothing in it could be an amount")
    func noAmounts() throws {
        #expect(stop(1, "Kiosk", nil, ["₹60", "filter coffee"]).usual == "Filter coffee")
        #expect(stop(1, "Kiosk", nil, ["vada Rs 40"]).usual.isEmpty)
        let guide = Guide(title: "My Mylapore", fallback: "", stops: [stop(1, "Kiosk", "Mylapore", ["Vada"])])
        let keys = try AmountWords.keys(of: guide)
        #expect(keys == ["title", "stops", "number", "name", "area", "usual"])
        #expect(AmountWords.found(in: keys).isEmpty)
    }

    @Test("As lines, readable anywhere")
    func text() {
        let guide = Guide(title: "", fallback: "My Chennai", stops: [stop(1, "Kaapi Kiosk", "Mylapore", ["filter coffee"]), stop(2, "Beach  shack", nil), stop(3, "Hop Yard", "Adyar")])
        #expect(guide.text == "My Chennai\n\n1. Kaapi Kiosk, Mylapore: Filter coffee\n2. Beach shack\n3. Hop Yard, Adyar")
        #expect(guide.words == ["My Chennai", "1, Kaapi Kiosk, Mylapore, Filter coffee", "2, Beach shack", "3, Hop Yard, Adyar"])
        #expect(Guide.text(wanted: [Spots.kiosk, Spots.garage]) == "Want to go\n\nKaapi Kiosk, Mylapore\nLakeside Burger Garage, Indiranagar")
    }

    @Test("Dots that would cover each other move apart and stay on the map")
    func dots() {
        let bounds = CGRect(x: 14, y: 14, width: 280, height: 90)
        let crowded = [CGPoint(x: 20, y: 20), CGPoint(x: 20, y: 20), CGPoint(x: 22, y: 21), CGPoint(x: 200, y: 60), CGPoint(x: 205, y: 60), CGPoint(x: 20, y: 20)]
        let spread = DotSpread.apart(crowded, by: 22, in: bounds)
        for one in spread.indices {
            #expect(bounds.insetBy(dx: -0.01, dy: -0.01).contains(spread[one]))
            for other in spread.indices where other > one {
                #expect(hypot(spread[one].x - spread[other].x, spread[one].y - spread[other].y) > 20, "\(one) \(other)")
            }
        }
        // Those with room stay where they are.
        let apart = [CGPoint(x: 30, y: 30), CGPoint(x: 90, y: 80)]
        #expect(DotSpread.apart(apart, by: 22, in: bounds) == apart)
    }
}

@Suite("Paws that walk in once")
struct PawLogTests {
    private let asha = SocialProfile.ID("a"), bala = SocialProfile.ID("b"), visit = Visit.ID("v"), other = Visit.ID("w")

    @Test("A paw is new once, on each visit by itself")
    func once() throws {
        var log = PawLog()
        let looks: [([SocialProfile.ID], Visit.ID, [SocialProfile.ID])] = [
            ([], visit, []), ([asha], visit, [asha]), ([asha], visit, []), ([bala, asha], visit, [bala]), ([asha], other, [asha]),
            // Taken back and given again.
            ([], visit, []), ([asha, bala], visit, []),
        ]
        for (paws, visit, new) in looks {
            let found = log.look(at: paws, on: visit)
            #expect(found == new)
        }
        var read = try JSONDecoder().decode(PawLog.self, from: JSONEncoder().encode(log))
        #expect(read == log)
        let again = read.look(at: [asha, bala], on: visit)
        #expect(again.isEmpty)
    }

    @Test("Only so many visits are remembered, the one looked at last the longest")
    func limit() {
        var log = PawLog()
        _ = log.look(at: [asha], on: visit)
        for index in 0..<(PawLog.most - 1) { _ = log.look(at: [asha], on: .init("x\(index)")) }
        let kept = log.look(at: [asha], on: visit)
        _ = log.look(at: [asha], on: other)
        let stillKept = log.look(at: [asha], on: visit), forgotten = log.look(at: [asha], on: .init("x0"))
        #expect(kept.isEmpty && stillKept.isEmpty && forgotten == [asha])
    }
}
