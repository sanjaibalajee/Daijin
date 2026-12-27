import Foundation
import Testing
@testable import DaijinCore

/// "Now" is Wednesday 16 December 2026, 6 in the evening. See `Fixture`.
@Suite("Dashboard: ways to pay, money in and out, monthly budget")
struct DashboardTests {
    private let calendar = Fixture.calendar
    private var week: SpendingPeriod { SpendingPeriod(.week, containing: Fixture.now, calendar: calendar) }
    private var month: SpendingPeriod { SpendingPeriod(.month, containing: Fixture.now, calendar: calendar) }

    private func report(_ store: LedgerStore, _ period: SpendingPeriod, now: Date = Fixture.now) async throws -> SpendingReport {
        try await store.spendingReport(for: period, now: now, calendar: calendar)
    }

    private func pay(
        _ store: LedgerStore, _ paise: Int64, from account: Account.ID, by method: LedgerEntry.PaymentMethod, day: Int = 15,
        kind: LedgerEntry.Kind = .purchase
    ) async throws {
        _ = try await store.add(EntryDraft(
            kind: kind, amount: .inr(paise: paise), merchantName: "Shop \(paise)", categoryID: nil, accountID: account,
            paymentMethod: method, occurredAt: Fixture.date(day)
        ), now: Fixture.now)
    }

    // MARK: - Ways to pay

    @Test("Each payment has one way, by account and method", arguments: [
        (Account.Kind.creditCard, LedgerEntry.PaymentMethod.card, PaymentWay.creditCard), (.creditCard, .applePay, .creditCard),
        (.creditCard, .upi, .creditCard), (.bank, .card, .debitCard), (.bank, .applePay, .debitCard), (.bank, .upi, .upi),
        (.bank, .bankTransfer, .bankTransfer), (.cash, .cash, .cash),
    ])
    func ways(kind: Account.Kind, method: LedgerEntry.PaymentMethod, way: PaymentWay) async throws {
        #expect(PaymentWay(account: kind, method: method) == way)
        // The ledger's own rule says the same.
        let store = try await LedgerStore.fixture()
        let account = switch kind {
        case .creditCard: Fixture.card.id
        case .bank: Fixture.bank.id
        case .cash: Account.defaultCashID
        }
        try await pay(store, 100_00, from: account, by: method)
        #expect(try await report(store, week).ways == [WaySpending(way: way, total: SpendingTotal(confirmed: .inr(paise: 100_00), awaiting: .zero))])
    }

    @Test("Ways and accounts each add up to the total, and each opens exactly its own payments", arguments: [SpendingPeriod.Unit.week, .month])
    func partsMakeTheWhole(unit: SpendingPeriod.Unit) async throws {
        let store = try await LedgerStore.fixture()
        try await pay(store, 1_234_50, from: Fixture.card.id, by: .card)
        try await pay(store, 99_99, from: Fixture.card.id, by: .applePay, day: 14)
        try await pay(store, 45_00, from: Fixture.card.id, by: .upi)
        try await pay(store, 300_00, from: Fixture.card.id, by: .card, day: 16, kind: .refund)
        try await pay(store, 640_00, from: Fixture.bank.id, by: .card)
        try await pay(store, 80_00, from: Fixture.bank.id, by: .upi)
        try await pay(store, 22_000_00, from: Fixture.bank.id, by: .bankTransfer, day: 2)
        try await pay(store, 20_00, from: Account.defaultCashID, by: .cash)
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -60_00), at: Fixture.date(16, 9))
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -500_00), account: Fixture.bank.id)
        try await store.insertRaw(.purchase, .failed, amount: .inr(paise: -999_00))
        try await store.add(.cardRepayment, paise: 1_000_00, counterpart: Fixture.bank.id)
        try await store.add(.ownTransfer, paise: 2_000_00, account: Fixture.bank.id, counterpart: Account.defaultCashID)

        let period = unit == .week ? week : month
        let report = try await report(store, period)
        #expect(report.total.awaiting == .inr(paise: 560_00) && report.awaitingCount == 2)
        for parts in [report.ways.map(\.total), report.accounts.map(\.total), report.days.map(\.total)] {
            #expect(try Money.sum(parts.map(\.confirmed)) == report.total.confirmed)
            #expect(try Money.sum(parts.map(\.awaiting)) == report.total.awaiting)
        }
        #expect(report.days.count == (unit == .week ? 7 : 31))
        #expect(report.ways.map(\.way) == PaymentWay.allCases.filter { unit == .month || $0 != .bankTransfer })
        for part in report.ways {
            let filter = LedgerFilter(interval: period.interval, way: part.way)
            #expect(try await store.spending(matching: filter) == part.total)
            #expect(try await store.activity(matching: filter, calendar: calendar).total == part.total)
        }
        for part in report.accounts {
            #expect(try await store.spending(matching: LedgerFilter(interval: period.interval, accountID: part.account.id)) == part.total)
        }
        #expect(report.recent.count == 5)
        #expect(zip(report.recent, report.recent.dropFirst()).allSatisfy { $0.entry.occurredAt >= $1.entry.occurredAt })
    }

    // MARK: - Money in and out

    @Test("Money in is only what truly came in, and a bill paid from the bank counts once")
    func cashFlow() async throws {
        let store = try await LedgerStore.fixture()
        try await pay(store, 700_00, from: Fixture.card.id, by: .card)
        try await pay(store, 200_00, from: Fixture.card.id, by: .card, kind: .refund)
        try await store.insertRaw(.income, .confirmed, amount: .inr(paise: 50_000_00), account: Fixture.bank.id)
        try await store.insertRaw(.income, .provisional, amount: .inr(paise: 75_00), account: Fixture.bank.id)
        try await store.insertRaw(.income, .failed, amount: .inr(paise: 11_00), account: Fixture.bank.id)
        try await store.insertRaw(.income, .confirmed, amount: Money(minorUnits: 9_00, currencyCode: "USD"), account: Fixture.bank.id)
        // Both sides known: one payment. The other two have only one side here.
        try await store.add(.cardRepayment, paise: 1_000_00, counterpart: Fixture.bank.id)
        try await store.insertRaw(.cardRepayment, .confirmed, amount: .inr(paise: 300_00))
        try await store.insertRaw(.cardRepayment, .confirmed, amount: .inr(paise: -40_00), account: Fixture.bank.id)
        try await store.add(.ownTransfer, paise: 2_000_00, account: Fixture.bank.id, counterpart: Account.defaultCashID)

        let report = try await report(store, week)
        #expect(report.flow == CashFlow(
            arrived: .inr(paise: 50_000_00), arriving: .inr(paise: 75_00), spent: report.total, cardBills: .inr(paise: 1_340_00)
        ))
        #expect(report.total.confirmed == .inr(paise: 500_00))
        #expect(report.flow.difference == .inr(paise: 49_500_00))
        // Each line opens what it is made of.
        let arrived = try await store.moneyInRows(in: week.interval), bills = try await store.billPaymentRows(in: week.interval)
        #expect(arrived.map(\.entry.amountMinor).sorted() == [75_00, 50_000_00])
        #expect(bills.reduce(0) { $0 + abs($1.entry.amountMinor) } == 1_340_00)
    }

    @Test("History starts with the ledger, marks the month it began in, and agrees with each month's report")
    func history() async throws {
        let store = try await LedgerStore.fixture()
        #expect(try await store.history(through: month, calendar: calendar).isEmpty)
        try await store.add(paise: 100_00, at: Fixture.date(20, month: 10))
        try await store.add(paise: 200_00, at: Fixture.date(3))
        try await store.insertRaw(.income, .confirmed, amount: .inr(paise: 900_00), account: Fixture.bank.id, at: Fixture.date(5, month: 11))

        let history = try await store.history(through: month, calendar: calendar)
        #expect(history.map(\.flow.spent.confirmed.minorUnits) == [100_00, 0, 200_00])
        #expect(history.map(\.flow.arrived.minorUnits) == [0, 900_00, 0])
        #expect(history.map(\.isPartial) == [true, false, false])
        for item in history { #expect(try await report(store, item.period).flow == item.flow) }
        #expect(try await store.history(through: month, count: 2, calendar: calendar).count == 2)
    }

    // MARK: - Monthly budget

    @Test("A new budget starts with its month, and past months keep theirs")
    func budgetHistory() async throws {
        let store = try await LedgerStore.fixture()
        let november = month.previous(calendar), october = november.previous(calendar), january = month.next(calendar)
        func budgets() async throws -> [Int64?] {
            var all: [Int64?] = []
            for period in [october, november, month, january] {
                all.append(try await store.monthlyBudget(for: period, calendar: calendar)?.minorUnits)
            }
            return all
        }
        #expect(try await budgets() == [nil, nil, nil, nil])
        // Turning off what was never on leaves nothing behind.
        try await store.setMonthlyBudget(nil, from: month, calendar: calendar)
        #expect(try await store.export().monthlyBudgets.isEmpty)

        try await store.setMonthlyBudget(.inr(paise: 30_000_00), from: november, calendar: calendar)
        try await store.setMonthlyBudget(.inr(paise: 40_000_00), from: month, calendar: calendar)
        #expect(try await budgets() == [nil, 30_000_00, 40_000_00, 40_000_00])
        try await store.setMonthlyBudget(.inr(paise: 45_000_00), from: month, calendar: calendar)
        #expect(try await budgets() == [nil, 30_000_00, 45_000_00, 45_000_00])
        try await store.setMonthlyBudget(nil, from: month, calendar: calendar)
        #expect(try await budgets() == [nil, 30_000_00, nil, nil])

        #expect(try await store.export().monthlyBudgets.map(\.firstMonth) == [202611, 202612])
        #expect(try await store.monthlyBudget(for: week, calendar: calendar) == nil)
        await #expect(throws: LedgerError.unsupportedEdit) { try await store.setMonthlyBudget(.inr(paise: 1), from: week, calendar: calendar) }
        await #expect(throws: LedgerError.amountMustBePositive) { try await store.setMonthlyBudget(.zero, from: month, calendar: calendar) }
        try await store.eraseAllRecords(now: Fixture.now)
        #expect(try await budgets() == [nil, nil, nil, nil])
    }

    @Test("Pace is an even share of the days so far, in whole paise, and ends with the month")
    func budgetPace() async throws {
        let store = try await LedgerStore.fixture()
        try await store.setMonthlyBudget(.inr(paise: 31_000_00), from: month.previous(calendar), calendar: calendar)
        try await store.add(paise: 18_000_00, at: Fixture.date(10))
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -900_00), at: Fixture.date(16, 9))

        let status = try #require(try await report(store, month).budget)
        // The 16th of 31 days.
        #expect(status.pace == .inr(paise: 16_000_00) && status.overPace == .inr(paise: 2_000_00))
        #expect(status.daysLeft == 16 && status.remaining == .inr(paise: 13_000_00))
        // Awaiting is beside it, never in it.
        #expect(status.spent.awaiting == .inr(paise: 900_00))
        #expect(status.remainingAfterAwaiting == .inr(paise: 12_100_00) && status.perDay == .inr(paise: 756_25))

        let before = try #require(try await report(store, month.previous(calendar)).budget)
        #expect(before.pace == nil && before.overPace == nil && before.daysLeft == 0 && before.remaining == .inr(paise: 31_000_00))
        #expect(before.perDay == nil)
        #expect(try await report(store, week).budget == nil)
        #expect(BudgetStatus.share(of: .inr(paise: 100), days: 1, outOf: 3) == .inr(paise: 33))
        let largest = EntryDraft.largestAmount
        #expect(BudgetStatus.share(of: largest, days: 31, outOf: 31) == largest)
    }

    @Test("Nothing is called under an even pace while what awaits could use that up")
    func openPace() async throws {
        let store = try await LedgerStore.fixture()
        try await store.setMonthlyBudget(.inr(paise: 31_000_00), from: month, calendar: calendar)
        try await store.add(paise: 15_000_00, at: Fixture.date(10))
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -900_00), at: Fixture.date(16, 9))
        #expect(try await report(store, month).budget?.overPace == .inr(paise: -1_000_00))
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -100_00), at: Fixture.date(16, 10))
        #expect(try await report(store, month).budget?.overPace == nil)
    }

    @Test("What is left a day is never below zero")
    func nothingLeft() async throws {
        let store = try await LedgerStore.fixture()
        try await store.setMonthlyBudget(.inr(paise: 10_000_00), from: month, calendar: calendar)
        try await store.add(paise: 9_500_00, at: Fixture.date(10))
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -900_00), at: Fixture.date(16, 9))
        let status = try #require(try await report(store, month).budget)
        #expect(status.remaining == .inr(paise: 500_00) && status.remainingAfterAwaiting == .inr(paise: -400_00) && status.perDay == .zero)
    }

    @Test("A week has its share of the monthly budget, by the days it has in each month")
    func weekBudget() async throws {
        let store = try await LedgerStore.fixture()
        #expect(try await report(store, week).weekBudget == nil)
        try await store.setMonthlyBudget(.inr(paise: 93_000_00), from: month, calendar: calendar)
        try await store.add(paise: 2_000_00, at: Fixture.date(15))
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -500_00), at: Fixture.date(16, 9))
        let status = try #require(try await report(store, week).weekBudget)
        // Seven days of 3,000, and five of them left with today.
        #expect(status.amount == .inr(paise: 21_000_00) && status.remaining == .inr(paise: 19_000_00))
        #expect(status.daysLeft == 5 && status.perDay == .inr(paise: 3_700_00))
        #expect(try await report(store, month).weekBudget == nil)

        // From Monday 30 November. That month has no budget, so December's counts.
        let across = SpendingPeriod(.week, containing: Fixture.date(2), calendar: calendar)
        #expect(try await report(store, across).weekBudget?.amount == .inr(paise: 21_100_00))
        try await store.setMonthlyBudget(.inr(paise: 30_000_00), from: month.previous(calendar), calendar: calendar)
        try await store.setMonthlyBudget(.inr(paise: 93_000_00), from: month, calendar: calendar)
        let shared = try #require(try await report(store, across).weekBudget)
        #expect(shared.amount == .inr(paise: 19_000_00) && shared.daysLeft == 0 && shared.perDay == nil)
        #expect(try await report(store, across.previous(calendar)).weekBudget?.amount == .inr(paise: 7_000_00))
    }

    // MARK: - Habits

    @Test("Habits count only days the ledger was there for, and wait for a few of them")
    func habits() async throws {
        let store = try await LedgerStore.fixture()
        #expect(try await report(store, month).habits == nil)
        try await store.add(paise: 100_00, at: Fixture.date(11))
        try await store.add(paise: 900_00, merchant: "Big shop", at: Fixture.date(13))
        try await store.add(paise: 400_00, at: Fixture.date(13, 15))
        try await store.add(.refund, paise: 200_00, at: Fixture.date(14))
        let habits = try #require(try await report(store, month).habits)
        // The 11th to the 16th. A refund alone doesn't make a day one of spending.
        #expect(habits.days == 6 && habits.quietDays == 4)
        #expect(habits.perDay == .inr(paise: 200_00))
        #expect(habits.busiest.date == Fixture.date(13, 0) && habits.busiest.total.confirmed == .inr(paise: 1_300_00))
        #expect(habits.largest?.entry.merchantName == "Big shop")
        #expect(try await report(store, week).habits == nil) // Only a refund so far.
    }

    @Test("The days before come only with a fair comparison")
    func daysBefore() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 10_00, at: Fixture.date(30, month: 10))
        for day in [1, 2, 3, 20] { try await store.add(paise: 50_00, at: Fixture.date(day, month: 11)) }
        #expect(try await report(store, month).daysBefore.isEmpty)
        for day in [1, 2, 3] { try await store.add(paise: 70_00, at: Fixture.date(day)) }
        let report = try await report(store, month)
        #expect(report.comparison?.previous == .inr(paise: 150_00))
        #expect(report.daysBefore.count == 30)
        #expect(try Money.sum(report.daysBefore.map(\.total.confirmed)) == .inr(paise: 200_00))
    }
}
