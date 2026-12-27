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
