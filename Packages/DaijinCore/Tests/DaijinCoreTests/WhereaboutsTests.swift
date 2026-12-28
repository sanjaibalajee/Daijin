import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("Which town a shop's name can mean (made-up places only)")
struct WhereaboutsTests {
    typealias Changes = JournalKeeper.Changes

    private static let stop = Kept.seed("che_1", "Sundal Stop", north: 900)
    private static let catalogue = SeedCatalogue(places: [stop])
    private static let chennai = [City.chennai.town]
    private static let pune = Town(name: "Pune", country: "IN", centre: Coordinate(latitude: 18.520, longitude: 73.855), reach: 25_000)
    /// In Hyderabad, which has no list of places.
    private static let grill = Place(
        id: .init("grill"), name: "Banjara Grill", coordinate: Coordinate(latitude: 17.4126, longitude: 78.4482), category: .restaurant,
        origin: .manual, createdAt: Fixture.date(1)
    )
    /// Fifty kilometres down the coast from Chennai: in neither town, and near enough for an evening.
    private static let shack = Coordinate(latitude: 12.6208, longitude: 80.1945)

    private func hyderabadToo() async throws -> JournalStore {
        let journal = try await JournalStore.fixture()
        try await journal.upsertPlace(Self.grill)
        return journal
    }

    // MARK: - The question itself

    private static func seen(_ sightings: [(Date, Coordinate)], homes: [Town] = []) -> Whereabouts {
        Whereabouts(sightings: sightings.map { .init(at: $0.0, spot: $0.1) }, homes: homes)
    }

    @Test("The nearest visit of that day says which town it was")
    func nearest() {
        let paid = Fixture.date(10, 13), here = Spots.mylapore, there = Self.grill.coordinate
        func answer(_ sightings: [(Date, Coordinate)], homes: [Town] = [], exact: Bool = true) -> Whereabouts.Answer {
            Self.seen(sightings, homes: homes).isIn(.chennai, at: paid, isTimeExact: exact)
        }
        #expect(answer([]) == .unknown)
        #expect(answer([], homes: Self.chennai) == .there)
        #expect(answer([], homes: [City.bengaluru.town]) == .unknown)
        #expect(answer([], homes: [City.chennai.town, City.bengaluru.town]) == .unknown, "Either may be meant")
        #expect(answer([(Fixture.date(9, 13), here)]) == .there)
        #expect(answer([(Fixture.date(12, 13), here)]) == .there)
        #expect(answer([(Fixture.date(9, 13), here), (Fixture.date(10, 20), there)], homes: Self.chennai) == .elsewhere)
        #expect(answer([(Fixture.date(10, 11), here), (Fixture.date(10, 20), there)]) == .there)
        // With only the day known, neither of that day's visits is the nearer one.
        #expect(answer([(Fixture.date(10, 11), here), (Fixture.date(10, 20), there)], exact: false) == .elsewhere)
        // Too long ago to say anything.
        #expect(answer([(Fixture.date(6, 13), there)], homes: Self.chennai) == .there)
        #expect(answer([(Fixture.date(6, 13), here)]) == .unknown)
        #expect(answer([(Fixture.date(10, 11), Self.shack)]) == .elsewhere)
    }

    @Test("A visit days away on one side doesn't take anybody from home, nor put them in a town that isn't theirs")
    func daysAway() {
        let paid = Fixture.date(10, 13), here = Spots.mylapore, there = Self.grill.coordinate
        let before = Fixture.date(8, 13), dayBefore = Fixture.date(9, 13), dayAfter = Fixture.date(11, 13), after = Fixture.date(12, 13)
        func answer(_ sightings: [(Date, Coordinate)], _ homes: [Town]) -> Whereabouts.Answer {
            Self.seen(sightings, homes: homes).isIn(.chennai, at: paid)
        }
        for one in [before, dayAfter] {
            #expect(answer([(one, there)], Self.chennai) == .there)
            #expect(answer([(one, here)], [Self.pune]) == .unknown)
            #expect(answer([(one, there)], []) == .unknown)
            #expect(answer([(one, here)], []) == .there)
            // One of two homes is theirs too.
            #expect(answer([(one, here)], Self.chennai + [Self.pune]) == .there)
        }
        for homes in [Self.chennai, [Self.pune], []] {
            #expect(answer([(before, there), (after, there)], homes) == .elsewhere)
            #expect(answer([(before, here), (after, here)], homes) == .there)
            // What was so stays so with another visit on one side.
            #expect(answer([(before, here), (dayAfter, there), (after, here)], homes) == .there)
        }
        // Gone from there the day before, with no home to have gone back to.
        #expect(answer([(before, here), (dayBefore, there)], []) == .elsewhere)
        #expect(answer([(before, here), (dayBefore, there)], Self.chennai) == .there)
    }

    @Test("Clearly elsewhere is far away within hours, or on both sides within a day")
    func clearlyAway() {
        let paid = Fixture.date(10, 13), here = Spots.mylapore, there = Self.grill.coordinate
        func isAway(_ sightings: [(Date, Coordinate)], exact: Bool = true) -> Bool {
            Self.seen(sightings).isClearlyAway(from: here, at: paid, isTimeExact: exact)
        }
        #expect(!isAway([]))
        #expect(isAway([(Fixture.date(10, 11), there)]))
        #expect(!isAway([(Fixture.date(10, 11), there)], exact: false))
        #expect(!isAway([(Fixture.date(10, 8), there)]), "Back by then")
        #expect(isAway([(Fixture.date(10, 8), there), (Fixture.date(10, 22), there)]))
        #expect(!isAway([(Fixture.date(10, 8), there), (Fixture.date(10, 22), here)]))
        #expect(!isAway([(Fixture.date(10, 11), Self.shack)]))
    }

    @Test("Without a location a starter place is only offered while nobody knows the town, and never offered elsewhere")
    func offered() async throws {
        let journal = try await hyderabadToo(), place = Self.stop.place(now: Fixture.now), now = Fixture.date(14, 13)
        #expect(try await journal.whereabouts().canBe(place, isAnswer: false, at: now) == .unknown)
        #expect(try await journal.whereabouts(homes: Self.chennai).canBe(place, isAnswer: false, at: now) == .there)
        // The user's own answer, and a place of their own, are good until they are clearly elsewhere.
        #expect(try await journal.whereabouts().canBe(place, isAnswer: true, at: now) == .there)
        try await Kept.photo(journal, now - 3_600, at: Self.grill.id)
        let away = try await journal.whereabouts(homes: Self.chennai)
        #expect(away.canBe(place, isAnswer: false, at: now) == .elsewhere)
        #expect(away.canBe(place, isAnswer: true, at: now) == .elsewhere)
        #expect(away.canBe(Spots.kiosk, isAnswer: false, at: now) == .elsewhere)
        #expect(away.canBe(Self.grill, isAnswer: false, at: now) == .there)
        // The day after nobody knows whether they are back, so it is a choice.
        #expect(away.canBe(place, isAnswer: false, at: now + 86_400) == .unknown)
    }

    // MARK: - The keeper

    @Test("A shop named like a starter place, paid at in another town, is no visit")
    func anotherTown() async throws {
        let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
        try await Kept.photo(journal, Fixture.date(14, 9), at: Self.grill.id)
        let paid = try await Kept.paid(ledger, "m1", "SUNDAL STOP", paise: 240_00, at: Fixture.date(14, 16))
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai).isEmpty)
        // It waits, unplaced, for the user.
        #expect(try await ledger.unlinkedEatingOutPayments().map(\.entryID) == [paid])
        #expect(try await journal.place(Self.stop.placeID) == nil)
    }

    @Test("Nobody knows the town: no visit, until the home or a visit says it")
    func unknownTown() async throws {
        for saysHome in [true, false] {
            let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
            let paid = try await Kept.paid(ledger, "m1", "SUNDAL STOP", paise: 240_00, at: Fixture.date(14, 16))
            #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue).isEmpty)
            if !saysHome { try await Kept.photo(journal, Fixture.date(13, 9), at: Spots.brewery.id) }
            let homes = saysHome ? Self.chennai : []
            #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: homes) == Changes(adopted: [Kept.bare(paid)]))
            #expect(try await journal.visit(Kept.bare(paid))?.placeID == Self.stop.placeID)
        }
    }

    @Test("Another home leaves the visits that are there, and a visit elsewhere takes back what was only a name")
    func takenBack() async throws {
        let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
        let paid = try await Kept.paid(ledger, "m1", "SUNDAL STOP", paise: 240_00, at: Fixture.date(14, 16))
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai) == Changes(adopted: [Kept.bare(paid)]))
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: [City.bengaluru.town]).isEmpty)
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue).isEmpty)
        try await Kept.photo(journal, Fixture.date(14, 21), at: Self.grill.id)
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai) == Changes(removed: [Kept.bare(paid)]))
    }

    @Test("A trip on Thursday leaves Monday at home, whichever is known first", arguments: [true, false])
    func tripLater(isTripFirst: Bool) async throws {
        let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
        func travel() async throws { try await Kept.photo(journal, Fixture.date(10, 12), at: Spots.garage.id) }
        if isTripFirst { try await travel() }
        let paid = try await Kept.paid(ledger, "m1", "SUNDAL STOP", paise: 240_00, at: Fixture.date(7, 13))
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai) == Changes(adopted: [Kept.bare(paid)]))
        if !isTripFirst { try await travel() }
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai).isEmpty)
    }

    @Test("Paid at home on Monday, at a shop named like one in Chennai: a photo there on Thursday doesn't bring it along")
    func namesakeAtHome() async throws {
        let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
        let paid = try await Kept.paid(ledger, "m1", "SUNDAL STOP", paise: 240_00, at: Fixture.date(7, 13))
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: [Self.pune]).isEmpty)
        try await Kept.photo(journal, Fixture.date(10, 12), at: Spots.brewery.id)
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: [Self.pune]).isEmpty)
        #expect(try await ledger.unlinkedEatingOutPayments().map(\.entryID) == [paid])
    }

    @Test("Where a tap's location put a visit it stays, also when the shop's name gets an answer in another city", arguments: [true, false])
    func answeredElsewhere(isForgotten: Bool) async throws {
        let journal = try await hyderabadToo(), ledger = try await WalletLedgerTests.store()
        let tapped = try await Kept.tap(
            ledger, journal, "t1", "₹260.00", "Sundal Stop", at: Fixture.date(14, 13), where: Self.stop.coordinate.moved(east: 40)
        )
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue) == Changes(adopted: [Kept.bare(tapped)]))
        if isForgotten { try await journal.forgetTapSpots(openedBefore: Fixture.now) }
        try await Kept.remember("Sundal Stop", at: Spots.garage, in: journal)
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue).isEmpty)
        #expect(try await journal.visit(Kept.bare(tapped))?.placeID == Self.stop.placeID)
        #expect(try await journal.ruledOutPlaces().isEmpty)
    }

    @Test("A visit from before towns were asked about stays where it is")
    func fromBefore() async throws {
        let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
        let paid = try await Kept.paid(ledger, "m1", "SUNDAL STOP", paise: 240_00, at: Fixture.date(14, 16))
        try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai)
        // As the migration leaves it.
        try await journal.writer.write { db in try db.execute(sql: "UPDATE visit SET placing = NULL") }
        try await Kept.photo(journal, Fixture.date(14, 21), at: Self.grill.id)
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue).isEmpty)
        #expect(try await journal.visit(Kept.bare(paid))?.placeID == Self.stop.placeID)
    }

    @Test("A journal from before keeps its visits, and doesn't say how they were placed")
    func migration() throws {
        let queue = try DatabaseQueue()
        try JournalSchema.migrator.migrate(queue, upTo: "ledger.known")
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO visit (id, startedAt, note, origin, audience, audienceChosen, createdAt, updatedAt)
                VALUES ('pay.a', '2026-01-02 10:00:00.000', '', 'payment', 'onlyMe', 0, '2026-01-02 10:00:00.000', '2026-01-02 10:00:00.000')
                """)
        }
        try JournalSchema.migrator.migrate(queue)
        let visits = try queue.read { db in try Visit.fetchAll(db) }
        #expect(visits.map(\.id.rawValue) == ["pay.a"] && visits.first?.placing == nil && visits.first?.isUntouched == true)
    }

    @Test("A shop the user placed is taken as before, unless they were clearly elsewhere")
    func rememberedShop() async throws {
        let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
        try await Kept.remember("Kaapi Kiosk", at: Spots.kiosk, in: journal)
        let before = try await Kept.paid(ledger, "m1", "KAAPI KIOSK", paise: 180_00, at: Fixture.date(10, 9))
        let away = try await Kept.paid(ledger, "m2", "KAAPI KIOSK", paise: 210_00, at: Fixture.date(14, 16))
        try await Kept.photo(journal, Fixture.date(14, 9), "one", at: Self.grill.id)
        try await Kept.photo(journal, Fixture.date(15, 9), "two", at: Self.grill.id)
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(before)]))
        #expect(try await ledger.unlinkedEatingOutPayments().map(\.entryID) == [away])
    }

    @Test("What a tap's location said holds after the location is forgotten")
    func forgottenLocation() async throws {
        let journal = try await hyderabadToo(), ledger = try await WalletLedgerTests.store()
        try await Kept.tap(ledger, journal, "t1", "₹250.00", "Sundal Stop", at: Fixture.date(11, 13), where: Self.grill.coordinate)
        let there = try await Kept.tap(
            ledger, journal, "t2", "₹260.00", "Sundal Stop", at: Fixture.date(14, 13), where: Self.stop.coordinate.moved(east: 40)
        )
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai) == Changes(adopted: [Kept.bare(there)]))
        #expect(try await journal.ruledOutPlaces() == [RuledOutPlace(sourceItemID: "t1", placeID: Self.stop.placeID)])

        try await journal.forgetTapSpots(openedBefore: Fixture.now)
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai).isEmpty)
        try await journal.pruneWindows(openedBefore: Fixture.now)
        // Not even photos far away on either side of it are surer than the tap was.
        try await Kept.photo(journal, Fixture.date(13, 20), "one", at: Self.grill.id)
        try await Kept.photo(journal, Fixture.date(14, 20), "two", at: Self.grill.id)
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: Self.chennai).isEmpty)
        #expect(try await journal.visit(Kept.bare(there))?.placing == .sure)

        try await journal.eraseAllRecords()
        #expect(try await journal.contents().isEmpty)
    }

    @Test("A bill named like a place in another town is still the photo's")
    func namedLikeAPlaceFarAway() async throws {
        let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
        let shot = try await Kept.photo(journal, Fixture.date(14, 13), at: Self.grill.id)
        _ = try await Kept.paid(ledger, "m1", "SUNDAL STOP", paise: 640_00, at: Fixture.date(14, 14))
        #expect(try await Kept.keep(journal, ledger, catalogue: Self.catalogue) == Changes(joined: [shot]))
    }

    // MARK: - In any order

    private enum Step: CaseIterable {
        case chennaiPhoto, coffee, hyderabadPhoto, atHome, nearPhoto, nearCoffee, away
    }

    @Test("Whatever order payments and photos arrive in, the same ones are visits", arguments: [WhereaboutsTests.chennai, [WhereaboutsTests.pune], []] as [[Town]])
    func anyOrder(homes: [Town]) async throws {
        var expected: Set<Date> = [Fixture.date(11, 9), Fixture.date(12, 9), Fixture.date(12, 18)]
        if homes == Self.chennai { expected.insert(Fixture.date(5, 13)) }
        var dice = JournalKeeperOrderTests.Dice(state: 5)
        for round in 0..<16 {
            let order = round == 0 ? Step.allCases : Step.allCases.shuffled(using: &dice)
            let journal = try await hyderabadToo(), ledger = try await LedgerStore.fixture()
            try await Kept.remember("Kaapi Kiosk", at: Spots.kiosk, in: journal)
            for step in order {
                switch step {
                case .chennaiPhoto: try await Kept.photo(journal, Fixture.date(10, 10), "one", at: Spots.brewery.id)
                case .hyderabadPhoto: try await Kept.photo(journal, Fixture.date(13, 20), "two", at: Self.grill.id)
                case .coffee: _ = try await Kept.paid(ledger, "m1", "KAAPI KIOSK", paise: 180_00, at: Fixture.date(12, 9))
                // No visit in those days, so the home says it.
                case .atHome: _ = try await Kept.paid(ledger, "m2", "SUNDAL STOP", paise: 210_00, at: Fixture.date(5, 13))
                case .nearPhoto: _ = try await Kept.paid(ledger, "m3", "SUNDAL STOP", paise: 320_00, at: Fixture.date(11, 9))
                case .nearCoffee: _ = try await Kept.paid(ledger, "m4", "SUNDAL STOP", paise: 430_00, at: Fixture.date(12, 18))
                // Eight hours before the photo in Hyderabad.
                case .away: _ = try await Kept.paid(ledger, "m5", "SUNDAL STOP", paise: 540_00, at: Fixture.date(13, 12))
                }
                try await Kept.keep(journal, ledger, catalogue: Self.catalogue, homes: homes, "after \(step) in \(order)")
            }
            let made = Set(try await journal.visits().filter(\.isAdopted).map(\.startedAt))
            #expect(made == expected, "in \(order)")
        }
    }
}
