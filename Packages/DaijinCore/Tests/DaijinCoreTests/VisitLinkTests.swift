import Foundation
import GRDB
import Testing
@testable import DaijinCore

/// One dinner that reaches the ledger three ways, as in `WitnessTests`: a tap
/// Wallet put on the Axis card, the bank's SMS naming the HSBC card, and the
/// HSBC statement.
enum Dinner: String, CaseIterable, Sendable {
    case tap, sms, statement

    static let tapID = "t"
    static let moment = Fixture.date(15, 11, 21)

    static func store() async throws -> LedgerStore {
        let store = try await MessageLedgerTests.store(.wallet, .sms)
        try await store.saveAccount(WitnessTests.hsbcCard)
        return store
    }

    func send(to store: LedgerStore) async throws {
        switch self {
        case .tap:
            try await store.record(WalletTap(
                id: Self.tapID, amountText: "₹1,425.00", merchantText: "Third Wave Coffee", cardLabel: nil, time: nil, receivedAt: Self.moment,
                accountID: MessageLedgerTests.axisCard.id
            ), now: Fixture.now)
        case .sms:
            try await store.ingest(MessageLedgerTests.sms(SyntheticSMS.hsbcCard, at: Self.moment), now: Fixture.now)
        case .statement:
            var statement = try StatementImportTests.card([("16/12/2026", "THIRD WAVE COFFEE BENGALURU", -1_425_00)])
            statement.layout = .hsbcCardPDF
            statement.digits = "9876"
            try await store.importStatement(statement, into: WitnessTests.hsbcCard.id, now: Fixture.now)
        }
    }

    static func orders<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index in
            var rest = items
            let item = rest.remove(at: index)
            return orders(rest).map { [item] + $0 }
        }
    }
}

@Suite("Visits and the payments behind them (made-up shops only)")
struct VisitLinkTests {
    private static let first = Visit.ID("v1"), second = Visit.ID("v2"), third = Visit.ID("v3")

    private func links(_ store: LedgerStore) async throws -> [Visit.ID: LedgerEntry.ID] {
        Dictionary(uniqueKeysWithValues: try await store.visitLinks().map { ($0.visitID, $0.entryID) })
    }

    private func cafe(
        _ store: LedgerStore, paise: Int64 = 180_00, _ name: String = "Kaapi Kiosk", at date: Date = Fixture.date(15, 13)
    ) async throws -> LedgerEntry.ID {
        try await store.add(paise: paise, merchant: name, category: SpendingCategory.cafes, at: date)
    }

    // MARK: - Linking

    @Test("A visit has one payment: saying so twice changes nothing, and it can be moved or taken away")
    func linking() async throws {
        let store = try await LedgerStore.fixture()
        let coffee = try await cafe(store), lunch = try await cafe(store, paise: 640_00, "Mango Tree Tiffin Room")
        try await store.linkVisit(Self.first, to: coffee, sourceItemID: "t1", now: Fixture.now)
        try await store.linkVisit(Self.first, to: coffee, now: Fixture.now + 60)
        #expect(try await store.visitLinks() == [VisitLink(visitID: Self.first, entryID: coffee, sourceItemID: "t1", createdAt: Fixture.now)])

        try await store.linkVisit(Self.first, to: lunch, now: Fixture.now)
        #expect(try await links(store) == [Self.first: lunch])
        await #expect(throws: LedgerError.entryNotFound) { try await store.linkVisit(Self.second, to: .init("nowhere")) }

        try await store.unlinkVisit(Self.first)
        try await store.unlinkVisit(Self.first)
        #expect(try await store.visitLinks().isEmpty)
        #expect(try await store.entryCount() == 2)
    }

    @Test("The entry behind a tap is found by the tap's ID, before and after the bank's word joins it")
    func tapEntry() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(WalletLedgerTests.tap("t1", "₹180.00", "Kaapi Kiosk")) else { Issue.record(); return }
        #expect(try await store.entry(holdingSourceItem: "t1") == id)
        #expect(try await store.entry(holdingSourceItem: "t2") == nil)
        // A tap without an amount waits in Review and is no entry yet.
        #expect(try await store.record(WalletLedgerTests.tap("t3", nil, "Kaapi Kiosk", at: Fixture.date(15, 9))) == .needsAmount)
        #expect(try await store.entry(holdingSourceItem: "t3") == nil)

        try await store.ingest(MatchingTests.candidate("e1", paise: -180_00, merchant: "KAAPI KIOSK", at: Fixture.date(15, 13, 1)))
        #expect(try await store.entryCount() == 1)
        let held = try await store.entry(holdingSourceItem: "t1")
        #expect(held != nil)
        #expect(try await store.entry(holdingSourceItem: "e1") == held)
    }

    // MARK: - Money

    @Test("What a visit cost is the ledger's own line: failed, scheduled and moved money add nothing")
    func money() async throws {
        let store = try await LedgerStore.fixture()
        let paid = try await cafe(store)
        let waiting = try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -240_00), merchant: "Mango Tree Tiffin Room")
        let failed = try await store.insertRaw(.purchase, .failed, amount: .inr(paise: -500_00), merchant: "Hop Yard Brewing")
        let later = try await store.insertRaw(.purchase, .scheduled, amount: .inr(paise: -900_00), merchant: "Hop Yard Brewing")
        let moved = try await store.insertRaw(.ownTransfer, .confirmed, amount: .inr(paise: -700_00), merchant: "To savings")
        let entries = [paid, waiting, failed, later, moved]
        let visits = entries.indices.map { Visit.ID("v\($0)") }
        for (visit, entry) in zip(visits, entries) { try await store.linkVisit(visit, to: entry) }
        // Two photos of one dinner.
        let twin = Visit.ID("twin"), unpaid = Visit.ID("unpaid")
        try await store.linkVisit(twin, to: paid)

        let payments = try await store.visitPayments(for: visits + [twin, unpaid])
        #expect(payments.count == 6 && payments[unpaid] == nil)
        #expect(payments[visits[0]] == VisitPayment(entryID: paid, spent: SpendingTotal(confirmed: .inr(paise: 180_00), awaiting: .zero)))
        #expect(payments[twin] == payments[visits[0]])
        #expect(payments[visits[1]] == VisitPayment(entryID: waiting, spent: SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 240_00))))
        // Before a payment has a visit, the same figure by its entry.
        for (visit, entry) in zip(visits, entries) { #expect(try await store.spending(on: entry) == payments[visit]?.spent) }
        for index in 2...4 {
            #expect(payments[visits[index]] == VisitPayment(entryID: entries[index], spent: .zero), "\(index)")
        }

        let everything = SpendingTotal(confirmed: .inr(paise: 180_00), awaiting: .inr(paise: 240_00))
        #expect(try await store.visitSpending(for: visits + [twin, unpaid]) == everything)
        #expect(try await store.spending() == everything)
        // One entry behind two visits is one payment.
        #expect(try await store.visitSpending(for: [visits[0], twin]) == SpendingTotal(confirmed: .inr(paise: 180_00), awaiting: .zero))
        #expect(try await store.visitSpending(for: [Visit.ID]()) == .zero)
        #expect(try await store.visitSpending(for: [unpaid]) == .zero)
        #expect(try await store.visitSpending(for: visits[2...]) == .zero)
    }

    @Test("A refund tied to a visit's payment comes off what the visit cost, as it does in Money")
    func refunds() async throws {
        let store = try await LedgerStore.fixture()
        let dinner = try await cafe(store, paise: 640_00, "Mango Tree Tiffin Room"), coffee = try await cafe(store)
        // The dinner came back in full, part of the coffee did, and one refund is tied to nothing.
        let whole = try await store.insertRaw(.refund, .confirmed, amount: .inr(paise: 640_00), merchant: "Mango Tree Tiffin Room", at: Fixture.date(16, 10))
        let part = try await store.insertRaw(.refund, .confirmed, amount: .inr(paise: 30_00), merchant: "Kaapi Kiosk", at: Fixture.date(16, 11))
        let loose = try await store.insertRaw(.refund, .confirmed, amount: .inr(paise: 50_00), merchant: "Kaapi Kiosk", at: Fixture.date(16, 12))
        try await store.writer.write { db in
            try EntryLink(kind: .refundOf, from: whole, to: dinner, state: .accepted, createdAt: Fixture.now).insert(db)
            try EntryLink(kind: .refundOf, from: part, to: coffee, state: .accepted, createdAt: Fixture.now).insert(db)
            // A guess nobody agreed to takes nothing off.
            try EntryLink(kind: .refundOf, from: loose, to: coffee, state: .dismissed, createdAt: Fixture.now).insert(db)
        }
        try await store.linkVisit(Self.first, to: dinner)
        try await store.linkVisit(Self.second, to: coffee)

        #expect(try await store.visitSpending(for: [Self.first]) == .zero)
        #expect(try await store.visitSpending(for: [Self.second]) == SpendingTotal(confirmed: .inr(paise: 150_00), awaiting: .zero))
        let payments = try await store.visitPayments(for: [Self.first, Self.second])
        #expect(payments[Self.first] == VisitPayment(entryID: dinner, spent: .zero))
        #expect(payments[Self.second] == VisitPayment(entryID: coffee, spent: SpendingTotal(confirmed: .inr(paise: 150_00), awaiting: .zero)))
        #expect(try await store.spending(on: dinner) == .zero)
        #expect(try await store.spending(on: coffee).confirmed == .inr(paise: 150_00))
        // Both visits together are Money's own figure, but for the refund no visit has.
        #expect(try await store.visitSpending(for: [Self.first, Self.second]).confirmed == .inr(paise: 150_00))
        #expect(try await store.spending().confirmed == .inr(paise: 100_00))
        let filtered = try await store.activity(matching: LedgerFilter(visitIDs: [Self.first]), calendar: Fixture.calendar)
        #expect(filtered.rowCount == 2 && filtered.total == .zero)
    }

    @Test("Visits narrow the same filter as Activity, together with its other conditions")
    func filter() async throws {
        let store = try await LedgerStore.fixture()
        let coffee = try await cafe(store, at: Fixture.date(15, 9))
        let lunch = try await cafe(store, paise: 640_00, "Mango Tree Tiffin Room", at: Fixture.date(8, 13))
        try await store.add(paise: 2_000_00, merchant: "Corner shop", at: Fixture.date(15, 10))
        try await store.linkVisit(Self.first, to: coffee)
        try await store.linkVisit(Self.second, to: lunch)

        let both = LedgerFilter(visitIDs: [Self.first, Self.second])
        let activity = try await store.activity(matching: both, calendar: Fixture.calendar)
        #expect(activity.rowCount == 2 && activity.total.confirmed == .inr(paise: 820_00))
        #expect(try await store.spending(matching: both) == SpendingTotal(confirmed: .inr(paise: 820_00), awaiting: .zero))

        var thisWeek = both
        thisWeek.interval = Fixture.week
        #expect(try await store.spending(matching: thisWeek).confirmed == .inr(paise: 180_00))
        #expect(try await store.spending(matching: LedgerFilter(category: .category(SpendingCategory.groceries), visitIDs: [Self.first])) == .zero)
        #expect(try await store.spending(matching: LedgerFilter(visitIDs: [])) == .zero)
        #expect(try await store.spending().confirmed == .inr(paise: 2_820_00))
    }

    // MARK: - Payments that may be visits

    @Test("A waiting payment shows what it adds to spending: nothing once refunded, and never dollars as rupees")
    func waitingFigures() async throws {
        let store = try await LedgerStore.fixture()
        let coffee = try await cafe(store, at: Fixture.date(14, 9))
        let dinner = try await cafe(store, at: Fixture.date(14, 20))
        let abroad = try await store.insertRaw(.purchase, .confirmed, amount: Money(minorUnits: -12_50, currencyCode: "USD"))
        let refund = try await store.insertRaw(.refund, .confirmed, amount: .inr(paise: 240_00))
        let price = try await store.entry(dinner).amount.magnitude.minorUnits
        try await store.writer.write { db in
            try db.execute(sql: "UPDATE ledgerEntry SET amountMinor = ? WHERE id = ?", arguments: [price, refund])
            try db.execute(sql: "UPDATE ledgerEntry SET categoryID = ? WHERE id IN (?, ?)", arguments: [SpendingCategory.cafes, refund, abroad])
            try EntryLink(kind: .refundOf, from: refund, to: dinner, state: .accepted, createdAt: Fixture.now).insert(db)
        }
        let waiting = try await store.waiting(try await store.unlinkedEatingOutPayments())
        let spent = Dictionary(uniqueKeysWithValues: waiting.map { ($0.id, $0.spent) })
        #expect(Set(spent.keys) == [coffee, dinner, abroad])
        #expect(spent[coffee]?.confirmed == (try await store.entry(coffee).amount.magnitude))
        #expect(spent[dinner]?.confirmed.minorUnits == 0)
        #expect(spent[abroad]?.confirmed.minorUnits == 0)
    }

    @Test("Only purchases in cafés and eating out wait to become visits, and each says whether its time is known")
    func eatingOut() async throws {
        let store = try await LedgerStore.fixture()
        // Typed by hand: the day is known, the hour is whatever was picked.
        let typed = try await cafe(store, at: Fixture.date(14, 9))
        guard case .created(let timed) = try await store.ingest(MatchingTests.candidate(
            "m1", source: .sms, paise: -640_00, merchant: "MANGO TREE RESTAURANT", at: Fixture.date(15, 13)
        )), case .created(let dated) = try await store.ingest(MatchingTests.candidate(
            "m2", source: .sms, paise: -1_150_00, merchant: "HOP YARD RESTAURANT", at: Fixture.date(13), exact: false
        )) else { Issue.record(); return }

        // None of these is a visit.
        try await store.add(paise: 310_00, merchant: "Dinner at home", category: SpendingCategory.foodDelivery, at: Fixture.date(14, 20))
        try await store.add(paise: 900_00, merchant: "Corner shop", category: SpendingCategory.groceries, at: Fixture.date(14, 11))
        try await store.add(paise: 75_00, merchant: "Corner shop", at: Fixture.date(14, 12))
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -500_00), merchant: "Ananya Rao")
        try await store.ingest(MatchingTests.candidate("m3", source: .sms, paise: -220_00, merchant: "LAKESIDE CAFE", status: .failed, at: Fixture.date(12, 13)))
        try await store.ingest(MatchingTests.candidate("m4", source: .sms, paise: 120_00, merchant: "LAKESIDE CAFE", at: Fixture.date(11, 13)))

        let waiting = try await store.unlinkedEatingOutPayments()
        #expect(waiting.map(\.entryID) == [dated, typed, timed])
        #expect(waiting.map(\.isTimeExact) == [false, false, true])
        #expect(waiting.map(\.occurredAt) == [Fixture.date(13), Fixture.date(14, 9), Fixture.date(15, 13)])
        for payment in waiting {
            let entry = try await store.entry(payment.entryID)
            #expect(payment.merchantKey == entry.merchantKey && payment.merchantName == entry.merchantName)
            #expect(entry.kind == .purchase && entry.categoryID == SpendingCategory.cafes)
        }

        try await store.linkVisit(Self.first, to: typed)
        #expect(try await store.unlinkedEatingOutPayments().map(\.entryID) == [dated, timed])
        try await store.unlinkVisit(Self.first)
        #expect(try await store.unlinkedEatingOutPayments().count == 3)
    }

    // MARK: - Following the entry

    @Test("When two entries turn out to be one payment, both visits follow, and undo puts each back")
    func merging() async throws {
        let store = try await LedgerStore.fixture()
        let typed = try await store.add(paise: 425_00, merchant: "Coffee", at: Fixture.date(15, 11))
        guard case .needsReview(let alerted) = try await store.ingest(MatchingTests.candidate("1")) else { Issue.record(); return }
        try await store.linkVisit(Self.first, to: typed)
        try await store.linkVisit(Self.second, to: alerted, sourceItemID: "1")
        let before = try await store.export().contents

        var pair: ReviewItem.DuplicatePair?
        for case .possibleDuplicate(let found) in try await store.reviewItems() { pair = found }
        let change = try await store.mergeDuplicate(try #require(pair).link.id)
        #expect(try await store.entryCount() == 1)
        #expect(try await links(store) == [Self.first: change.entryID, Self.second: change.entryID])
        #expect(try await store.visitSpending(for: [Self.first, Self.second]).confirmed == .inr(paise: 425_00))

        try await store.undo(change.undo)
        #expect(try await links(store) == [Self.first: typed, Self.second: alerted])
        #expect(try await store.export().contents == before)
    }

    @Test("A visit stays with its payment while a tap, the bank's SMS and the statement become one entry, in every order")
    func absorbing() async throws {
        for order in Dinner.orders(Dinner.allCases) {
            let store = try await Dinner.store()
            var made: [Visit.ID] = []
            for report in order {
                try await report.send(to: store)
                let linked = Set(try await store.visitLinks().map(\.entryID))
                for entry in try await store.export().entries where !linked.contains(entry.id) {
                    made.append(.init("after-\(report.rawValue)"))
                    try await store.linkVisit(made[made.count - 1], to: entry.id, now: Fixture.now)
                }
            }
            let entries = try await store.export().entries
            #expect(entries.count == 1, "\(order)")
            let links = try await links(store)
            #expect(Set(links.keys) == Set(made) && Set(links.values) == Set(entries.map(\.id)), "\(order)")
            #expect(try await store.entry(holdingSourceItem: Dinner.tapID) == entries.first?.id, "\(order)")
            let spent = try await store.visitSpending(for: made)
            #expect(spent.confirmed.minorUnits + spent.awaiting.minorUnits == 1_425_00, "\(order)")
        }
    }

    @Test("Evidence separated from an entry takes the visit captured from it, and no other")
    func splitting() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -100_00))
        for (source, item, status) in [(PaymentObservation.Source.wallet, "t1", LedgerEntry.Lifecycle.provisional), (.sms, "s1", .confirmed)] {
            try await store.attach(PaymentObservation(
                entryID: id, source: source, transport: .shortcut, sourceScope: "test", sourceItemID: item,
                amount: .inr(paise: -100_00), merchantText: "Cafe", status: status,
                eventAt: Fixture.date(15), receivedAt: Fixture.date(15), parserVersion: "test"
            ))
        }
        try await store.linkVisit(Self.first, to: id, sourceItemID: "s1")
        try await store.linkVisit(Self.second, to: id, sourceItemID: "t1")
        try await store.linkVisit(Self.third, to: id)
        let sms = try #require(try await store.detail(for: id).observations.first { $0.source == .sms })
        let before = try await store.export().contents

        let change = try await store.split(sms.id)
        #expect(change.entryID != id)
        #expect(try await links(store) == [Self.first: change.entryID, Self.second: id, Self.third: id])
        #expect(try await store.entry(holdingSourceItem: "s1") == change.entryID)
        #expect(try await store.entry(holdingSourceItem: "t1") == id)

        try await store.undo(change.undo)
        #expect(try await links(store) == [Self.first: id, Self.second: id, Self.third: id])
        #expect(try await store.export().contents == before)
    }

    // MARK: - Delete and undo

    @Test("Deleting a payment unties its visit, and undo ties it again exactly as it was")
    func deleting() async throws {
        let store = try await LedgerStore.fixture()
        let coffee = try await cafe(store)
        try await store.linkVisit(Self.first, to: coffee, sourceItemID: "t1", now: Fixture.date(15, 14))
        let before = try await store.export().contents

        let change = try await store.delete(coffee)
        #expect(try await store.visitLinks().isEmpty)
        #expect(try await store.visitPayments(for: [Self.first]).isEmpty)
        #expect(try await store.visitSpending(for: [Self.first]) == .zero)

        try await store.undo(change.undo)
        #expect(try await store.export().contents == before)
        #expect(try await store.visitLinks() == [
            VisitLink(visitID: Self.first, entryID: coffee, sourceItemID: "t1", createdAt: Fixture.date(15, 14)),
        ])
    }

    @Test("Undo never takes back what the journal tied in the meantime")
    func undoKeepsNewerLinks() async throws {
        let store = try await LedgerStore.fixture()
        let coffee = try await cafe(store), lunch = try await cafe(store, paise: 640_00, "Mango Tree Tiffin Room")
        try await store.linkVisit(Self.first, to: coffee)
        let change = try await store.delete(coffee)
        // The visit found another payment, and a second visit was tied too.
        try await store.linkVisit(Self.first, to: lunch)
        try await store.linkVisit(Self.second, to: lunch)

        try await store.undo(change.undo)
        #expect(try await store.entryCount() == 2)
        #expect(try await links(store) == [Self.first: lunch, Self.second: lunch])

        // And a link made to an entry after a change survives undoing that change.
        let renamed = try await store.update(coffee, with: EntryDraft(
            amount: .inr(paise: 180_00), merchantName: "Kaapi Kiosk, Mylapore", categoryID: SpendingCategory.cafes,
            accountID: Fixture.card.id, paymentMethod: .card, occurredAt: Fixture.date(15, 13)
        ))
        try await store.linkVisit(Self.third, to: coffee)
        try await store.undo(renamed.undo)
        #expect(try await store.entry(coffee).merchantName == "Kaapi Kiosk")
        #expect(try await links(store) == [Self.first: lunch, Self.second: lunch, Self.third: coffee])
    }

    // MARK: - Leaving

    @Test("Links are in the export, and go with a disconnected source's entries and with everything erased")
    func leaving() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let alone) = try await store.record(WalletLedgerTests.tap("t1", "₹180.00", "Kaapi Kiosk", at: Fixture.date(14, 9))),
              case .created(let vouched) = try await store.record(WalletLedgerTests.tap("t2", "₹640.00", "Mango Tree Tiffin Room"))
        else { Issue.record(); return }
        try await store.ingest(MatchingTests.candidate("e2", paise: -640_00, merchant: "MANGO TREE TIFFIN ROOM", at: Fixture.date(15, 13, 1)))
        #expect(try await store.entryCount() == 2)
        try await store.linkVisit(Self.first, to: alone, sourceItemID: "t1")
        try await store.linkVisit(Self.second, to: vouched, sourceItemID: "t2")

        let export = try await store.export()
        #expect(export.visitLinks == (try await store.visitLinks()) && export.visitLinks.count == 2)
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(export)) as? [String: Any])
        #expect((json["visitLinks"] as? [Any])?.count == 2)

        // An entry something else vouches for stays, and so does its visit.
        try await store.disconnectSource(.wallet, removingEvidence: true, now: Fixture.now)
        #expect(try await store.entryCount() == 1)
        #expect(try await links(store) == [Self.second: vouched])

        try await store.eraseAllRecords(now: Fixture.now)
        #expect(try await store.visitLinks().isEmpty)
        #expect(try await store.entryCount() == 0)
    }
}
