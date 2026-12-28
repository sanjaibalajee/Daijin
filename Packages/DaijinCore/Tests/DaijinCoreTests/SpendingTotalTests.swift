import Foundation
import Testing
@testable import DaijinCore

@Suite("One shared spending total")
struct SpendingTotalTests {
    @Test("Refunds reduce spending; repayments, transfers and income leave it alone")
    func movementsAreNotSpending() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 425_00, category: SpendingCategory.cafes)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))

        try await store.add(.refund, paise: 100_00, category: SpendingCategory.cafes)
        #expect(try await store.spending().confirmed == .inr(paise: 325_00))
        let cafes = LedgerFilter(category: .category(SpendingCategory.cafes))
        #expect(try await store.spending(matching: cafes).confirmed == .inr(paise: 325_00))

        try await store.add(.cardRepayment, paise: 325_00, counterpart: Fixture.bank.id)
        try await store.add(.ownTransfer, paise: 2_000_00, account: Fixture.bank.id, counterpart: Account.defaultCashID)
        try await store.add(.income, paise: 50_000_00, account: Fixture.bank.id)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 325_00), awaiting: .zero))
    }

    @Test("Fees are spending")
    func feesCount() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(.fee, paise: 236_00)
        #expect(try await store.spending().confirmed == .inr(paise: 236_00))
    }

    @Test("Failed and scheduled payments add zero", arguments: [
        LedgerEntry.Lifecycle.failed, .scheduled,
    ], [LedgerEntry.Kind.purchase, .fee, .unresolved])
    func uncountedLifecycles(lifecycle: LedgerEntry.Lifecycle, kind: LedgerEntry.Kind) async throws {
        let store = try await LedgerStore.fixture()
        try await store.insertRaw(kind, lifecycle, amount: .inr(paise: -649_00))
        #expect(try await store.spending() == .zero)
        #expect(try await store.reviewItems().isEmpty)
    }

    @Test("Provisional purchases and unidentified payments wait outside the confirmed total")
    func awaitingIsSeparate() async throws {
        let store = try await LedgerStore.fixture()
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -312_00))
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -5_000_00))
        try await store.insertRaw(.refund, .provisional, amount: .inr(paise: 90_00))
        let total = try await store.spending()
        #expect(total == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 5_312_00)))
    }

    @Test("A foreign amount stays out of rupee totals until it has a settlement")
    func foreignAmounts() async throws {
        let store = try await LedgerStore.fixture()
        try await store.insertRaw(.purchase, .confirmed, amount: Money(minorUnits: -20_00, currencyCode: "USD"))
        #expect(try await store.spending() == .zero)
    }

    @Test("Today, its days, Activity and the raw query report the same number")
    func everyScreenAgrees() async throws {
        let demo = try LedgerStore.inMemory(kind: .demo, now: Fixture.now)
        try await DemoLedger.seedIfEmpty(demo, now: Fixture.now, calendar: Fixture.calendar)
        let now = try await demo.currentDate()
        let today = try await demo.today(now: now, calendar: Fixture.calendar)
        let filter = LedgerFilter(interval: today.week)

        let query = try await demo.spending(matching: filter)
        let activity = try await demo.activity(matching: filter, calendar: Fixture.calendar)
        let evidence = try await demo.confirmedRows(matching: filter)
        let awaiting = try await demo.awaitingRows(matching: LedgerFilter(interval: today.week))

        #expect(today.total == query)
        #expect(activity.total == query)
        #expect(try Money.sum(today.days.map(\.total.confirmed)) == query.confirmed)
        #expect(try Money.sum(activity.days.map(\.total.confirmed)) == query.confirmed)
        #expect(try Money.sum(evidence.map(\.entry.amount)).magnitude == query.confirmed)
        #expect(try Money.sum(awaiting.map(\.entry.amount)).magnitude == query.awaiting)
        #expect(today.awaitingCount == awaiting.count)
    }

    @Test("Week boundaries are half-open")
    func weekBoundaries() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 1_00, at: Fixture.week.start)
        try await store.add(paise: 2_00, at: Fixture.week.end)
        try await store.add(paise: 4_00, at: Fixture.week.start.addingTimeInterval(-1))
        #expect(try await store.spending(matching: LedgerFilter(interval: Fixture.week)).confirmed == .inr(paise: 1_00))
    }

    @Test("₹425 seen four ways counts once in every arrival order")
    func evidenceNeverDoubleCounts() async throws {
        let sources: [(PaymentObservation.Source, LedgerEntry.Lifecycle)] = [
            (.wallet, .provisional), (.sms, .confirmed), (.email, .confirmed), (.statement, .posted),
        ]
        for order in permutations(Array(sources.indices)) {
            let store = try await LedgerStore.fixture()
            let id = try await store.insertRaw(.purchase, sources[order[0]].1, amount: .inr(paise: -425_00))
            for index in order {
                let observation = Self.observation(for: id, source: sources[index].0, status: sources[index].1)
                #expect(try await store.attach(observation, now: Fixture.now))
            }
            #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
            #expect(try await store.entry(id).lifecycle == .posted)
            #expect(try await store.detail(for: id).observations.count == 4)
        }
    }

    @Test("The same source item is a replay, whatever it says the second time")
    func replays() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -425_00))
        let first = Self.observation(for: id, source: .email, status: .confirmed)
        let again = Self.observation(for: id, source: .email, status: .posted)
        #expect(try await store.attach(first))
        #expect(try await !store.attach(again))
        #expect(try await store.entry(id).lifecycle == .confirmed)
    }

    @Test("Two equal meals six hours apart stay two purchases")
    func similarPurchasesAreKept() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 100_00, merchant: "Cafe", at: Fixture.date(15, 9))
        try await store.add(paise: 100_00, merchant: "Cafe", at: Fixture.date(15, 15))
        #expect(try await store.spending().confirmed == .inr(paise: 200_00))
    }

    private static func observation(
        for id: LedgerEntry.ID,
        source: PaymentObservation.Source,
        status: LedgerEntry.Lifecycle
    ) -> PaymentObservation {
        PaymentObservation(
            entryID: id, source: source, transport: .shortcut, sourceScope: "test", sourceItemID: "item-1",
            amount: .inr(paise: -425_00), merchantText: "Corner shop", status: status,
            eventAt: Fixture.date(15), receivedAt: Fixture.date(15), parserVersion: "test"
        )
    }

    private func permutations(_ items: [Int]) -> [[Int]] {
        guard items.count > 1 else { return [items] }
        return items.flatMap { item in
            permutations(items.filter { $0 != item }).map { [item] + $0 }
        }
    }

    @Test("Credit and debit card payments are told apart by the account that paid")
    func cardKinds() async throws {
        let store = try await LedgerStore.fixture()
        let credit = try await store.add(paise: 100_00, account: Fixture.card.id)
        let debit = try await store.add(paise: 40_00, account: Fixture.bank.id)
        for (kind, id, paise) in [(Account.Kind.creditCard, credit, Int64(100_00)), (.bank, debit, 40_00)] {
            let filter = LedgerFilter(paymentMethod: .card, accountKind: kind)
            #expect(try await store.spending(matching: filter).confirmed == .inr(paise: paise))
            #expect(try await store.activity(matching: filter, calendar: Fixture.calendar).days.flatMap(\.rows).map(\.id) == [id])
        }
    }
}
