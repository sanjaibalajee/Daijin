import Foundation
import Testing
@testable import DaijinCore

@Suite("Where to go together")
struct PlanIdeasTests {
    private let t = Fixture.now
    private let asha = SocialProfile(id: .init("a"), handle: "asha", displayName: "Asha"), bala = SocialProfile(id: .init("b"), handle: "bala", displayName: "Bala")

    private func told(_ place: Place, by friend: SocialProfile, wants: Bool = false, at date: Date? = nil) -> ToldPlace {
        ToldPlace(spot: TogetherPlace(place), friend: friend, isWant: wants, at: date ?? t)
    }

    private func place(_ index: Int, city: City = .chennai) -> Place {
        Place(
            id: .init("p\(index)"), name: "Place \(index)", coordinate: Spots.mylapore.moved(north: Double(index) * 500), category: .cafe, city: city,
            origin: .manual, createdAt: t
        )
    }

    @Test("Both want to go, then where they go back to, then what is new to all, then where I go back to")
    func order() {
        let ideas = PlanIdeas.best(
            for: [asha.id, bala.id],
            told: [
                told(place(1), by: asha, wants: true), told(place(2), by: bala), told(place(2), by: bala), told(place(3), by: asha, wants: true),
                // Once is not a habit.
                told(place(5), by: asha),
            ],
            own: [OwnPlace(place: place(4), visitCount: 3, lastVisitAt: t), OwnPlace(place: place(1), isWanted: true), OwnPlace(place: place(6), visitCount: 1)]
        )
        #expect(ideas.map(\.reason) == [.bothWant, .theyKeepGoingBack, .newToAll, .youKeepGoingBack])
        #expect(ideas.map(\.spot.name) == ["Place 1", "Place 2", "Place 3", "Place 4"])
        #expect(ideas.map(\.friends) == [[asha], [bala], [asha], []])
        #expect(ideas.map(\.own?.id) == [place(1).id, nil, nil, place(4).id])
    }

    @Test("Only the chosen friends count")
    func chosen() {
        let all = [told(place(1), by: asha, wants: true), told(place(2), by: bala), told(place(2), by: bala)]
        #expect(PlanIdeas.best(for: [asha.id], told: all, own: []).map(\.spot.name) == ["Place 1"])
        #expect(PlanIdeas.best(for: [], told: all, own: [OwnPlace(place: place(3), visitCount: 9)]).isEmpty)
    }

    @Test("A place one of them has been to isn't new to all")
    func newToAll() {
        let ideas = PlanIdeas.best(for: [asha.id, bala.id], told: [told(place(1), by: asha, wants: true), told(place(1), by: bala)], own: [])
        #expect(ideas.isEmpty)
        #expect(PlanIdeas.best(for: [asha.id], told: [], own: [OwnPlace(place: place(1), isWanted: true)]).map(\.reason) == [.newToAll])
    }

    @Test("Six at most, more friends first and then the latest, and only in the city asked for")
    func limits() {
        let many = (1...9).map { told(place($0), by: asha, wants: true, at: t + Double($0)) } + [told(place(3), by: bala, wants: true, at: t)]
        let ideas = PlanIdeas.best(for: [asha.id, bala.id], told: many, own: [])
        #expect(ideas.count == PlanIdeas.most)
        #expect(ideas.prefix(3).map(\.spot.name) == ["Place 3", "Place 9", "Place 8"])
        let away = OwnPlace(place: Spots.garage, visitCount: 4)
        let home = OwnPlace(place: place(1), visitCount: 2)
        #expect(PlanIdeas.best(for: [asha.id], told: [], own: [away, home], in: .bengaluru).map(\.own?.id) == [Spots.garage.id])
        #expect(PlanIdeas.best(for: [asha.id], told: [], own: [away, home]).count == 2)
    }

    private static let pune = Town(name: "Pune", country: "IN", centre: Coordinate(latitude: 18.520, longitude: 73.855), reach: 25_000)
    private static let atlas = TownAtlas(towns: City.allCases.map(\.town) + [pune])

    private func inPune(_ index: Int) -> Place {
        Place(
            id: .init("pune\(index)"), name: "Pune \(index)", coordinate: Self.pune.centre.moved(north: Double(index) * 300), category: .cafe,
            origin: .manual, createdAt: t
        )
    }

    @Test("In a town without a list the ideas are the places there, the user's and friends', and never Chennai's")
    func anotherTown() {
        let all = [told(inPune(1), by: asha, wants: true), told(place(1), by: asha, wants: true)]
        let own = [OwnPlace(place: place(2), visitCount: 5), OwnPlace(place: inPune(2), visitCount: 5)]
        func names(_ told: [ToldPlace], _ own: [OwnPlace], _ here: Surroundings) -> [String?] {
            PlanIdeas.best(for: [asha.id], told: told, own: own, around: here, atlas: Self.atlas).map(\.spot.name)
        }
        #expect(names(all, own, .town(Self.pune)) == ["Pune 1", "Pune 2"])
        #expect(names(all, own, .city(.chennai)) == ["Place 1", "Place 2"])
        // Nothing there is an empty answer, and not another city's.
        #expect(names([all[1]], [own[0]], .town(Self.pune)).isEmpty)
        // A friend's place that only Apple can name, without a photo's spot, is nowhere anybody knows.
        let nameless = ToldPlace(
            spot: TogetherPlace(place: SharedPlace(id: .init("x"), reference: PlaceReference(provider: .apple, providerPlaceID: "I9"))), friend: asha, isWant: true, at: t
        )
        #expect(names([nameless], [], .town(Self.pune)).isEmpty)
    }

    @Test("Where the user is: the iPhone, then a visit of the last three days, then home, then what they picked")
    func surroundings() {
        func last(_ place: Place, daysAgo: Double) -> LastVisit {
            let date = t - daysAgo * 86_400
            return LastVisit(place: place, visit: Visit(placeID: place.id, startedAt: date, origin: .photo, audience: .friends, createdAt: date))
        }
        func now(_ position: Coordinate? = nil, _ last: LastVisit? = nil, homes: [Town] = [], chosen: Town? = nil) -> Surroundings? {
            Surroundings.now(position: position, last: last, homes: homes, chosen: chosen, at: t, atlas: Self.atlas)
        }
        let chennai = City.chennai.town, bengaluru = City.bengaluru.town
        #expect(now(Self.pune.centre, last(place(1), daysAgo: 1), homes: [chennai]) == .town(Self.pune))
        // In no town at all it isn't Chennai either.
        #expect(now(Coordinate(latitude: 34.1, longitude: 77.5), last(place(1), daysAgo: 1), homes: [chennai]) == nil)
        #expect(now(nil, last(inPune(1), daysAgo: 1), homes: [chennai]) == .town(Self.pune))
        #expect(now(nil, last(inPune(1), daysAgo: 9), homes: [chennai]) == .city(.chennai))
        #expect(now(nil, last(Spots.garage, daysAgo: 9), homes: [chennai, bengaluru]) == .city(.bengaluru))
        #expect(now(nil, last(inPune(1), daysAgo: 9), chosen: chennai) == .town(Self.pune))
        #expect(now(chosen: Self.pune) == .town(Self.pune))
        #expect(now() == nil)
    }

    @Test("A friend's own name and photo spot at an Apple place stay with the friend")
    func told() {
        let reference = PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C", city: "chennai")
        let friends = TogetherPlace(place: SharedPlace(id: .init("p"), reference: reference), label: "Asha's corner", photoSpot: Spots.mylapore)
        let passed = friends.told(with: [])
        #expect(passed.placeLabel == nil && passed.latitude == nil && passed.longitude == nil && passed.applePlaceID == "I1A2B3C")
        // Mine go instead when I have been.
        let own = Place(name: "Corner", coordinate: Spots.mylapore, category: .cafe, origin: .apple, appleID: "I1A2B3C", createdAt: t)
        let spot = Spots.mylapore.moved(east: 5)
        let mine = friends.told(with: [OwnPlace(place: own, visitCount: 1, photoSpot: spot)])
        #expect(mine.coordinate == spot && mine.placeLabel == nil)
        // Anywhere else there is nothing of anyone's beside it.
        #expect(TogetherPlace(Spots.kiosk).told(with: []) == TogetherPlace(Spots.kiosk))
    }

    @Test("What the journal knows of a place: visits that count, the newest photo's spot, and whether it is wanted")
    func ownPlaces() {
        func visit(_ place: Place, _ date: Date, _ spot: Coordinate?, isDeleted: Bool = false) -> Visit {
            var visit = Visit(placeID: place.id, startedAt: date, origin: .photo, audience: .friends, moment: Spots.photo(where: spot), createdAt: date)
            if isDeleted { visit.deletedAt = date }
            return visit
        }
        let near = Spots.mylapore.moved(east: 3)
        let own = OwnPlace.all(
            places: [Spots.kiosk, Spots.garage],
            visits: [visit(Spots.kiosk, t - 9, Spots.mylapore), visit(Spots.kiosk, t - 5, near), visit(Spots.kiosk, t - 1, nil), visit(Spots.garage, t, near, isDeleted: true)],
            saved: [Spots.garage]
        )
        #expect(own.map(\.visitCount) == [3, 0] && own.map(\.isWanted) == [false, true])
        #expect(own[0].photoSpot == near && own[0].lastVisitAt == t - 1 && own[1].lastVisitAt == nil && own[1].photoSpot == nil)
    }
}
