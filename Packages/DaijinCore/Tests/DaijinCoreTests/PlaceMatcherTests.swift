import Foundation
import Testing
@testable import DaijinCore

@Suite("Which place a payment or a photo belongs to (made-up places only)")
struct PlaceMatcherTests {
    private let kiosk = PlaceCandidate(Spots.kiosk)
    /// Twelve metres from the kiosk.
    private let tiffin = PlaceCandidate(Spots.tiffin, altNames: ["Mango Tree Hospitality"])
    private let brewery = PlaceCandidate(Spots.brewery)
    private let garage = PlaceCandidate(Spots.garage)
    private var all: [PlaceCandidate] { [kiosk, tiffin, brewery, garage] }

    private func fix(_ coordinate: Coordinate, accuracy: Double = 15) -> PlaceMatcher.Fix {
        PlaceMatcher.Fix(coordinate: coordinate, accuracy: accuracy)
    }

    private func match(
        at fix: PlaceMatcher.Fix? = nil, _ shop: String? = nil, among candidates: [PlaceCandidate]? = nil, remembered: RememberedShops = [:]
    ) -> PlaceMatch {
        PlaceMatcher.match(fix: fix, shopName: shop, candidates: candidates ?? all, remembered: remembered)
    }

    // MARK: - Names

    @Test("A name cut short by the bank still finds its place", arguments: [
        ("MANGO TREE ", "tiffin"), ("MANGO TREE T", "tiffin"), ("Mango Tree Tiffin Room", "tiffin"), ("MANGOTREETI", "tiffin"),
        ("KAAPI KIOSK", "kiosk"), ("KAAPI KIOS", "kiosk"), ("Kaapi Kiosk Pvt Ltd", "kiosk"), ("RAZ*Kaapi Kiosk 004211", "kiosk"),
        ("HOP YARD BR", "brewery"), ("Lakeside Burger", "garage"), ("Mango Tree Hospitality LLP", "tiffin"),
    ])
    func cutNames(shop: String, place: String) {
        #expect(match(shop) == .winner(.init(place)), "\(shop)")
    }

    @Test("A name that fits nothing, or fits by a common word only, finds nothing", arguments: [
        "SRI VELAN ENTERPRISES", "Tiffin Room", "The Coffee House", "Bar", "", "12345678", "Razorpay",
    ])
    func unknownNames(shop: String) {
        #expect(match(shop) == PlaceMatch.none, "\(shop)")
    }

    @Test("A name two places share is a question, not a guess")
    func sharedName() {
        let other = PlaceCandidate(Place(
            id: .init("kiosk-2"), name: "Kaapi Kiosk", coordinate: Spots.mylapore.moved(north: 4_000), category: .cafe, origin: .manual, createdAt: Fixture.now
        ))
        #expect(match("KAAPI KIOSK", among: all + [other]) == .choices([.init("kiosk"), .init("kiosk-2")]))
        // Standing at one of them settles it.
        #expect(match(at: fix(other.place.coordinate.moved(east: 5)), "KAAPI KIOSK", among: all + [other]) == .winner(.init("kiosk-2")))
    }

    @Test("How alike two names are", arguments: [
        ("Kaapi Kiosk", 1.0, 1.0), ("KAAPI KIOS", 1.0, 1.0), ("MANGO TREE ", 0.9, 0.95), ("Mango", 0.75, 0.85), ("Kaapi Corner", 0.6, 0.7),
        ("SRI VELAN ENTERPRISES", 0, 0), ("Tiffin Room", 0, 0),
    ])
    func likeness(shop: String, low: Double, high: Double) {
        let found = max(PlaceMatcher.nameLikeness(shop, to: kiosk), PlaceMatcher.nameLikeness(shop, to: tiffin))
        #expect((low...high).contains(found), "\(shop): \(found)")
    }

    // MARK: - Location

    @Test("A company's name says nothing, so standing at the door decides")
    func legalEntityName() {
        // The café's nearest neighbour is far enough to rule out.
        let candidates = [kiosk, brewery, garage]
        let door = fix(Spots.mylapore.moved(north: 8))
        #expect(match(at: door, "SRI VELAN ENTERPRISES", among: candidates) == .winner(.init("kiosk")))
        #expect(match(at: door, nil, among: candidates) == .winner(.init("kiosk")))
        #expect(match(at: door, "", among: candidates) == .winner(.init("kiosk")))
    }

    @Test("Two places next door are offered, nearest first, and never guessed")
    func nextDoor() {
        let between = fix(Spots.mylapore.moved(east: 4))
        #expect(match(at: between) == .choices([.init("kiosk"), .init("tiffin")]))
        #expect(match(at: between, "SRI VELAN ENTERPRISES") == .choices([.init("kiosk"), .init("tiffin")]))
        #expect(match(at: fix(Spots.mylapore.moved(east: 9))) == .choices([.init("tiffin"), .init("kiosk")]))
        // Even right at one of the two doors.
        #expect(match(at: fix(Spots.mylapore, accuracy: 5)) == .choices([.init("kiosk"), .init("tiffin")]))
    }

    @Test("Next door, the shop's name tells them apart")
    func nextDoorWithName() {
        let between = fix(Spots.mylapore.moved(east: 4))
        #expect(match(at: between, "MANGO TREE ") == .winner(.init("tiffin")))
        #expect(match(at: between, "KAAPI KIOSK") == .winner(.init("kiosk")))
    }

    @Test("At most three places are offered")
    func threeChoices() {
        let row = (0..<6).map { index in
            PlaceCandidate(Place(
                id: .init("stall-\(index)"), name: "Stall \(index)", coordinate: Spots.mylapore.moved(east: Double(index) * 6), category: .other,
                origin: .manual, createdAt: Fixture.now
            ))
        }
        #expect(match(at: fix(Spots.mylapore), among: row) == .choices([.init("stall-0"), .init("stall-1"), .init("stall-2")]))
    }

    @Test("A rough fix makes Daijin ask where a sharp one would not")
    func accuracy() {
        let near = PlaceCandidate(Spots.kiosk)
        let down = PlaceCandidate(Place(
            id: .init("down"), name: "Down The Road", coordinate: Spots.mylapore.moved(north: 180), category: .other, origin: .manual, createdAt: Fixture.now
        ))
        #expect(match(at: fix(Spots.mylapore.moved(north: 5), accuracy: 10), among: [near, down]) == .winner(.init("kiosk")))
        #expect(match(at: fix(Spots.mylapore.moved(north: 5), accuracy: 400), among: [near, down]) == .choices([.init("kiosk"), .init("down")]))
        #expect(PlaceMatcher.closeness(0, accuracy: 10) == 1)
        #expect(PlaceMatcher.closeness(90, accuracy: 10) < PlaceMatcher.closeness(90, accuracy: 100))
    }

    @Test("With a fix, a place far from it is not where the user is, whatever it is called")
    func farAway() {
        let inBengaluru = fix(Spots.garage.coordinate.moved(north: 10))
        #expect(match(at: inBengaluru, "KAAPI KIOSK") == .winner(.init("garage")))
        #expect(match(at: inBengaluru, "KAAPI KIOSK", among: [kiosk, tiffin, brewery]) == PlaceMatch.none)
        #expect(match(at: fix(Spots.mylapore.moved(north: 2_000))) == PlaceMatch.none)
    }

    // MARK: - No evidence

    @Test("Without a location or a name there is nothing to go on")
    func nothingKnown() {
        #expect(match() == PlaceMatch.none)
        #expect(match(at: fix(Spots.mylapore), "KAAPI KIOSK", among: []) == PlaceMatch.none)
    }

    // MARK: - Shut places

    @Test("A place that has shut is never where somebody is now, also when it was the answer before")
    func shut() {
        var place = Spots.tiffin
        place.closedAt = Date(timeIntervalSince1970: 0)
        let candidates = [kiosk, PlaceCandidate(place, altNames: ["Mango Tree Hospitality"]), brewery, garage]
        let answers: RememberedShops = [MerchantIdentity(name: "SRI VELAN ENTERPRISES").key: Spots.tiffin.id]
        #expect(match("MANGO TREE TIFFIN", among: candidates) != .winner(place.id))
        #expect(match("SRI VELAN ENTERPRISES", among: candidates, remembered: answers) != .winner(place.id))
        #expect(match(at: fix(Spots.mylapore), among: candidates) == .winner(Spots.kiosk.id))
    }

    // MARK: - Remembered answers

    @Test("A shop the user placed before is that place again")
    func remembered() {
        let key = MerchantIdentity(name: "SRI VELAN ENTERPRISES").key
        let answers: RememberedShops = [key: Spots.tiffin.id]
        #expect(match("Sri Velan Enterprises Pvt Ltd", remembered: answers) == .winner(.init("tiffin")))
        // Even next door to another place, and without the place among the candidates.
        #expect(match(at: fix(Spots.mylapore), "SRI VELAN ENTERPRISES", remembered: answers) == .winner(.init("tiffin")))
        #expect(match("SRI VELAN ENTERPRISES", among: [], remembered: answers) == .winner(.init("tiffin")))
        #expect(match("SRI VELAN TRADERS", remembered: answers) == PlaceMatch.none)
    }

    @Test("A remembered answer holds only near the place it was about")
    func rememberedElsewhere() {
        let answers: RememberedShops = [MerchantIdentity(name: "SRI VELAN ENTERPRISES").key: Spots.tiffin.id]
        // The same company runs a brewery across town.
        let atBrewery = fix(Spots.brewery.coordinate.moved(east: 6))
        #expect(match(at: atBrewery, "SRI VELAN ENTERPRISES", remembered: answers) == .winner(.init("brewery")))
        // A payment gateway stands for many shops, so nothing is remembered for it.
        #expect(match("Razorpay", remembered: [MerchantIdentity(name: "Razorpay").key: Spots.kiosk.id]) == PlaceMatch.none)
    }

    @Test("Without a location, an answer is used only when it can mean one place")
    func rememberedBranches() {
        func outlet(_ id: String, _ coordinate: Coordinate, isChain: Bool = false) -> PlaceCandidate {
            PlaceCandidate(
                Place(id: .init(id), name: "Filter House", coordinate: coordinate, category: .cafe, origin: .manual, createdAt: Fixture.now), isChain: isChain
            )
        }
        let adyar = outlet("fh-adyar", Spots.brewery.coordinate.moved(north: 60))
        let mylapore = outlet("fh-mylapore", Spots.mylapore.moved(north: 400))
        let key = MerchantIdentity(name: "FILTER HOUSE").key
        let one: RememberedShops = [key: adyar.id]
        #expect(match("FILTER HOUSE", among: [adyar], remembered: one) == .winner(adyar.id))

        // The user has been to two branches: the name alone says neither.
        let both: RememberedShops = [key: adyar.id, key: mylapore.id]
        #expect(match("FILTER HOUSE", among: all + [adyar, mylapore], remembered: both) == .choices([adyar.id, mylapore.id]))
        // Standing near one of them does.
        let nearMylapore = fix(mylapore.place.coordinate.moved(east: 10))
        #expect(match(at: nearMylapore, "FILTER HOUSE", among: all + [adyar, mylapore], remembered: both) == .winner(mylapore.id))
        #expect(match(at: fix(adyar.place.coordinate), "FILTER HOUSE", among: all + [adyar, mylapore], remembered: both) == .winner(adyar.id))

        // One answer, and another outlet by that name on the map: a question again.
        #expect(match("FILTER HOUSE", among: [adyar, mylapore], remembered: one) == .choices([adyar.id, mylapore.id]))
        // One answer about a place known to be one of several branches.
        let branch = outlet("fh-adyar", adyar.place.coordinate, isChain: true)
        #expect(match("FILTER HOUSE", among: [branch], remembered: one) == .choices([branch.id]))
        #expect(match("FILTER HOUSE", among: [branch]) == .choices([branch.id]), "A chain's name never picks the branch")
        #expect(match(at: fix(branch.place.coordinate.moved(east: 5)), "FILTER HOUSE", among: [branch], remembered: one) == .winner(branch.id))
    }

    // MARK: - What a fix can tell

    @Test("A fix this rough can't tell two outlets apart, so both are offered and neither is taken")
    func insideTheCircle() {
        func place(_ id: String, _ name: String, north: Double) -> PlaceCandidate {
            PlaceCandidate(Place(id: .init(id), name: name, coordinate: Spots.mylapore.moved(north: north), category: .cafe, origin: .manual, createdAt: Fixture.now))
        }
        let near = place("a", "Filter House", north: 8), twin = place("b", "Filter House", north: -45)
        let rough = fix(Spots.mylapore, accuracy: 40)
        #expect(match(at: rough, among: [near, twin]) == .choices([near.id, twin.id]))
        #expect(match(at: rough, "FILTER HOUSE", among: [near, twin]) == .choices([near.id, twin.id]))
        #expect(match(at: rough, "SRI VELAN ENTERPRISES", among: [near, twin]) == .choices([near.id, twin.id]))

        // Unless the shop's name is one of theirs and not the other's.
        let other = place("c", "Mango Tree Tiffin Room", north: -45)
        #expect(match(at: rough, "FILTER HOUSE", among: [near, other]) == .winner(near.id))
        #expect(match(at: rough, "MANGO TREE ", among: [near, other]) == .winner(other.id))
        #expect(match(at: rough, "SRI VELAN ENTERPRISES", among: [near, other]) == .choices([near.id, other.id]))

        // A sharp fix does tell them apart.
        #expect(match(at: fix(Spots.mylapore, accuracy: 10), among: [near, twin]) == .winner(near.id))
        #expect(fix(Spots.mylapore, accuracy: 40).circle == 60 && fix(Spots.mylapore, accuracy: 5).circle == 20)
    }

    @Test("A fix that Core Location couldn't make is no fix")
    func invalidFix() {
        let candidates = [kiosk, brewery, garage]
        let answers: RememberedShops = [MerchantIdentity(name: "SRI VELAN ENTERPRISES").key: Spots.brewery.id]
        for accuracy in [-1.0, -65, .nan, .infinity] {
            let door = PlaceMatcher.Fix(coordinate: Spots.mylapore.moved(north: 8), accuracy: accuracy)
            #expect(!door.isUsable, "\(accuracy)")
            // Read as sharp, it would put the user at the kiosk's door.
            #expect(match(at: door, nil, among: candidates) == PlaceMatch.none, "\(accuracy)")
            #expect(match(at: door, "SRI VELAN ENTERPRISES", among: candidates) == PlaceMatch.none, "\(accuracy)")
            #expect(match(at: door, "HOP YARD BR", among: candidates) == match("HOP YARD BR", among: candidates), "\(accuracy)")
            #expect(match(at: door, "SRI VELAN ENTERPRISES", among: candidates, remembered: answers) == .winner(.init("brewery")), "\(accuracy)")
            let window = CaptureWindow(sourceItemID: "t", openedAt: Fixture.now, coordinate: Spots.mylapore, accuracy: accuracy)
            #expect(window.fix == nil, "\(accuracy)")
        }
        #expect(CaptureWindow(sourceItemID: "t", openedAt: Fixture.now, coordinate: Spots.mylapore).fix?.accuracy == 65)
        #expect(PlaceMatcher.Fix(coordinate: Coordinate(latitude: 123, longitude: 80), accuracy: 10).isUsable == false)
    }

    // MARK: - Shape

    @Test("The same evidence gives the same answer, in whatever order the places come")
    func deterministic() {
        let between = fix(Spots.mylapore.moved(east: 6))
        let expected = match(at: between)
        for _ in 0..<20 {
            #expect(match(at: between, among: all.shuffled()) == expected)
        }
        // Exactly as near: the identifier decides, not chance.
        let twin = PlaceCandidate(Place(id: .init("a-twin"), name: "Twin", coordinate: Spots.mylapore, category: .cafe, origin: .manual, createdAt: Fixture.now))
        #expect(match(at: fix(Spots.mylapore), among: [kiosk, twin]) == .choices([.init("a-twin"), .init("kiosk")]))
        #expect(match(at: fix(Spots.mylapore), among: [twin, kiosk]) == .choices([.init("a-twin"), .init("kiosk")]))
    }

    @Test("A word for the kind of place adds a little for a place of that kind")
    func categoryBonus() {
        #expect(PlaceMatcher.categories(hintedBy: "HOP YARD BREW") == [.brewery])
        #expect(PlaceMatcher.categories(hintedBy: "Sri Velan Enterprises").isEmpty)
        let plain = PlaceMatcher.score(distance: 40, accuracy: 15, likeness: 0)
        #expect(PlaceMatcher.score(distance: 40, accuracy: 15, likeness: 0, isKindNamed: true) > plain)
        #expect(PlaceMatcher.score(distance: nil, accuracy: nil, likeness: 0, isKindNamed: true) == 0, "A kind alone names no place")
        #expect(PlaceMatcher.score(distance: 0, accuracy: 5, likeness: 1, isKindNamed: true) <= 1)
        // Forty metres from both: the brewery is the likelier "Velan Brewpub".
        let cafe = PlaceCandidate(Place(id: .init("cafe"), name: "Corner Cafe", coordinate: Spots.brewery.coordinate.moved(east: 80), category: .cafe, origin: .manual, createdAt: Fixture.now))
        let midway = fix(Spots.brewery.coordinate.moved(east: 40))
        #expect(match(at: midway, "VELAN BREWPUB", among: [cafe, brewery]) == .choices([.init("brewery"), .init("cafe")]))
        guard case .choices(let offered) = match(at: midway, "SRI VELAN ENTERPRISES", among: [cafe, brewery]) else {
            Issue.record("A name that says nothing leaves two places as near as each other")
            return
        }
        #expect(Set(offered) == [.init("brewery"), .init("cafe")])
        #expect(match(at: midway, "VELAN CAFE", among: [cafe, brewery]) == .choices([.init("cafe"), .init("brewery")]))
    }
}
