import Foundation
import GRDB
import Testing
@testable import DaijinCore

/// What the keeper's tests have in common.
enum Kept {
    static func bare(_ entry: LedgerEntry.ID) -> Visit.ID { .init("pay.\(entry.rawValue)") }

    static func live(_ journal: JournalStore) async throws -> Set<Visit.ID> {
        Set(try await journal.visits().map(\.id))
    }

    static func links(_ ledger: LedgerStore) async throws -> [Visit.ID: LedgerEntry.ID] {
        Dictionary(uniqueKeysWithValues: try await ledger.visitLinks().map { ($0.visitID, $0.entryID) })
    }

    static func eatingOut(_ entry: LedgerEntry.ID, in ledger: LedgerStore) async throws {
        _ = try await ledger.categorize(entry, as: SpendingCategory.cafes, scope: .justThisOne, now: Fixture.now)
    }

    /// A payment as the bank's SMS reports it, filed under eating out whatever its name.
    static func paid(
        _ ledger: LedgerStore, _ item: String, _ shop: String, paise: Int64, account: Account.ID = Fixture.card.id, at date: Date,
        exact: Bool = true, eatingOut: Bool = true
    ) async throws -> LedgerEntry.ID {
        guard case .created(let id) = try await ledger.ingest(
            MatchingTests.candidate(item, source: .sms, paise: -paise, merchant: shop, account: account, at: date, exact: exact)
        ) else { throw LedgerError.entryNotFound }
        if eatingOut { try await Self.eatingOut(id, in: ledger) }
        return id
    }

    /// The same, typed by hand: the day is known, the hour is not.
    @discardableResult
    static func typed(_ ledger: LedgerStore, _ shop: String, paise: Int64 = 180_00, at date: Date) async throws -> LedgerEntry.ID {
        try await ledger.add(paise: paise, merchant: shop, category: SpendingCategory.cafes, at: date)
    }

    /// An Apple Pay tap at a place to eat, and the capture window it opens.
    @discardableResult
    static func tap(
        _ ledger: LedgerStore, _ journal: JournalStore, _ item: String, _ amount: String, _ shop: String, at date: Date,
        where coordinate: Coordinate? = nil
    ) async throws -> LedgerEntry.ID {
        guard case .created(let id) = try await ledger.record(WalletLedgerTests.tap(item, amount, shop, at: date)) else {
            throw LedgerError.entryNotFound
        }
        try await eatingOut(id, in: ledger)
        try await journal.openWindow(CaptureWindow(
            sourceItemID: item, openedAt: date, coordinate: coordinate, accuracy: coordinate == nil ? nil : 20,
            merchantKey: MerchantIdentity(name: shop).key
        ), now: date)
        return id
    }

    @discardableResult
    static func photo(
        _ journal: JournalStore, _ date: Date, _ id: String = "shot", at place: Place.ID? = Spots.tiffin.id, window: String? = nil
    ) async throws -> Visit.ID {
        try await journal.addVisit(
            id: .init(id), at: place, startedAt: date, origin: .photo, moment: Spots.photo(id, at: date), window: window, now: date
        ).id
    }

    static func remember(_ shop: String, at place: Place, in journal: JournalStore) async throws {
        #expect(try await journal.rememberShop(MerchantIdentity(name: shop).key, at: place.id, now: Fixture.now))
    }

    /// Runs the keeper, and checks that one call was enough.
    @discardableResult
    static func keep(
        _ journal: JournalStore, _ ledger: LedgerStore, catalogue: SeedCatalogue = .empty, homes: [Town] = [], now: Date = Fixture.now,
        _ label: @autoclosure () -> String = ""
    ) async throws -> JournalKeeper.Changes {
        let changes = try await JournalKeeper.run(journal: journal, ledger: ledger, catalogue: catalogue, homes: homes, now: now)
        let again = try await JournalKeeper.run(journal: journal, ledger: ledger, catalogue: catalogue, homes: homes, now: now)
        #expect(again.isEmpty, "a second run changed something \(label())")
        return changes
    }

    static func seed(_ id: String, _ name: String, north: Double, city: City = .chennai, isChain: Bool = false) -> SeedPlace {
        SeedPlace(
            id: id, name: name, category: .restaurant,
            coordinate: (city == .chennai ? Spots.mylapore : Spots.garage.coordinate).moved(north: north),
            neighbourhood: city == .chennai ? "Mylapore" : "Indiranagar", isChain: isChain, city: city
        )
    }
}

@Suite("What the keeper decides by itself, and what it leaves to the user (made-up places only)")
struct JournalKeeperRulesTests {
    typealias Changes = JournalKeeper.Changes

    private static let lunch = Fixture.date(15, 13)

    // MARK: - By the clock

    @Test("A photo is not joined by the clock while anything else was paid for in those hours, and the user can say which it was")
    func anotherPayment() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let shot = try await Kept.photo(journal, Self.lunch)
        let bill = try await Kept.paid(ledger, "m1", "HILL VIEW RESTAURANT", paise: 640_00, at: Self.lunch + 40 * 60)
        // A bill of no category yet, an hour later. Either could be the lunch.
        let other = try await Kept.paid(ledger, "m2", "SRI VELAN ENTERPRISES", paise: 1_200_00, at: Self.lunch + 70 * 60, eatingOut: false)
        #expect(try await Kept.keep(journal, ledger).isEmpty)
        #expect(try await ledger.visitLinks().isEmpty)

        var offered = try await JournalKeeper.paymentsThatMayBelong(to: shot, journal: journal, ledger: ledger)
        #expect(offered.map(\.entryID) == [bill, other])
        #expect(offered.map(\.spent.confirmed) == [.inr(paise: 640_00), .inr(paise: 1_200_00)])
        #expect(offered.map(\.merchantName) == ["HILL VIEW RESTAURANT", "SRI VELAN ENTERPRISES"])
        #expect(offered.allSatisfy { $0.isTimeExact && $0.linkedVisitID == nil })

        // The user's word stays, and is shown as the choice made.
        try await JournalKeeper.link(shot, to: other, journal: journal, ledger: ledger, now: Fixture.now)
        #expect(try await Kept.links(ledger) == [shot: other])
        #expect(try await journal.visit(shot)?.pairing == .settled)
        #expect(try await Kept.keep(journal, ledger).isEmpty)
        offered = try await JournalKeeper.paymentsThatMayBelong(to: shot, journal: journal, ledger: ledger)
        #expect(offered.map(\.linkedVisitID) == [nil, shot])
        #expect(try await ledger.visitSpending(for: [shot]).confirmed == .inr(paise: 1_200_00))

        // "Not this one": the keeper doesn't look for another, even once only one is left.
        try await JournalKeeper.unlink(shot, journal: journal, ledger: ledger)
        _ = try await ledger.delete(other)
        #expect(try await Kept.keep(journal, ledger).isEmpty)
        #expect(try await ledger.visitLinks().isEmpty)
        #expect(try await JournalKeeper.paymentsThatMayBelong(to: shot, journal: journal, ledger: ledger).map(\.entryID) == [bill])
        await #expect(throws: JournalError.visitNotFound) {
            try await JournalKeeper.paymentsThatMayBelong(to: .init("nowhere"), journal: journal, ledger: ledger)
        }
    }

    @Test("A bill named like another place is not this photo's, though it may be a photo's whose place isn't known", arguments: [true, false])
    func namedLikeAnotherPlace(isPlaceKnown: Bool) async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let shot = try await Kept.photo(journal, Self.lunch, at: isPlaceKnown ? Spots.tiffin.id : nil)
        // A beer down the road, within the three hours and the only payment in them.
        let beer = try await Kept.paid(ledger, "m1", "HOP YARD BREWING", paise: 450_00, at: Self.lunch + 3_600)
        #expect(try await Kept.keep(journal, ledger) == (isPlaceKnown ? Changes() : Changes(joined: [shot])))
        #expect(try await Kept.links(ledger) == (isPlaceKnown ? [:] : [shot: beer]))
        // Either way it is there for the user to pick.
        #expect(try await JournalKeeper.paymentsThatMayBelong(to: shot, journal: journal, ledger: ledger).map(\.entryID) == [beer])
    }

    @Test("A coffee at a shop the user placed elsewhere is a visit there, not the bill for a lunch photographed before it")
    func rememberedElsewhere() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let shot = try await Kept.photo(journal, Self.lunch)
        let coffee = try await Kept.paid(ledger, "m1", "LAKESIDE CAFE", paise: 220_00, at: Self.lunch + 3_600)
        try await Kept.remember("Lakeside Cafe", at: Spots.kiosk, in: journal)
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(coffee)]))
        #expect(try await Kept.links(ledger) == [Kept.bare(coffee): coffee])
        #expect(try await journal.visit(Kept.bare(coffee))?.placeID == Spots.kiosk.id)
        #expect(try await ledger.visitSpending(for: [shot]) == .zero)
    }

    @Test("A message stamped with when it arrived, about a payment known only by its day, never joins by the clock")
    func arrivalStamped() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let shot = try await Kept.photo(journal, Self.lunch)
        let arrived = Self.lunch + 40 * 60
        guard case .created(let bill) = try await ledger.ingest(ObservationCandidate(
            source: .email, transport: .gmail, sourceScope: "mailbox", sourceItemID: "m1", accountID: Fixture.card.id,
            amount: .inr(paise: -640_00), merchantText: "HILL VIEW RESTAURANT", status: .confirmed,
            eventAt: arrived, isEventTimeExact: false, receivedAt: arrived, parserVersion: "test/1"
        )) else { Issue.record(); return }
        try await Kept.eatingOut(bill, in: ledger)

        #expect(try await ledger.unlinkedEatingOutPayments().map(\.isTimeExact) == [false])
        #expect(try await Kept.keep(journal, ledger).isEmpty)
        #expect(try await ledger.visitLinks().isEmpty)
        let offered = try await JournalKeeper.paymentsThatMayBelong(to: shot, journal: journal, ledger: ledger)
        #expect(offered.map(\.entryID) == [bill] && offered.first?.isTimeExact == false)
    }

    // MARK: - Shops the user placed

    @Test("A remembered shop places a payment only where the answer can mean one place")
    func rememberedShops() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let near = Kept.seed("che_1", "Idli Junction", north: 900, isChain: true)
        let far = Kept.seed("che_2", "Idli Junction", north: 5_400, isChain: true)
        let catalogue = SeedCatalogue(places: [near, far])
        try await journal.upsertPlace(near.place(now: Fixture.now))

        // One answer for a shop with one place: every payment there is a visit.
        try await Kept.remember("Hill View Mess", at: Spots.brewery, in: journal)
        let mess = try await Kept.typed(ledger, "Hill View Mess", paise: 150_00, at: Fixture.date(10, 13))
        // Unless the tap says it was paid somewhere else.
        let messElsewhere = try await Kept.tap(ledger, journal, "t1", "₹160.00", "Hill View Mess", at: Fixture.date(11, 13), where: Spots.mylapore)

        // Two answers: only a location can tell them apart.
        try await Kept.remember("Lakeside Cafe", at: Spots.kiosk, in: journal)
        try await Kept.remember("Lakeside Cafe", at: Spots.garage, in: journal)
        let either = try await Kept.typed(ledger, "Lakeside Cafe", paise: 220_00, at: Fixture.date(12, 9))
        let atGarage = try await Kept.tap(
            ledger, journal, "t2", "₹230.00", "Lakeside Cafe", at: Fixture.date(12, 18), where: Spots.garage.coordinate.moved(north: 30)
        )
        let atNeither = try await Kept.tap(ledger, journal, "t3", "₹240.00", "Lakeside Cafe", at: Fixture.date(13, 18), where: Spots.brewery.coordinate)

        // A chain: the answer given at one branch is not an answer for the next.
        #expect(try await journal.rememberShop(MerchantIdentity(name: "Idli Junction").key, at: near.placeID, now: Fixture.now))
        let anyBranch = try await Kept.typed(ledger, "Idli Junction", paise: 120_00, at: Fixture.date(14, 9))
        let thisBranch = try await Kept.tap(
            ledger, journal, "t4", "₹125.00", "Idli Junction", at: Fixture.date(14, 13), where: near.coordinate.moved(east: 20)
        )
        let otherBranch = try await Kept.tap(ledger, journal, "t5", "₹130.00", "Idli Junction", at: Fixture.date(14, 19), where: far.coordinate)

        // An answer kept for a gateway before they were refused means many shops.
        let gateway = MerchantIdentity(name: "Razorpay").key
        try await journal.writer.write { db in try ShopPlace(merchantKey: gateway, placeID: Spots.kiosk.id, answeredAt: Fixture.now).save(db) }
        let through = try await Kept.typed(ledger, "Razorpay", paise: 300_00, at: Fixture.date(9, 13))

        let changes = try await Kept.keep(journal, ledger, catalogue: catalogue)
        #expect(Set(changes.adopted) == [Kept.bare(mess), Kept.bare(atGarage), Kept.bare(thisBranch)])
        #expect(changes.adopted.count == 3 && changes == Changes(adopted: changes.adopted))
        #expect(try await journal.visit(Kept.bare(mess))?.placeID == Spots.brewery.id)
        #expect(try await journal.visit(Kept.bare(atGarage))?.placeID == Spots.garage.id)
        #expect(try await journal.visit(Kept.bare(thisBranch))?.placeID == near.placeID)
        // The rest wait, unplaced, for the user.
        #expect(Set(try await ledger.unlinkedEatingOutPayments().map(\.entryID)) == [messElsewhere, either, atNeither, anyBranch, otherBranch, through])
    }

    @Test("A starter place is taken on by its name only when the name can mean nothing else")
    func starters() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let stop = Kept.seed("che_1", "Sundal Stop", north: 900)
        let catalogue = SeedCatalogue(places: [
            stop, Kept.seed("che_2", "The Kitchen", north: 1_800), Kept.seed("che_3", "Ammi", north: 2_700),
            Kept.seed("che_4", "Blue Lantern House", north: 3_600), Kept.seed("blr_1", "Blue Lantern House", north: 400, city: .bengaluru),
            Kept.seed("che_5", "Mango Tree Tiffin Room", north: 6_000),
        ])
        // The whole name, whatever the company calls itself after it.
        let whole = try await Kept.typed(ledger, "Sundal Stop Pvt Ltd", paise: 240_00, at: Fixture.date(10, 13))
        // A word of it, a name every town has, a name too short to tell, a name
        // in both cities, and one the user already has a place by.
        try await Kept.typed(ledger, "Sundal", paise: 60_00, at: Fixture.date(10, 16))
        try await Kept.typed(ledger, "The Kitchen", paise: 310_00, at: Fixture.date(11, 13))
        try await Kept.typed(ledger, "Ammi", paise: 90_00, at: Fixture.date(11, 16))
        try await Kept.typed(ledger, "Blue Lantern House", paise: 900_00, at: Fixture.date(12, 13))
        try await Kept.typed(ledger, "Mango Tree Tiffin Room", paise: 640_00, at: Fixture.date(12, 16))
        // Paid in another city, and paid round the corner.
        try await Kept.tap(ledger, journal, "t1", "₹250.00", "Sundal Stop", at: Fixture.date(13, 13), where: Spots.garage.coordinate)
        let there = try await Kept.tap(ledger, journal, "t2", "₹260.00", "Sundal Stop", at: Fixture.date(14, 13), where: stop.coordinate.moved(east: 40))

        let changes = try await Kept.keep(journal, ledger, catalogue: catalogue, homes: [City.chennai.town])
        #expect(changes == Changes(adopted: [Kept.bare(whole), Kept.bare(there)]))
        #expect(try await journal.visit(Kept.bare(whole))?.placeID == stop.placeID)
        #expect(try await journal.visit(Kept.bare(there))?.placeID == stop.placeID)
        #expect(try await journal.places().count == 5)
        #expect(try await ledger.unlinkedEatingOutPayments().count == 6)
    }

    // MARK: - Visits made from a payment alone

    @Test("A payment deleted and typed again is one visit, and a row the user wrote on moves to it")
    func typedAgain() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        try await Kept.remember("Kaapi Kiosk", at: Spots.kiosk, in: journal)
        let coffee = try await Kept.typed(ledger, "Kaapi Kiosk", at: Fixture.date(14, 9))
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(coffee)]))

        _ = try await ledger.delete(coffee)
        let again = try await Kept.typed(ledger, "Kaapi Kiosk", at: Fixture.date(14, 9))
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(again)], removed: [Kept.bare(coffee)]))
        #expect(try await Kept.links(ledger) == [Kept.bare(again): again])
        #expect(try await Kept.live(journal) == [Kept.bare(again)])

        // Written on, the row is the user's: it stays, and stands for the payment typed a third time.
        try await journal.setNote("Filter coffee", for: Kept.bare(again), now: Fixture.now + 60)
        _ = try await ledger.delete(again)
        #expect(try await Kept.keep(journal, ledger).isEmpty)
        #expect(try await Kept.live(journal) == [Kept.bare(again)])
        let third = try await Kept.typed(ledger, "Kaapi Kiosk", at: Fixture.date(14, 9))
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(again)]))
        #expect(try await Kept.links(ledger) == [Kept.bare(again): third])
        #expect(try await journal.visits().map(\.note) == ["Filter coffee"])
    }

    @Test("Two payments at one shop on one day are two visits after one run, and an old unpaid photo there is in nobody's way")
    func twoInADay() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        try await Kept.remember("Kaapi Kiosk", at: Spots.kiosk, in: journal)
        try await Kept.photo(journal, Fixture.date(9, 13), "old", at: Spots.kiosk.id)
        let morning = try await Kept.typed(ledger, "Kaapi Kiosk", paise: 180_00, at: Fixture.date(15, 9))
        let evening = try await Kept.typed(ledger, "Kaapi Kiosk", paise: 220_00, at: Fixture.date(15, 18))
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(morning), Kept.bare(evening)]))
        let page = try #require(try await journal.placePage(Spots.kiosk.id))
        #expect(page.visits.count == 3)
        #expect(try await ledger.visitSpending(for: page.visitIDs) == SpendingTotal(confirmed: .inr(paise: 400_00), awaiting: .zero))
    }

    @Test("A visit made from a payment alone goes when the payment turns out to be no visit")
    func noVisitAfterAll() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let paidAt = Fixture.date(15, 13)
        try await Kept.remember("Lakeside Cafe", at: Spots.kiosk, in: journal)
        try await Kept.remember("Mango Tree Tiffin Room", at: Spots.tiffin, in: journal)
        try await Kept.remember("Hop Yard Brewing", at: Spots.brewery, in: journal)
        let transfer = try await Kept.typed(ledger, "Hop Yard Brewing", paise: 900_00, at: Fixture.date(13, 20))
        let delivery = try await Kept.typed(ledger, "Mango Tree Tiffin Room", paise: 640_00, at: Fixture.date(14, 13))
        let tapped = try await Kept.tap(ledger, journal, "t1", "₹180.00", "Lakeside Cafe", at: paidAt)
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(transfer), Kept.bare(delivery), Kept.bare(tapped)]))

        // The card was declined, and the bank account paid instead.
        try await ledger.ingest(MatchingTests.candidate("d1", paise: -180_00, merchant: "Lakeside Cafe", status: .failed, at: paidAt + 60))
        #expect(try await ledger.entry(tapped).lifecycle == .failed)
        let retry = try await Kept.paid(ledger, "r1", "LAKESIDE CAFE", paise: 180_00, account: Fixture.bank.id, at: paidAt + 180)
        #expect(try await ledger.entryCount() == 4)
        // The lunch was a delivery, and the brewery's bill was money moved between accounts.
        _ = try await ledger.categorize(delivery, as: SpendingCategory.foodDelivery, scope: .justThisOne, now: Fixture.now)
        try await ledger.writer.write { db in
            try db.execute(sql: "UPDATE ledgerEntry SET kind = 'ownTransfer' WHERE id = ?", arguments: [transfer])
        }

        let changes = try await Kept.keep(journal, ledger)
        #expect(Set(changes.removed) == [Kept.bare(transfer), Kept.bare(delivery), Kept.bare(tapped)])
        #expect(changes == Changes(adopted: [Kept.bare(retry)], removed: changes.removed))
        #expect(try await Kept.live(journal) == [Kept.bare(retry)])
        #expect(try await Kept.links(ledger) == [Kept.bare(retry): retry])
        let page = try #require(try await journal.placePage(Spots.kiosk.id))
        #expect(try await ledger.visitSpending(for: page.visitIDs) == SpendingTotal(confirmed: .inr(paise: 180_00), awaiting: .zero))
    }

    @Test("A row the user wrote on is never taken away: it loses the payment, and gets it back")
    func touched() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        try await Kept.remember("Kaapi Kiosk", at: Spots.kiosk, in: journal)
        let coffee = try await Kept.typed(ledger, "Kaapi Kiosk", at: Fixture.date(14, 9))
        let visit = Kept.bare(coffee)
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [visit]))
        try await journal.setNote("Filter coffee", for: visit, now: Fixture.now + 60)

        _ = try await ledger.categorize(coffee, as: SpendingCategory.foodDelivery, scope: .justThisOne, now: Fixture.now)
        #expect(try await Kept.keep(journal, ledger) == Changes(unlinked: [visit]))
        #expect(try await Kept.live(journal) == [visit])
        #expect(try await ledger.visitLinks().isEmpty)

        try await Kept.eatingOut(coffee, in: ledger)
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [visit]))
        #expect(try await Kept.links(ledger) == [visit: coffee])
        #expect(try await journal.visit(visit)?.note == "Filter coffee")
    }

    // MARK: - Declined, then paid

    @Test("A photo taken after a declined card belongs to the retry that worked, whichever is seen first", arguments: [true, false])
    func declinedThenPaid(photoFirst: Bool) async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let paidAt = Fixture.date(15, 13), key = MerchantIdentity(name: "Lakeside Cafe").key
        try await Kept.remember("Lakeside Cafe", at: Spots.kiosk, in: journal)
        let tapped = try await Kept.tap(ledger, journal, "t1", "₹180.00", "Lakeside Cafe", at: paidAt)
        let shot = Visit.ID("shot")
        func shoot() async throws { try await Kept.photo(journal, paidAt + 240, at: Spots.kiosk.id, window: "t1") }

        if photoFirst { try await shoot() }
        #expect(try await Kept.keep(journal, ledger) == (photoFirst ? Changes(linked: [shot]) : Changes(adopted: [Kept.bare(tapped)])))

        try await ledger.ingest(MatchingTests.candidate("d1", paise: -180_00, merchant: "Lakeside Cafe", status: .failed, at: paidAt + 60))
        #expect(try await ledger.entry(tapped).lifecycle == .failed)
        // The photo keeps the declined payment until there is a better one. The bare row is gone.
        #expect(try await Kept.keep(journal, ledger) == (photoFirst ? Changes() : Changes(removed: [Kept.bare(tapped)])))

        let retry = try await Kept.paid(ledger, "r1", "LAKESIDE CAFE", paise: 180_00, account: Fixture.bank.id, at: paidAt + 150)
        // The bank's message about the retry is the same dinner: no second prompt.
        let opening = try await journal.openWindow(CaptureWindow(sourceItemID: "r1", openedAt: paidAt + 150, merchantKey: key), now: paidAt + 160)
        #expect(opening.shouldPrompt == false && opening.window.sourceItemID == "t1")
        #expect(try await Kept.keep(journal, ledger) == (photoFirst ? Changes(moved: [shot]) : Changes(adopted: [Kept.bare(retry)])))

        if !photoFirst {
            try await shoot()
            #expect(try await Kept.keep(journal, ledger) == Changes(linked: [shot], folded: [Kept.bare(retry)], moved: [shot]))
        }
        #expect(try await Kept.live(journal) == [shot])
        #expect(try await Kept.links(ledger) == [shot: retry])
        #expect(try await ledger.visitSpending(for: [shot]) == SpendingTotal(confirmed: .inr(paise: 180_00), awaiting: .zero))
        #expect(try await ledger.entryCount() == 2)
    }

    @Test("Two photos never share a payment: the one taken after the tap keeps it, until the user says otherwise")
    func twoPhotos() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let paidAt = Fixture.date(15, 13)
        let tapped = try await Kept.tap(ledger, journal, "t1", "₹180.00", "Kaapi Kiosk", at: paidAt)
        let early = try await Kept.photo(journal, paidAt - 600, "early", at: Spots.kiosk.id)
        try await ledger.linkVisit(early, to: tapped, now: paidAt)
        let shot = try await Kept.photo(journal, paidAt + 120, at: Spots.kiosk.id, window: "t1")

        #expect(try await Kept.keep(journal, ledger) == Changes(linked: [shot], unlinked: [early]))
        #expect(try await Kept.live(journal) == [early, shot])
        #expect(try await Kept.links(ledger) == [shot: tapped])

        try await JournalKeeper.link(early, to: tapped, journal: journal, ledger: ledger, now: Fixture.now)
        #expect(try await Kept.links(ledger) == [early: tapped])
        #expect(try await Kept.keep(journal, ledger).isEmpty)
        #expect(try await Kept.links(ledger) == [early: tapped])
        #expect(try await Kept.live(journal) == [early, shot])
    }

    @Test("A photo the user said had no payment is not tied to its tap when the tap turns up later")
    func spokenFor() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let paidAt = Fixture.date(15, 13)
        try await journal.openWindow(CaptureWindow(sourceItemID: "t1", openedAt: paidAt), now: paidAt)
        let shot = try await Kept.photo(journal, paidAt + 120, at: Spots.kiosk.id, window: "t1")
        try await JournalKeeper.unlink(shot, journal: journal, ledger: ledger)

        guard case .created = try await ledger.record(WalletLedgerTests.tap("t1", "₹180.00", "Kaapi Kiosk", at: paidAt)) else { Issue.record(); return }
        #expect(try await Kept.keep(journal, ledger, now: paidAt + 600).isEmpty)
        #expect(try await ledger.visitLinks().isEmpty)
        #expect(try await journal.window("t1")?.linkedAt == paidAt + 600)
    }

    // MARK: - Merged, and merged back

    @Test("Two payments that turn out to be one are one visit, and two again when the merge is undone")
    func mergedAndUndone() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        try await Kept.remember("Coffee", at: Spots.kiosk, in: journal)
        try await Kept.remember("Cafe Mocha", at: Spots.kiosk, in: journal)
        let typed = try await Kept.typed(ledger, "Coffee", paise: 425_00, at: Fixture.date(15, 11))
        guard case .needsReview(let alerted) = try await ledger.ingest(MatchingTests.candidate("1")) else { Issue.record(); return }
        try await Kept.eatingOut(alerted, in: ledger)
        #expect(try await Kept.keep(journal, ledger) == Changes(adopted: [Kept.bare(typed), Kept.bare(alerted)]))

        var pair: ReviewItem.DuplicatePair?
        for case .possibleDuplicate(let found) in try await ledger.reviewItems() { pair = found }
        let change = try await ledger.mergeDuplicate(try #require(pair).link.id)
        try await Kept.keep(journal, ledger)
        #expect(try await ledger.entryCount() == 1)
        #expect(try await Kept.live(journal) == [Kept.bare(change.entryID)])
        #expect(try await Kept.links(ledger) == [Kept.bare(change.entryID): change.entryID])
        let page = try #require(try await journal.placePage(Spots.kiosk.id))
        #expect(try await ledger.visitSpending(for: page.visitIDs) == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))

        // Two payments after all. Neither is left without its visit by a link to a row that is gone.
        try await ledger.undo(change.undo)
        try await Kept.keep(journal, ledger)
        #expect(try await Kept.live(journal) == [Kept.bare(typed), Kept.bare(alerted)])
        #expect(try await Kept.links(ledger) == [Kept.bare(typed): typed, Kept.bare(alerted): alerted])
        let both = try #require(try await journal.placePage(Spots.kiosk.id))
        #expect(try await ledger.visitSpending(for: both.visitIDs) == SpendingTotal(confirmed: .inr(paise: 850_00), awaiting: .zero))
    }
}
