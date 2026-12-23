import Foundation
import Testing
@testable import DaijinCore

@Suite("Today")
struct TodayTests {
    @Test("The largest change compares equal stretches of both weeks")
    func comparesEqualPeriods() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 10_00, category: SpendingCategory.other, at: Fixture.date(1))
        try await store.add(paise: 300_00, merchant: "Swiggy", at: Fixture.date(8, 20))
        // Later than "now" in last week, so it must not be compared.
        try await store.add(paise: 9_000_00, merchant: "Swiggy", at: Fixture.date(9, 21))
        try await store.add(paise: 800_00, merchant: "Swiggy", at: Fixture.date(15, 20))
        try await store.add(paise: 200_00, merchant: "Uber", at: Fixture.date(15, 9))

        let change = try #require(try await store.today(now: Fixture.now, calendar: Fixture.calendar).change)
        #expect(change.category.id == SpendingCategory.foodDelivery)
        #expect(change.current == .inr(paise: 800_00))
        #expect(change.previous == .inr(paise: 300_00))
        #expect(change.difference == .inr(paise: 500_00))

        // The claim opens exactly the purchases that make it up.
        let rows = try await store.confirmedRows(matching: LedgerFilter(
            interval: change.currentInterval, category: .category(change.category.id)
        ))
        #expect(rows.count == change.currentCount)
    }

    @Test("No trend is claimed when last week is only partly recorded")
    func incompleteHistory() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 300_00, merchant: "Swiggy", at: Fixture.date(9))
        try await store.add(paise: 900_00, merchant: "Swiggy", at: Fixture.date(15))
        #expect(try await store.today(now: Fixture.now, calendar: Fixture.calendar).change == nil)
    }

    @Test("A drop is not claimed while awaiting purchases could erase it")
    func uncertainDrop() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 10_00, category: SpendingCategory.other, at: Fixture.date(1))
        try await store.add(paise: 500_00, category: SpendingCategory.cafes, at: Fixture.date(8))
        let calendar = Fixture.calendar
        #expect(try await store.today(now: Fixture.now, calendar: calendar).change?.isIncrease == false)

        let pending = try await store.add(paise: 600_00, category: SpendingCategory.cafes)
        try await store.writer.write { db in
            try db.execute(sql: "UPDATE ledgerEntry SET lifecycle = 'provisional' WHERE id = ?", arguments: [pending])
        }
        #expect(try await store.today(now: Fixture.now, calendar: calendar).change == nil)
    }

    @Test("The weekly limit counts flexible spending only")
    func weeklyLimit() async throws {
        let store = try await LedgerStore.fixture()
        #expect(try await store.today(now: Fixture.now, calendar: Fixture.calendar).limit == nil)
        try await store.setWeeklyLimit(.inr(paise: 1_000_00))
        try await store.add(paise: 700_00, category: SpendingCategory.shopping)
        try await store.add(paise: 22_000_00, category: SpendingCategory.home)
        try await store.add(paise: 400_00, merchant: "Somewhere new")
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -5_000_00))

        let limit = try #require(try await store.today(now: Fixture.now, calendar: Fixture.calendar).limit)
        #expect(limit.spent == SpendingTotal(confirmed: .inr(paise: 1_100_00), awaiting: .zero))
        #expect(limit.remaining == .inr(paise: -100_00))
        // Left out of the limit, but never silently.
        #expect(limit.undecided == .inr(paise: 5_000_00))
    }

    @Test("An impossible opening balance is refused instead of blocking the ledger")
    func openingBalanceLimit() async throws {
        let store = try await LedgerStore.fixture()
        var card = Fixture.card
        for minor in [Int64.min, -EntryDraft.largestAmount.minorUnits - 1, .max] {
            card.openingBalanceMinor = minor
            await #expect(throws: LedgerError.amountTooLarge) { try await store.saveAccount(card) }
        }
        card.openingBalanceMinor = -EntryDraft.largestAmount.minorUnits
        try await store.saveAccount(card)
        try await store.add(paise: 1_00)
        let owed = try await store.today(now: Fixture.now, calendar: Fixture.calendar).cards.first?.outstanding
        #expect(owed == .inr(paise: EntryDraft.largestAmount.minorUnits + 1_00))
    }

    @Test("A card shows what is owed after repayments, apart from spending")
    func cardSummary() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 1_000_00)
        try await store.add(.refund, paise: 100_00)
        try await store.add(.cardRepayment, paise: 400_00, counterpart: Fixture.bank.id)
        let today = try await store.today(now: Fixture.now, calendar: Fixture.calendar)
        let card = try #require(today.cards.first)
        #expect(today.cards.count == 1)
        #expect(card.outstanding == .inr(paise: 500_00))
        #expect(card.lastRepayment == .inr(paise: 400_00))
        #expect(today.total.confirmed == .inr(paise: 900_00))
    }

    @Test("A purchase added this very second is part of the change")
    func addedNow() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 10_00, category: SpendingCategory.other, at: Fixture.date(1))
        try await store.add(paise: 500_00, merchant: "Swiggy", at: Fixture.now)
        let today = try await store.today(now: Fixture.now, calendar: Fixture.calendar)
        #expect(today.change?.current == today.total.confirmed)
        #expect(today.change?.currentCount == 1)
    }

    @Test("A card that starts with a balance is not in credit after paying it")
    func openingBalance() async throws {
        let store = try await LedgerStore.fixture()
        var card = Fixture.card
        card.openingBalanceMinor = -12_500_00
        try await store.saveAccount(card)
        // Without a funding account, only the card's side is recorded.
        try await store.add(.cardRepayment, paise: 12_500_00)
        let today = try await store.today(now: Fixture.now, calendar: Fixture.calendar)
        #expect(today.cards.first?.outstanding == .zero)
        #expect(today.total == .zero)
    }
}
