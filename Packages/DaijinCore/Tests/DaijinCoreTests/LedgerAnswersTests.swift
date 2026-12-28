import Foundation
import Testing
@testable import DaijinCore

@Suite("Answers that hold for later payments (made-up names only)")
struct LedgerAnswersTests {
    /// Money sent to a person or a UPI ID, which nobody can tell the purpose of.
    private func sent(_ id: String, _ paise: Int64 = -500_00, to payee: String = "Ananya Rao", day: Int) -> ObservationCandidate {
        var candidate = MatchingTests.candidate(
            id, source: .sms, paise: paise, merchant: payee, account: Fixture.bank.id, at: Fixture.date(day, 13)
        )
        candidate.kind = .unresolved
        candidate.paymentMethod = .upi
        return candidate
    }

    private func pay(_ candidate: ObservationCandidate, in store: LedgerStore) async throws -> LedgerEntry.ID {
        try #require(try await store.ingest(candidate, now: Fixture.now).entryID)
    }

    // MARK: - Payees

    @Test("Always for a person settles what waits and what comes, until it is forgotten")
    func always() async throws {
        let store = try await LedgerStore.fixture()
        let first = try await pay(sent("1", day: 10), in: store), second = try await pay(sent("2", -300_00, day: 12), in: store)
        let other = try await pay(sent("3", to: "Bala Iyer", day: 12), in: store)
        let payee = try #require(try await store.payee(of: second))
        #expect(payee.name == "Ananya Rao" && payee.otherPayments == 1 && payee.waiting.map(\.id) == [first] && payee.rule == nil)

        let undo = try await store.alwaysSettle([second], as: .spending(SpendingCategory.groceries), now: Fixture.now)
        for id in [first, second] {
            let entry = try await store.entry(id)
            #expect(entry.kind == .purchase && entry.categoryID == SpendingCategory.groceries)
        }
        #expect(try await store.entry(other).kind == .unresolved)
        #expect(try await store.payeeRules().map(\.answer) == [.spending(SpendingCategory.groceries)])

        // Both the answers and the rule go back together.
        try await store.undo(undo)
        #expect(try await store.entry(first).kind == .unresolved)
        #expect(try await store.payeeRules().isEmpty)

        _ = try await store.alwaysSettle([second], as: .spending(SpendingCategory.groceries), now: Fixture.now)
        let later = try await pay(sent("4", -200_00, day: 15), in: store)
        #expect(try await store.entry(later).categoryID == SpendingCategory.groceries)
        #expect(try await store.spending().confirmed == .inr(paise: 1_000_00))

        let rule = try #require(try await store.payee(of: later)?.rule)
        let forgotten = try await store.forgetPayee(rule.payeeKey)
        let last = try await pay(sent("5", -100_00, day: 16), in: store)
        #expect(try await store.entry(last).kind == .unresolved)
        #expect(try await store.entry(later).kind == .purchase)
        try await store.undo(forgotten)
        #expect(try await store.payeeRules() == [rule])
    }

    @Test("Money that stays the user's own is never spending, whichever UPI ID it goes to by rule")
    func ownTransfer() async throws {
        let store = try await LedgerStore.fixture()
        let mine = "9000000001@okbank", theirs = "9000000002@okbank"
        let first = try await pay(sent("1", to: mine, day: 10), in: store)
        _ = try await store.alwaysSettle([first], as: .ownTransfer, now: Fixture.now)
        let again = try await pay(sent("2", to: mine, day: 12), in: store), other = try await pay(sent("3", to: theirs, day: 13), in: store)
        #expect(try await store.entry(again).kind == .ownTransfer)
        // Another number at the same bank is another payee.
        #expect(try await store.entry(other).kind == .unresolved)
        #expect(try await store.spending().confirmed == .zero)
        #expect(try await store.payeeRules().map(\.answer) == [.ownTransfer])
    }

    @Test("A payment that names nobody can't be remembered, and nothing changes")
    func unnamedPayee() async throws {
        let store = try await LedgerStore.fixture()
        let named = try await pay(sent("1", day: 10), in: store), unnamed = try await pay(sent("2", to: "", day: 12), in: store)
        #expect(try await store.payee(of: unnamed) == nil)
        await #expect(throws: LedgerError.merchantCannotBeRemembered) {
            _ = try await store.alwaysSettle([named, unnamed], as: .ownTransfer, now: Fixture.now)
        }
        #expect(try await store.entry(named).kind == .unresolved)
        #expect(try await store.payeeRules().isEmpty)
    }

    // MARK: - Visits

    private func cafe(_ store: LedgerStore, _ name: String = "Kaapi Kiosk", day: Int) async throws -> LedgerEntry.ID {
        try await store.add(paise: 180_00, merchant: name, category: SpendingCategory.cafes, at: Fixture.date(day, 13))
    }

    private func waiting(_ store: LedgerStore) async throws -> [LedgerEntry.ID] {
        try await store.unlinkedEatingOutPayments().map(\.entryID)
    }

    @Test("One payment can be no visit, and it still counts as spending")
    func notVisit() async throws {
        let store = try await LedgerStore.fixture()
        let first = try await cafe(store, day: 14), second = try await cafe(store, day: 15)
        let undo = try await store.setNotVisit(first, now: Fixture.now)
        #expect(try await waiting(store) == [second])
        #expect(try await store.eatingOutPayments().map(\.entryID) == [second])
        #expect(try await store.spending().confirmed == .inr(paise: 360_00))
        try await store.undo(undo)
        #expect(try await waiting(store) == [first, second])
    }

    @Test("Every payment of the sample can be put aside and brought back")
    func notVisitInTheSample() async throws {
        let store = try LedgerStore.inMemory(kind: .demo, now: .now)
        try await DemoLedger.seedIfEmpty(store, now: .now, calendar: Fixture.calendar)
        let before = try await waiting(store)
        #expect(!before.isEmpty)
        for id in before {
            let undo = try await store.setNotVisit(id)
            #expect(try await !waiting(store).contains(id))
            try await store.undo(undo)
            #expect(try await waiting(store) == before)
        }
    }

    @Test("A shop can be never a visit, but a visit that is there stays")
    func neverVisit() async throws {
        let store = try await LedgerStore.fixture()
        let first = try await cafe(store, day: 13), visited = try await cafe(store, day: 14), other = try await cafe(store, "Mango Tree Cafe", day: 15)
        let visit = Visit.ID("v1")
        try await store.linkVisit(visit, to: visited, now: Fixture.now)
        let undo = try await store.neverVisit(shopOf: first, now: Fixture.now)
        #expect(try await waiting(store) == [other])
        #expect(try await store.eatingOutPayments().map(\.entryID) == [visited, other])
        #expect(try await store.visitLinks(of: visited).map(\.visitID) == [visit])
        #expect(try await store.visitLinks(of: first).isEmpty)
        // And the next payment there.
        let next = try await cafe(store, day: 16)
        #expect(try await waiting(store) == [other])

        let shop = try #require(try await store.shopsWithoutVisits().first)
        #expect(shop.merchantName == "Kaapi Kiosk")
        let allowed = try await store.allowVisits(atShop: shop.merchantKey)
        #expect(try await waiting(store) == [first, other, next])
        try await store.undo(allowed)
        #expect(try await store.shopsWithoutVisits() == [shop])
        try await store.undo(undo)
        #expect(try await store.shopsWithoutVisits().isEmpty)
    }

    @Test("What was no visit still isn't after a merge", arguments: [true, false])
    func mergedNotVisit(marksFirst: Bool) async throws {
        let store = try await LedgerStore.fixture()
        guard case .created(let first) = try await store.ingest(MatchingTests.candidate("s", source: .sms)),
              case .needsReview(let second) = try await store.ingest(MatchingTests.candidate("e", merchant: "Blue Lantern Foods"))
        else { Issue.record(); return }
        _ = try await store.setNotVisit(marksFirst ? first : second, now: Fixture.now)
        let pair = try #require(try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }.first)
        let merged = try await store.mergeDuplicate(pair.link.id, now: Fixture.now)
        #expect(try await store.export().notVisits.map(\.entryID) == [merged.entryID])
    }

    // MARK: - Leaving

    @Test("Every answer is in the export, and erasing takes all of them")
    func exportAndErase() async throws {
        let store = try await LedgerStore.fixture()
        let person = try await pay(sent("1", day: 10), in: store), gone = try await pay(sent("2", to: "Bala Iyer", day: 12), in: store)
        let coffee = try await cafe(store, day: 14)
        _ = try await store.alwaysSettle([person], as: .ownTransfer, now: Fixture.now)
        _ = try await store.setNotVisit(coffee, now: Fixture.now)
        _ = try await store.neverVisit(shopOf: coffee, now: Fixture.now)
        _ = try await store.delete(gone, now: Fixture.now)
        let export = try await store.export()
        #expect(export.payeeRules.count == 1 && export.notVisits.count == 1 && export.shopsWithoutVisits.count == 1)
        #expect(export.deletedPayments.map(\.amount) == [.inr(paise: -500_00)])

        try await store.eraseAllRecords(now: Fixture.now)
        let empty = try await store.export()
        #expect(empty.payeeRules.isEmpty && empty.notVisits.isEmpty && empty.shopsWithoutVisits.isEmpty && empty.deletedPayments.isEmpty)
    }
}
