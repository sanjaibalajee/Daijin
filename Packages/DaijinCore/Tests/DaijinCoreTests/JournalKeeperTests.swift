import Foundation
import Testing
@testable import DaijinCore

@Suite("Keeping the journal and the ledger in step (made-up places only)")
struct JournalKeeperTests {
    typealias Changes = JournalKeeper.Changes

    private static let shot = Visit.ID("shot")

    private func live(_ journal: JournalStore) async throws -> [Visit.ID] {
        try await journal.visits().map(\.id)
    }

    private func links(_ ledger: LedgerStore) async throws -> [Visit.ID: LedgerEntry.ID] {
        Dictionary(uniqueKeysWithValues: try await ledger.visitLinks().map { ($0.visitID, $0.entryID) })
    }

    private func bare(_ entry: LedgerEntry.ID) -> Visit.ID { .init("pay.\(entry.rawValue)") }

    /// A payment at a place to eat, as the bank's SMS reports it.
    private func paid(
        _ ledger: LedgerStore, _ item: String, _ shop: String = "MANGO TREE RESTAURANT", paise: Int64 = 640_00, at date: Date, exact: Bool = true
    ) async throws -> LedgerEntry.ID {
        guard case .created(let id) = try await ledger.ingest(
            MatchingTests.candidate(item, source: .sms, paise: -paise, merchant: shop, at: date, exact: exact)
        ) else { throw LedgerError.entryNotFound }
        return id
    }

    /// The same, typed by hand: the day is known, the hour is not.
    private func typed(_ ledger: LedgerStore, _ shop: String, paise: Int64 = 180_00, at date: Date) async throws -> LedgerEntry.ID {
        try await ledger.add(paise: paise, merchant: shop, category: SpendingCategory.cafes, at: date)
    }

    @discardableResult
    private func photo(
        _ journal: JournalStore, _ date: Date, _ id: String = "shot", at place: Place.ID? = Spots.tiffin.id, window: String? = nil
    ) async throws -> Visit.ID {
        try await journal.addVisit(
            id: .init(id), at: place, startedAt: date, origin: .photo, moment: Spots.photo(id, at: date), window: window, now: date
        ).id
    }

    private func remember(_ entry: LedgerEntry.ID, in ledger: LedgerStore, at place: Place, _ journal: JournalStore) async throws {
        try await journal.rememberShop(try await ledger.entry(entry).merchantKey, at: place.id, now: Fixture.now)
    }

    // MARK: - Pay, then shoot

    enum Timing: String, CaseIterable, Sendable {
        /// The photo is taken before anything else looks at the tap.
        case photoWithTap
        /// The journal is brought in step between the tap and its photo.
        case keeperBetween
        /// The photo is taken while the tap is still on its way to the ledger.
        case photoBeforeLedger
    }

    @Test("A tap, its photo and the bank's reports end as one visit on one entry, in every order", arguments: Timing.allCases, [false, true])
    func arrivalOrders(timing: Timing, isShopKnown: Bool) async throws {
        let now = Dinner.moment + 3_600
        for order in Dinner.orders(Dinner.allCases) {
            let label = "\(order.map(\.rawValue)), \(timing.rawValue), shop known: \(isShopKnown)"
            let journal = try await JournalStore.fixture(), ledger = try await Dinner.store()
            func keep() async throws {
                try await JournalKeeper.run(journal: journal, ledger: ledger, now: now)
                #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: now).isEmpty, "\(label)")
            }
            func shoot() async throws {
                try await journal.openWindow(CaptureWindow(sourceItemID: Dinner.tapID, openedAt: Dinner.moment))
                try await photo(journal, Dinner.moment + 120, at: Spots.kiosk.id, window: Dinner.tapID)
            }
            if isShopKnown {
                try await journal.rememberShop(MerchantIdentity(name: "Third Wave Coffee").key, at: Spots.kiosk.id, now: Fixture.now)
            }
            if timing == .photoBeforeLedger {
                try await shoot()
                try await keep()
            }
            for report in order {
                try await report.send(to: ledger)
                if report == .tap, timing != .photoBeforeLedger {
                    if timing == .keeperBetween { try await keep() }
                    try await shoot()
                }
                try await keep()
            }

            let entries = try await ledger.export().entries
            #expect(entries.count == 1, "\(label)")
            #expect(try await live(journal) == [Self.shot], "\(label)")
            let links = try await links(ledger)
            #expect(links[Self.shot] == entries.first?.id, "\(label)")
            #expect(Set(links.values).count == 1, "\(label)")
            let spent = try await ledger.visitSpending(for: Array(links.keys))
            #expect(spent.confirmed.minorUnits + spent.awaiting.minorUnits == 1_425_00, "\(label)")
            #expect(try await journal.window(Dinner.tapID)?.linkedAt != nil, "\(label)")
            #expect(try await ledger.unlinkedEatingOutPayments().isEmpty, "\(label)")
        }
    }

    @Test("A photo taken in a capture window waits a day for its tap before the clock may pair it")
    func waitsForItsTap() async throws {
        let paidAt = Fixture.date(15, 13)
        for arrives in [true, false] {
            let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
            try await journal.openWindow(CaptureWindow(sourceItemID: "t1", openedAt: paidAt))
            let shot = try await photo(journal, paidAt + 120, at: Spots.kiosk.id, window: "t1")
            // Another payment half an hour later, which the clock alone would pair.
            let other = try await paid(ledger, "m1", "HILL VIEW RESTAURANT", at: paidAt + 1_800)
            #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 3_600).isEmpty)

            if arrives {
                guard case .created(let tapped) = try await ledger.record(WalletLedgerTests.tap("t1", "₹180.00", "Kaapi Kiosk", at: paidAt))
                else { Issue.record(); return }
                #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 7_200) == Changes(linked: [shot]))
                #expect(try await links(ledger) == [shot: tapped])
                #expect(try await journal.window("t1")?.linkedAt == paidAt + 7_200)
                #expect(try await ledger.unlinkedEatingOutPayments().map(\.entryID) == [other])
            } else {
                // The tap was lost. Two days on, the photo is like any other.
                #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 2 * 86_400) == Changes(joined: [shot]))
                #expect(try await links(ledger) == [shot: other])
            }
        }
    }

    @Test("A link the ledger has but the window doesn't know of is finished, not made twice")
    func cutShort() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let paidAt = Fixture.date(15, 13)
        guard case .created(let tapped) = try await ledger.record(WalletLedgerTests.tap("t1", "₹180.00", "Kaapi Kiosk", at: paidAt))
        else { Issue.record(); return }
        try await journal.openWindow(CaptureWindow(sourceItemID: "t1", openedAt: paidAt))
        let shot = try await photo(journal, paidAt + 120, at: Spots.kiosk.id, window: "t1")
        // Stopped between the two files.
        try await ledger.linkVisit(shot, to: tapped, sourceItemID: "t1", now: paidAt + 130)

        #expect(try await JournalKeeper.linkCaptures(journal: journal, ledger: ledger, now: paidAt + 600) == [shot])
        #expect(try await ledger.visitLinks() == [VisitLink(visitID: shot, entryID: tapped, sourceItemID: "t1", createdAt: paidAt + 130)])
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 900).isEmpty)
    }

    // MARK: - Shoot, then pay

    @Test("A photo is joined by the one payment that follows it within three hours")
    func shootThenPay() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let lunch = Fixture.date(15, 13)
        let shot = try await photo(journal, lunch)
        // Paid before the photo, or long after it: not this lunch.
        let earlier = try await paid(ledger, "m1", "LAKESIDE CAFE", paise: 220_00, at: lunch - 600)
        let later = try await paid(ledger, "m2", "HOP YARD RESTAURANT", paise: 1_150_00, at: lunch + JournalKeeper.joinWindow + 60)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now).isEmpty)

        let bill = try await paid(ledger, "m3", at: lunch + 40 * 60)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now) == Changes(joined: [shot]))
        #expect(try await links(ledger) == [shot: bill])
        #expect(try await ledger.visitSpending(for: [shot]) == SpendingTotal(confirmed: .inr(paise: 640_00), awaiting: .zero))
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now).isEmpty)
        #expect(try await live(journal) == [shot])
        #expect(Set(try await ledger.unlinkedEatingOutPayments().map(\.entryID)) == [earlier, later])
    }

    @Test("A payment known only by its day never joins a photo by the clock, only at a shop the user placed before")
    func dayOnly() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let shot = try await photo(journal, Fixture.date(15, 20))
        let bill = try await paid(ledger, "m1", at: Fixture.date(15), exact: false)
        let lastWeek = try await paid(ledger, "m2", paise: 700_00, at: Fixture.date(9), exact: false)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now).isEmpty)

        try await remember(bill, in: ledger, at: Spots.tiffin, journal)
        // The dinner's bill joins its photo. The other day's is a visit of its own.
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now) == Changes(joined: [shot], adopted: [bare(lastWeek)]))
        #expect(try await links(ledger) == [shot: bill, bare(lastWeek): lastWeek])
        #expect(try await live(journal) == [shot, bare(lastWeek)])
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now).isEmpty)
    }

    @Test("Two payments after one photo, or two photos before one payment, wait for the user unless the shop settles it")
    func ambiguous() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let lunch = Fixture.date(15, 13)
        let shot = try await photo(journal, lunch)
        let first = try await paid(ledger, "m1", at: lunch + 1_800)
        let second = try await paid(ledger, "m2", "HOP YARD RESTAURANT", paise: 1_150_00, at: lunch + 3_600)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now).isEmpty)

        try await remember(first, in: ledger, at: Spots.tiffin, journal)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now) == Changes(joined: [shot]))
        #expect(try await links(ledger) == [shot: first])
        #expect(try await ledger.unlinkedEatingOutPayments().map(\.entryID) == [second])

        let evening = Fixture.date(15, 19)
        try await photo(journal, evening, "a", at: Spots.kiosk.id)
        let later = try await photo(journal, evening + 900, "b", at: Spots.brewery.id)
        let dinner = try await paid(ledger, "m3", "LAKESIDE CAFE", paise: 220_00, at: evening + 3_600)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now).isEmpty)

        try await remember(dinner, in: ledger, at: Spots.brewery, journal)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now) == Changes(joined: [later]))
        #expect(try await links(ledger) == [shot: first, later: dinner])
        #expect(try await live(journal).count == 3)
    }

    @Test("Payments at a place with an unpaid photo from then are not made into second visits")
    func photoComesFirst() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let lunch = Fixture.date(15, 13)
        let shot = try await photo(journal, lunch)
        let meal = try await typed(ledger, "Mango Tree Tiffin Room", paise: 640_00, at: lunch)
        let parcel = try await typed(ledger, "Mango Tree Tiffin Room", paise: 90_00, at: lunch + 3_600)
        try await remember(meal, in: ledger, at: Spots.tiffin, journal)
        // Either could be the photo's.
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now).isEmpty)
        #expect(try await live(journal) == [shot])

        // The user says which, and the other one is a visit by itself.
        try await ledger.linkVisit(shot, to: meal, now: Fixture.now)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now) == Changes(adopted: [bare(parcel)]))
        #expect(try await links(ledger) == [shot: meal, bare(parcel): parcel])
    }

    // MARK: - Payments that are visits by themselves

    @Test("A payment becomes a visit only at a shop the user placed, or under a name that is one starter place")
    func adopting() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        func seed(_ id: String, _ name: String, north: Double, isChain: Bool = false) -> SeedPlace {
            SeedPlace(
                id: id, name: name, category: .restaurant, coordinate: Spots.mylapore.moved(north: north), neighbourhood: "Mylapore",
                isChain: isChain, city: .chennai
            )
        }
        let catalogue = SeedCatalogue(places: [
            seed("che_1", "Sundal Stop", north: 900), seed("che_2", "Idli Junction", north: 1_800, isChain: true),
            seed("che_3", "Twin Palms Diner", north: 2_700), seed("che_4", "Twin Palms Diner", north: 5_400),
        ])
        let placed = try await typed(ledger, "Kaapi Kiosk", at: Fixture.date(14, 9))
        try await remember(placed, in: ledger, at: Spots.kiosk, journal)
        let starter = try await typed(ledger, "Sundal Stop", paise: 240_00, at: Fixture.date(14, 13))
        // A chain, a name two places share, half a name and a stranger.
        try await typed(ledger, "Idli Junction", paise: 120_00, at: Fixture.date(14, 14))
        try await typed(ledger, "Twin Palms Diner", paise: 900_00, at: Fixture.date(14, 15))
        try await typed(ledger, "Sundal Sweets and Snacks", paise: 60_00, at: Fixture.date(14, 16))
        try await typed(ledger, "Hill View Mess", paise: 150_00, at: Fixture.date(14, 17))
        // A delivery from a shop the user placed, and a person.
        try await ledger.add(paise: 310_00, merchant: "Kaapi Kiosk", category: SpendingCategory.foodDelivery, at: Fixture.date(14, 20))
        try await ledger.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -500_00), merchant: "Kaapi Kiosk")

        let changes = try await JournalKeeper.run(journal: journal, ledger: ledger, catalogue: catalogue, now: Fixture.now)
        #expect(changes == Changes(adopted: [bare(placed), bare(starter)]))
        let coffee = try #require(try await journal.visit(bare(placed)))
        #expect(coffee.placeID == Spots.kiosk.id && coffee.origin == .payment && coffee.moment == nil && coffee.startedAt == Fixture.date(14, 9))
        let sundal = try #require(try await journal.visit(bare(starter)))
        #expect(sundal.placeID == Place.ID("seed.che_1"))
        #expect(try await journal.place(.init("seed.che_1"))?.origin == .seed("che_1"))
        #expect(try await journal.places().count == 5)
        #expect(try await links(ledger) == [bare(placed): placed, bare(starter): starter])
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, catalogue: catalogue, now: Fixture.now).isEmpty)
        #expect(try await ledger.unlinkedEatingOutPayments().count == 4)

        // A visit the user deleted is not made again.
        _ = try await journal.deleteVisit(bare(placed), now: Fixture.now)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, catalogue: catalogue, now: Fixture.now).isEmpty)
        #expect(try await live(journal) == [bare(starter)])

        // Stopped after the journal's half: the next run finishes it and adds nothing.
        let again = try await typed(ledger, "Kaapi Kiosk", at: Fixture.date(15, 9))
        try await journal.addVisit(id: bare(again), at: Spots.kiosk.id, startedAt: Fixture.date(15, 9), origin: .payment, now: Fixture.now)
        #expect(try await JournalKeeper.adoptPayments(journal: journal, ledger: ledger, catalogue: catalogue, now: Fixture.now).adopted == [bare(again)])
        #expect(try await live(journal) == [bare(again), bare(starter)])
        #expect(try await links(ledger)[bare(again)] == again)
    }

    @Test("A payment taken in by itself gives way to its photo, and what was written on it stays")
    func folding() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let paidAt = Fixture.date(15, 13)
        guard case .created(let entry) = try await ledger.record(WalletLedgerTests.tap("t1", "₹180.00", "Lakeside Cafe", at: paidAt))
        else { Issue.record(); return }
        try await remember(entry, in: ledger, at: Spots.kiosk, journal)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 60) == Changes(adopted: [bare(entry)]))
        try await journal.setNote("Filter coffee", for: bare(entry), now: paidAt + 90)

        // The photo is taken after all.
        try await journal.openWindow(CaptureWindow(sourceItemID: "t1", openedAt: paidAt))
        let shot = try await photo(journal, paidAt + 300, at: Spots.kiosk.id, window: "t1")
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 600) == Changes(linked: [shot], folded: [bare(entry)]))
        #expect(try await live(journal) == [shot])
        #expect(try await journal.visit(shot)?.note == "Filter coffee")
        #expect(try await links(ledger)[shot] == entry)
        // One payment, however many rows stood for it.
        #expect(try await ledger.visitSpending(for: [shot, bare(entry)]) == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 180_00)))
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 900).isEmpty)
        #expect(try await live(journal) == [shot])
    }

    // MARK: - Undo

    @Test("Deleting a payment leaves its photo unpaid and takes away the row that only stood for it, and undo brings both back")
    func undoOfADelete() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await WalletLedgerTests.store()
        let paidAt = Fixture.date(15, 13)
        guard case .created(let tapped) = try await ledger.record(WalletLedgerTests.tap("t1", "₹180.00", "Lakeside Cafe", at: paidAt))
        else { Issue.record(); return }
        try await journal.openWindow(CaptureWindow(sourceItemID: "t1", openedAt: paidAt))
        let shot = try await photo(journal, paidAt + 120, at: Spots.kiosk.id, window: "t1")
        // And a payment that became a visit by itself.
        let lunch = try await typed(ledger, "Mango Tree Tiffin Room", paise: 640_00, at: Fixture.date(14, 13))
        try await remember(lunch, in: ledger, at: Spots.tiffin, journal)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 600) == Changes(linked: [shot], adopted: [bare(lunch)]))

        let first = try await ledger.delete(tapped), second = try await ledger.delete(lunch)
        #expect(try await ledger.visitLinks().isEmpty)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 900) == Changes(removed: [bare(lunch)]))
        #expect(try await live(journal) == [shot])
        #expect(try await ledger.visitPayments(for: [shot, bare(lunch)]).isEmpty)

        try await ledger.undo(second.undo)
        try await ledger.undo(first.undo)
        #expect(try await links(ledger) == [shot: tapped, bare(lunch): lunch])
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 1_200) == Changes(adopted: [bare(lunch)]))
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: paidAt + 1_200).isEmpty)
        #expect(try await live(journal) == [shot, bare(lunch)])
        #expect(try await ledger.visitSpending(for: [shot, bare(lunch)]) == SpendingTotal(confirmed: .inr(paise: 640_00), awaiting: .inr(paise: 180_00)))
    }

    // MARK: - Another ledger, and nothing new

    /// As after an iPhone was restored without its payments.
    @Test("Visits made from payments stay when the ledger they came from is gone", arguments: [true, false])
    func lostLedger(isLedgerKnown: Bool) async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let lunch = try await typed(ledger, "Mango Tree Tiffin Room", at: Fixture.date(14, 13))
        try await remember(lunch, in: ledger, at: Spots.tiffin, journal)
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now) == Changes(adopted: [bare(lunch)]))
        if !isLedgerKnown {
            // A journal from before it took note of its ledger.
            try await journal.writer.write { db in try db.execute(sql: "UPDATE journalInfo SET ledgerBegunAt = NULL") }
        }

        let later = Fixture.now + 86_400
        let fresh = try LedgerStore.inMemory(kind: .personal, now: later)
        #expect(try await JournalKeeper.run(journal: journal, ledger: fresh, now: later).isEmpty)
        #expect(try await live(journal) == [bare(lunch)])
        #expect(try await JournalKeeper.run(journal: journal, ledger: fresh, now: later + 60).isEmpty)
        #expect(try await live(journal) == [bare(lunch)])
    }

    @Test("Nothing is gone through again until one of the two stores was written to")
    func standing() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let lunch = try await typed(ledger, "Mango Tree Tiffin Room", at: Fixture.date(14, 13))
        try await remember(lunch, in: ledger, at: Spots.tiffin, journal)
        let first = try await JournalKeeper.run(after: nil, journal: journal, ledger: ledger, now: Fixture.now)
        #expect(first.changes == Changes(adopted: [bare(lunch)]))
        let second = try await JournalKeeper.run(after: first.standing, journal: journal, ledger: ledger, now: Fixture.now)
        #expect(second.changes.isEmpty && second.standing != first.standing, "The run before wrote")
        let third = try await JournalKeeper.run(after: second.standing, journal: journal, ledger: ledger, now: Fixture.now)
        #expect(third.changes.isEmpty && third.standing == second.standing)

        let dinner = try await typed(ledger, "Mango Tree Tiffin Room", paise: 420_00, at: Fixture.date(15, 20))
        let fourth = try await JournalKeeper.run(after: third.standing, journal: journal, ledger: ledger, now: Fixture.now)
        #expect(fourth.changes == Changes(adopted: [bare(dinner)]))
        // Some ties wait for days to pass.
        let settled = try await JournalKeeper.run(after: fourth.standing, journal: journal, ledger: ledger, now: Fixture.now).standing
        let tomorrow = try await JournalKeeper.run(after: settled, journal: journal, ledger: ledger, now: Fixture.now + 86_400).standing
        #expect(tomorrow != settled)
    }

    @Test("A journal is kept in step only with the ledger of its own kind")
    func kinds() async throws {
        let demo = try await JournalStore.fixture(kind: .demo), personal = try await LedgerStore.fixture()
        await #expect(throws: JournalError.wrongJournalKind) { try await JournalKeeper.run(journal: demo, ledger: personal, now: Fixture.now) }
        await #expect(throws: JournalError.wrongJournalKind) { try await JournalKeeper.adoptPayments(journal: demo, ledger: personal) }
        let journal = try await JournalStore.fixture(), sample = try await LedgerStore.fixture(kind: .demo)
        await #expect(throws: JournalError.wrongJournalKind) { try await JournalKeeper.joinPayments(journal: journal, ledger: sample) }
    }
}
