import Foundation
import GRDB
import Testing
@testable import DaijinCore

/// One invented week, told in many orders: taps, bank messages, photos, a
/// declined card, a refund, a merge and its undo, deletes and their undos.
@Suite("The keeper ends in one place whatever order things arrive in (made-up places only)")
struct JournalKeeperOrderTests {
    enum Step: String, CaseIterable, Sendable {
        /// Coffee at a café the user placed: the bank's SMS, deleted and put back.
        case coffee, deleteCoffee, undoDeleteCoffee
        /// Another one there, typed by hand.
        case coffeeAgain
        /// A lunch photographed, its bill, and a taxi paid for within the three hours.
        case lunchPhoto, lunchBill, taxi
        /// A dinner photographed, its bill, part of it refunded, the photo deleted and put back.
        case dinnerPhoto, dinnerBill, refund, deleteDinnerPhoto, undoDeleteDinnerPhoto
        /// A tap that was declined, the retry from another account, and the photo taken in the tap's window.
        case tap, decline, retry, tapPhoto
        /// One tea entered twice, merged, and found to be two after all.
        case typedTea, alertTea, mergeTea, undoMerge

        /// What has to have happened first, in life as here.
        var after: [Step] {
            switch self {
            case .deleteCoffee: [.coffee]
            case .undoDeleteCoffee: [.deleteCoffee]
            case .refund: [.dinnerBill]
            case .deleteDinnerPhoto: [.dinnerPhoto]
            case .undoDeleteDinnerPhoto: [.deleteDinnerPhoto]
            case .decline, .tapPhoto: [.tap]
            case .retry: [.decline]
            case .alertTea: [.typedTea]
            case .mergeTea: [.alertTea]
            case .undoMerge: [.mergeTea]
            default: []
            }
        }
    }

    /// A fixed sequence of numbers, so a failing order can be run again.
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    /// An order in which every step comes after the ones it needs.
    static func order(_ dice: inout Dice) -> [Step] {
        var left = Step.allCases, done: [Step] = []
        while !left.isEmpty {
            let ready = left.filter { step in step.after.allSatisfy(done.contains) }
            let next = ready[Int(dice.next() >> 33) % ready.count]
            done.append(next)
            left.removeAll { $0 == next }
        }
        return done
    }

    static let tapAt = Fixture.date(14, 16)
    static let dinner = Visit.ID("dinner")

    /// Both files for one telling, and what later steps need from earlier ones.
    struct World {
        let journal: JournalStore, ledger: LedgerStore
        var entries: [Step: LedgerEntry.ID] = [:]
        var undos: [Step: LedgerUndo] = [:]
        var photoUndo: JournalUndo?

        init() async throws {
            journal = try await JournalStore.fixture()
            ledger = try await WalletLedgerTests.store()
            try await Kept.remember("Kaapi Kiosk", at: Spots.kiosk, in: journal)
            try await Kept.remember("Lakeside Cafe", at: Spots.kiosk, in: journal)
            try await Kept.remember("Coffee", at: Spots.garage, in: journal)
            try await Kept.remember("Cafe Mocha", at: Spots.garage, in: journal)
        }

        private func entry(_ step: Step) throws -> LedgerEntry.ID {
            guard let id = entries[step] else { throw LedgerError.entryNotFound }
            return id
        }

        private func undo(_ step: Step) throws -> LedgerUndo {
            guard let undo = undos[step] else { throw LedgerError.changedSinceUndo }
            return undo
        }

        mutating func apply(_ step: Step) async throws {
            switch step {
            case .coffee:
                entries[step] = try await Kept.paid(ledger, "c1", "KAAPI KIOSK", paise: 180_00, at: Fixture.date(10, 9, 10))
            case .deleteCoffee:
                undos[step] = try await ledger.delete(try entry(.coffee)).undo
            case .undoDeleteCoffee:
                try await ledger.undo(try undo(.deleteCoffee))
            case .coffeeAgain:
                entries[step] = try await Kept.typed(ledger, "Kaapi Kiosk", paise: 150_00, at: Fixture.date(11, 9))

            case .lunchPhoto:
                try await Kept.photo(journal, Fixture.date(12, 13), "lunch", at: Spots.tiffin.id)
            case .lunchBill:
                entries[step] = try await Kept.paid(ledger, "l1", "HILL VIEW RESTAURANT", paise: 640_00, at: Fixture.date(12, 13, 45))
            case .taxi:
                entries[step] = try await Kept.paid(ledger, "x1", "CITY CABS", paise: 220_00, at: Fixture.date(12, 14, 30), eatingOut: false)

            case .dinnerPhoto:
                try await Kept.photo(journal, Fixture.date(13, 20), JournalKeeperOrderTests.dinner.rawValue, at: Spots.brewery.id)
            case .dinnerBill:
                entries[step] = try await Kept.paid(ledger, "d1", "HOP YARD RESTAURANT", paise: 1_150_00, at: Fixture.date(13, 21, 30))
            case .refund:
                let bill = try entry(.dinnerBill)
                let back = try await ledger.insertRaw(
                    .refund, .confirmed, amount: .inr(paise: 300_00), merchant: "HOP YARD RESTAURANT", at: Fixture.date(14, 10)
                )
                try await ledger.writer.write { db in
                    try EntryLink(kind: .refundOf, from: back, to: bill, state: .accepted, createdAt: Fixture.now).insert(db)
                }
            case .deleteDinnerPhoto:
                photoUndo = try await journal.deleteVisit(JournalKeeperOrderTests.dinner, now: Fixture.now)
            case .undoDeleteDinnerPhoto:
                guard let photoUndo else { throw JournalError.changedSinceUndo }
                try await journal.undo(photoUndo, now: Fixture.now)

            case .tap:
                entries[step] = try await Kept.tap(ledger, journal, "t1", "₹250.00", "Lakeside Cafe", at: JournalKeeperOrderTests.tapAt)
            case .decline:
                try await ledger.ingest(MatchingTests.candidate(
                    "t1-declined", paise: -250_00, merchant: "Lakeside Cafe", status: .failed, at: JournalKeeperOrderTests.tapAt + 60
                ))
            case .retry:
                let at = JournalKeeperOrderTests.tapAt + 180
                entries[step] = try await Kept.paid(ledger, "r1", "LAKESIDE CAFE", paise: 250_00, account: Fixture.bank.id, at: at)
                let opening = try await journal.openWindow(
                    CaptureWindow(sourceItemID: "r1", openedAt: at, merchantKey: MerchantIdentity(name: "LAKESIDE CAFE").key), now: at
                )
                #expect(opening.shouldPrompt == false, "one dinner, one prompt")
            case .tapPhoto:
                try await Kept.photo(journal, JournalKeeperOrderTests.tapAt + 300, "tapped", at: Spots.kiosk.id, window: "t1")

            case .typedTea:
                entries[step] = try await Kept.typed(ledger, "Coffee", paise: 425_00, at: Fixture.date(8, 11))
            case .alertTea:
                guard case .needsReview(let id) = try await ledger.ingest(MatchingTests.candidate("tea", at: Fixture.date(8, 13))) else {
                    throw LedgerError.entryNotFound
                }
                try await Kept.eatingOut(id, in: ledger)
                entries[step] = id
            case .mergeTea:
                let tea: Set<LedgerEntry.ID> = [try entry(.typedTea), try entry(.alertTea)]
                var pair: ReviewItem.DuplicatePair?
                for case .possibleDuplicate(let found) in try await ledger.reviewItems()
                where tea == Set([found.link.fromEntryID, found.link.toEntryID]) { pair = found }
                guard let pair else { throw LedgerError.entryNotFound }
                undos[step] = try await ledger.mergeDuplicate(pair.link.id).undo
            case .undoMerge:
                try await ledger.undo(try undo(.mergeTea))
            }
        }

        // MARK: What must always hold

        /// What the spending query itself says these entries add: their own
        /// lines and those of the refunds tied to them.
        func ownTotal(of entryIDs: Set<LedgerEntry.ID>) async throws -> SpendingTotal {
            try await ledger.writer.read { db in
                let refunds = try EntryLink
                    .filter(Column("kind") == EntryLink.Kind.refundOf.rawValue && Column("state") == EntryLink.State.accepted.rawValue)
                    .fetchAll(db)
                    .filter { entryIDs.contains($0.toEntryID) }
                    .map(\.fromEntryID)
                let counted = entryIDs.union(refunds)
                return try SpendingLedger.total(of: SpendingLedger.fetchLines(db, matching: .everything).filter { counted.contains($0.entryID) })
            }
        }

        func check(_ label: String) async throws {
            let live = try await Kept.live(journal)
            let links = try await ledger.visitLinks()
            #expect(Set(links.map(\.visitID)).count == links.count, "a visit with two payments \(label)")
            let held = links.filter { live.contains($0.visitID) }
            #expect(Set(held.map(\.entryID)).count == held.count, "a payment behind two visits \(label)")
            let behind = Dictionary(uniqueKeysWithValues: held.map { ($0.visitID, $0.entryID) })
            for place in try await journal.places() {
                guard let page = try await journal.placePage(place.id) else { continue }
                let entries = Set(page.visitIDs.compactMap { behind[$0] })
                let shown = try await ledger.visitSpending(for: page.visitIDs)
                let own = try await ownTotal(of: entries)
                #expect(shown == own, "\(place.name) \(label)")
                // And the figures under each visit add up to the one over the place.
                let each = try await ledger.visitPayments(for: page.visitIDs).values.map(\.spent)
                let confirmed = try Money.sum(each.map(\.confirmed)), awaiting = try Money.sum(each.map(\.awaiting))
                #expect(SpendingTotal(confirmed: confirmed, awaiting: awaiting) == shown, "\(place.name) \(label)")
            }
        }

        /// Everything that should not depend on the order, without the
        /// identifiers that are made up anew in each telling.
        func summary() async throws -> [String] {
            let links = try await ledger.visitLinks()
            let behind = Dictionary(uniqueKeysWithValues: links.map { ($0.visitID, $0.entryID) })
            let entries = Dictionary(uniqueKeysWithValues: try await ledger.export().entries.map { ($0.id, $0) })
            func words(_ entry: LedgerEntry) -> String {
                "\(entry.merchantName) \(entry.amountMinor) \(entry.kind.rawValue) \(entry.lifecycle.rawValue) \(Int(entry.occurredAt.timeIntervalSince(Fixture.date(1))))"
            }
            var lines = entries.values.map { "entry: \(words($0))" }
            let payments = try await ledger.visitPayments(for: links.map(\.visitID))
            for visit in try await journal.visits() {
                var line = "visit: \(visit.placeID?.rawValue ?? "-") \(visit.origin.rawValue) \(Int(visit.startedAt.timeIntervalSince(Fixture.date(1))))"
                line += " photo \(visit.moment != nil) pairing \(visit.pairing?.rawValue ?? "-") note \(visit.note)"
                if let entry = behind[visit.id].flatMap({ entries[$0] }) {
                    let spent = payments[visit.id]?.spent ?? .zero
                    line += " paid by \(words(entry)) adding \(spent.confirmed.minorUnits)+\(spent.awaiting.minorUnits)"
                }
                lines.append(line)
            }
            lines.append("links: \(links.count)")
            return lines.sorted()
        }
    }

    @Test("Told in any order, with the keeper run after every step, the week ends the same")
    func anyOrder() async throws {
        var dice = Dice(state: 27)
        var orders = [Step.allCases]
        for _ in 0..<11 { orders.append(Self.order(&dice)) }
        var first: [String]?

        for order in orders {
            let label = "in \(order.map(\.rawValue).joined(separator: " "))"
            var world = try await World()
            for step in order {
                try await world.apply(step)
                try await Kept.keep(world.journal, world.ledger, "after \(step.rawValue) \(label)")
                try await world.check("after \(step.rawValue) \(label)")
            }
            // And twice more at the end.
            #expect(try await Kept.keep(world.journal, world.ledger, label).isEmpty, "\(label)")
            let summary = try await world.summary()
            if let first { #expect(summary == first, "\(label)") } else { first = summary }
        }

        // The telling everybody agrees on is also the right one.
        var world = try await World()
        for step in Step.allCases { try await world.apply(step) }
        try await Kept.keep(world.journal, world.ledger)
        #expect(try await world.summary() == first)
        func spent(at place: Place) async throws -> SpendingTotal {
            try await world.ledger.visitSpending(for: try #require(try await world.journal.placePage(place.id)).visitIDs)
        }
        // Two coffees and the retry of the declined tap; a lunch nobody can pair; a dinner less its refund; two teas.
        #expect(try await spent(at: Spots.kiosk) == SpendingTotal(confirmed: .inr(paise: 580_00), awaiting: .zero))
        #expect(try await spent(at: Spots.tiffin) == .zero)
        #expect(try await spent(at: Spots.brewery) == SpendingTotal(confirmed: .inr(paise: 850_00), awaiting: .zero))
        #expect(try await spent(at: Spots.garage) == SpendingTotal(confirmed: .inr(paise: 850_00), awaiting: .zero))
        #expect(try await world.journal.visits().count == 7)
        #expect(try await world.ledger.visitLinks().count == 6)
    }
}
