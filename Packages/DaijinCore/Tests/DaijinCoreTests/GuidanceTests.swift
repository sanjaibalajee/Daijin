import Foundation
import GRDB
import Testing
@testable import DaijinCore

/// "Now" is Wednesday 16 December 2026, 6 in the evening. See `Fixture`.
@Suite("Spending guidance")
struct GuidanceTests {
    private let calendar = Fixture.calendar
    private var week: SpendingPeriod { SpendingPeriod(.week, containing: Fixture.now, calendar: calendar) }
    private var month: SpendingPeriod { SpendingPeriod(.month, containing: Fixture.now, calendar: calendar) }

    private func report(_ store: LedgerStore, _ period: SpendingPeriod? = nil, now: Date = Fixture.now) async throws -> SpendingReport {
        try await store.spendingReport(for: period ?? week, now: now, calendar: calendar)
    }

    /// Enough small purchases in both weeks for a comparison to mean something.
    private func filled(_ days: [Int] = [7, 8, 9, 14, 15, 16]) async throws -> LedgerStore {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 10_00, merchant: "First", category: SpendingCategory.other, at: Fixture.date(1))
        for day in days { try await store.add(paise: 100_00, merchant: "Corner shop", category: SpendingCategory.groceries, at: Fixture.date(day, 9)) }
        return store
    }

    private func setLifecycle(_ id: LedgerEntry.ID, _ lifecycle: LedgerEntry.Lifecycle, _ store: LedgerStore) async throws {
        try await store.writer.write { db in
            try db.execute(sql: "UPDATE ledgerEntry SET lifecycle = ? WHERE id = ?", arguments: [lifecycle.rawValue, id])
        }
    }

    // MARK: - One total

    @Test("Today, Activity and the breakdown agree, and every part adds up to them", arguments: [SpendingPeriod.Unit.week, .month])
    func oneTotal(unit: SpendingPeriod.Unit) async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 425_00, merchant: "Cafe Mocha", category: SpendingCategory.cafes, at: Fixture.date(15))
        try await store.add(.refund, paise: 100_00, merchant: "Cafe Mocha", category: SpendingCategory.cafes, at: Fixture.date(16, 10))
        try await store.add(.cardRepayment, paise: 325_00, counterpart: Fixture.bank.id, at: Fixture.date(16, 11))
        try await store.add(paise: 99_99, merchant: "Somewhere new", at: Fixture.date(14))
        try await store.add(paise: 22_000_00, merchant: "Rent", category: SpendingCategory.home, at: Fixture.date(2))
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -500_00), merchant: "Ananya", at: Fixture.date(15))
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -60_00), at: Fixture.date(16, 9))
        try await store.insertRaw(.purchase, .failed, amount: .inr(paise: -999_00))
        try await store.insertRaw(.purchase, .scheduled, amount: .inr(paise: -649_00), at: Fixture.date(18))

        let period = unit == .week ? week : month
        let report = try await report(store, period)
        #expect(report.total == SpendingTotal(confirmed: .inr(paise: unit == .week ? 424_99 : 22_424_99), awaiting: .inr(paise: 560_00)))
        if unit == .week { #expect(try await store.today(now: Fixture.now, calendar: calendar).total == report.total) }
        #expect(try await store.activity(matching: LedgerFilter(interval: period.interval), calendar: calendar).total == report.total)

        #expect(try Money.sum(report.categories.map(\.total.confirmed)) == report.total.confirmed)
        #expect(try Money.sum(report.categories.map(\.total.awaiting) + [report.undecided]) == report.total.awaiting)
        #expect(try Money.sum(report.merchants.map(\.total)) == report.total.confirmed)
        // The refund came off its own category, and what has none says so.
        #expect(report.categories.first { $0.category?.id == SpendingCategory.cafes }?.total.confirmed == .inr(paise: 325_00))
        #expect(report.categories.first { $0.category == nil }?.total == SpendingTotal(confirmed: .inr(paise: 99_99), awaiting: .inr(paise: 60_00)))
        #expect(report.undecided == .inr(paise: 500_00))

        // Each figure opens the entries that add up to it.
        for part in report.categories {
            let filter = LedgerFilter(
                interval: period.interval, category: part.category.map { .category($0.id) } ?? .uncategorized, isDecided: true
            )
            #expect(try await store.spending(matching: filter) == part.total)
            #expect(try await -sum(store.awaitingRows(matching: filter)) == part.total.awaiting.minorUnits)
            #expect(try await -sum(store.confirmedRows(matching: filter)) == part.total.confirmed.minorUnits)
        }
        for merchant in report.merchants {
            let filter = LedgerFilter(interval: period.interval, merchantKey: merchant.key)
            #expect(try await -sum(store.confirmedRows(matching: filter)) == merchant.total.minorUnits)
        }
        #expect(try await -sum(store.awaitingRows(matching: LedgerFilter(interval: period.interval))) == report.total.awaiting.minorUnits)
        let undecided = LedgerFilter(interval: period.interval, isDecided: false)
        #expect(try await -sum(store.awaitingRows(matching: undecided)) == report.undecided.minorUnits)
    }

    private func sum(_ rows: [EntryRow]) -> Int64 { rows.reduce(0) { $0 + $1.entry.amountMinor } }

    // MARK: - Targets

    @Test("The user sets targets per category, next to the weekly limit, and can take them away")
    func targets() async throws {
        let store = try await LedgerStore.fixture()
        #expect(try await report(store).categories.isEmpty)
        try await store.setWeeklyLimit(.inr(paise: 5_000_00))
        try await store.setCategoryTarget(.inr(paise: 1_000_00), for: SpendingCategory.cafes)
        // It shows before anything was spent, and only for a week.
        let empty = try #require(try await report(store).categories.first)
        #expect(empty.category?.id == SpendingCategory.cafes && empty.target == .inr(paise: 1_000_00) && empty.total == .zero)
        #expect(try await report(store, month).categories.isEmpty)

        try await store.add(paise: 1_250_00, category: SpendingCategory.cafes)
        let over = try #require(try await report(store).categories.first)
        #expect(over.total.confirmed == .inr(paise: 1_250_00))
        #expect(try await store.today(now: Fixture.now, calendar: calendar).limit?.spent.confirmed == .inr(paise: 1_250_00))

        for bad in [Money.zero, .inr(paise: -1), .inr(paise: EntryDraft.largestAmount.minorUnits + 1), Money(minorUnits: 100, currencyCode: "USD")] {
            await #expect(throws: LedgerError.self) { try await store.setCategoryTarget(bad, for: SpendingCategory.cafes) }
        }
        await #expect(throws: LedgerError.self) { try await store.setCategoryTarget(.inr(paise: 1_00), for: .init("nothing")) }
        #expect(try await store.export().categoryTargets == [CategoryTarget(categoryID: SpendingCategory.cafes, weeklyMinor: 1_000_00)])
        try await store.setCategoryTarget(nil, for: SpendingCategory.cafes)
        #expect(try await store.categoryTargets().isEmpty)
        #expect(try await store.weeklyLimit() == .inr(paise: 5_000_00))

        try await store.setCategoryTarget(.inr(paise: 1_00), for: SpendingCategory.travel)
        try await store.eraseAllRecords(now: Fixture.now)
        #expect(try await store.categoryTargets().isEmpty)
        #expect(try await store.weeklyLimit() == nil)
    }

    @Test("What is usual is four full weeks, shown and never set")
    func usual() async throws {
        let store = try await LedgerStore.fixture()
        for (index, day) in [16, 23, 30].enumerated() {
            try await store.add(paise: Int64(index + 1) * 100_00, category: SpendingCategory.cafes, at: Fixture.date(day, month: 11))
        }
        try await store.add(paise: 1, category: SpendingCategory.cafes, at: Fixture.date(8))
        // Rent isn't flexible, so it is no part of what the limit covers.
        try await store.add(paise: 9_000_00, category: SpendingCategory.home, at: Fixture.date(8))
        try await store.add(paise: 7_000_00, category: SpendingCategory.cafes, at: Fixture.date(15))
        // The first of the four weeks began before anything was recorded.
        #expect(try await store.usualSpending(on: SpendingCategory.cafes, now: Fixture.now, calendar: calendar) == nil)

        try await store.add(paise: 5_00, category: SpendingCategory.other, at: Fixture.date(1, month: 11))
        let usual = try #require(try await store.usualSpending(on: SpendingCategory.cafes, now: Fixture.now, calendar: calendar))
        #expect(usual.weeks.count == 4 && usual.weeks.allSatisfy { $0.interval.end <= week.interval.start })
        #expect(try Money.sum(usual.weeks.map(\.total.confirmed)) == .inr(paise: 600_01))
        #expect(usual.average == SpendingTotal(confirmed: .inr(paise: 150_00), awaiting: .zero))
        #expect(try await store.usualSpending(on: nil, now: Fixture.now, calendar: calendar)?.average.confirmed == .inr(paise: 150_00))
        #expect(try await store.categoryTargets().isEmpty)
        #expect(try await store.weeklyLimit() == nil)
        // Taps no bank has confirmed are said, not left out in silence.
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -400_00), at: Fixture.date(8))
        #expect(try await store.usualSpending(on: nil, now: Fixture.now, calendar: calendar)?.average.awaiting == .inr(paise: 100_00))
        // A source turned on halfway saw only some of the weeks.
        // Only this week, but the number is for a week with it.
        try await store.connectMessages(.sms, now: Fixture.date(15))
        #expect(try await store.usualSpending(on: nil, now: Fixture.now, calendar: calendar) == nil)
        try await store.writer.write { db in try db.execute(sql: "UPDATE sourceConnection SET connectedAt = ?", arguments: [Fixture.date(1)]) }
        #expect(try await store.usualSpending(on: nil, now: Fixture.now, calendar: calendar) == nil)
        try await store.writer.write { db in try db.execute(sql: "DELETE FROM sourceConnection") }
        #expect(try await store.usualSpending(on: nil, now: Fixture.now, calendar: calendar) != nil)
        // A payment to a person may have been spending.
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -5_000_00), at: Fixture.date(8))
        #expect(try await store.usualSpending(on: nil, now: Fixture.now, calendar: calendar) == nil)
    }

    // MARK: - Merchants

    @Test("Each shop has its purchases, average and total, less what it gave back")
    func merchants() async throws {
        let store = try await LedgerStore.fixture()
        for (index, paise) in [Int64(200_00), 300_00, 100_01].enumerated() {
            try await store.add(paise: paise, merchant: index == 0 ? "SWIGGY*ORDER 88213" : "Swiggy", at: Fixture.date(14 + index, 9))
        }
        try await store.add(.refund, paise: 100_00, merchant: "Swiggy", at: Fixture.date(16, 10))
        try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -50_00), merchant: "Swiggy", at: Fixture.date(16, 11))
        let swiggy = try #require(try await report(store).merchants.first)
        #expect(swiggy.name == "Swiggy" && swiggy.purchases == 3 && swiggy.total == .inr(paise: 500_01))
        // Of the purchases alone, for show only, to the nearest paisa.
        #expect(swiggy.average == .inr(paise: 200_00))
        try await store.add(paise: 1, merchant: "Swiggy", at: Fixture.date(16, 11))
        #expect(try await report(store).merchants.first?.average == .inr(paise: 150_01))
        #expect(swiggy.kind == .habit)
    }

    @Test("A refund with other words comes off the shop it was linked to")
    func linkedRefund() async throws {
        let store = try await LedgerStore.fixture()
        try await store.importStatement(
            try StatementImportTests.card([("14/12/2026", "THIRD WAVE COFFEE", -425_00), ("16/12/2026", "REFUND THIRD WAVE COFFEE", 100_00)]),
            into: Fixture.card.id, now: Fixture.now
        )
        _ = try await store.acceptAlerts(try await store.export().entries.map(\.id), now: Fixture.now)
        let merchants = try await report(store).merchants
        #expect(merchants.map(\.purchases) == [1] && merchants.map(\.total) == [.inr(paise: 325_00)])
        #expect(try await store.confirmedRows(matching: LedgerFilter(interval: week.interval, merchantKey: merchants[0].key)).count == 2)
    }

    @Test("Rent, insurance, bills and yearly renewals aren't habits, and a large one-off is marked")
    func apart() async throws {
        let store = try await LedgerStore.fixture()
        for day in 1...12 { try await store.add(paise: 200_00, merchant: "Cafe Mocha", category: SpendingCategory.cafes, at: Fixture.date(day)) }
        try await store.add(paise: 22_000_00, merchant: "Mr Rao", category: SpendingCategory.home, at: Fixture.date(2))
        try await store.add(paise: 9_000_00, merchant: "Testx Insurance", category: SpendingCategory.other, at: Fixture.date(3))
        try await store.add(paise: 700_00, merchant: "Airtel", at: Fixture.date(4))
        // Once a year, at a shop whose name says nothing.
        let lastYear = calendar.date(byAdding: .day, value: -365, to: Fixture.date(5))!
        try await store.add(paise: 1_400_00, merchant: "Domain Desk", category: SpendingCategory.shopping, at: lastYear)
        try await store.add(paise: 1_499_00, merchant: "Domain Desk", category: SpendingCategory.shopping, at: Fixture.date(5))
        try await store.add(paise: 18_000_00, merchant: "Croma", category: SpendingCategory.shopping, at: Fixture.date(6))
        try await store.add(paise: 900_00, merchant: "Book shop", category: SpendingCategory.shopping, at: Fixture.date(7))
        try await store.add(paise: 80_00, merchant: "Razorpay", at: Fixture.date(8))
        // One dinner far above the others at the same cafe.
        try await store.add(paise: 4_000_00, merchant: "Cafe Mocha", category: SpendingCategory.cafes, at: Fixture.date(13))

        // One purchase filed under Home doesn't make the whole shop a bill.
        for day in 1...3 { try await store.add(paise: 150_00, merchant: "Amazon", category: SpendingCategory.shopping, at: Fixture.date(day, 8)) }
        try await store.add(paise: 150_00, merchant: "Amazon", category: SpendingCategory.home, at: Fixture.date(12, 8))

        let merchants = try await report(store, month).merchants
        func kind(_ name: String) -> MerchantSpending.Kind? { merchants.first { $0.name == name }?.kind }
        #expect(kind("Mr Rao") == .commitment && kind("Testx Insurance") == .commitment)
        #expect(kind("Airtel") == .commitment && kind("Domain Desk") == .commitment)
        #expect(kind("Croma") == .oneOff)
        #expect(kind("Amazon") == .habit)
        #expect(kind("Book shop") == .habit)
        #expect(kind("Razorpay") == .unnamed)
        let cafe = try #require(merchants.first { $0.name == "Cafe Mocha" })
        #expect(cafe.kind == .habit && cafe.unusuallyLarge == 1 && cafe.purchases == 13)
        #expect(merchants.filter { $0.unusuallyLarge > 0 }.count == 2)
    }

    @Test("With little to go by, nothing is called large")
    func noBaseline() async throws {
        let store = try await LedgerStore.fixture()
        for day in 1...4 { try await store.add(paise: 100_00, merchant: "Cafe Mocha", at: Fixture.date(day)) }
        try await store.add(paise: 50_000_00, merchant: "Croma", at: Fixture.date(6))
        #expect(try await report(store, month).merchants.allSatisfy { $0.unusuallyLarge == 0 })
    }

    // MARK: - Comparisons

    @Test("The week so far is set against exactly the same stretch of last week")
    func equalStretches() async throws {
        let store = try await filled()
        // Later on Wednesday and on Thursday last week. Neither may count.
        try await store.add(paise: 9_000_00, category: SpendingCategory.shopping, at: Fixture.date(9, 21))
        try await store.add(paise: 9_000_00, category: SpendingCategory.shopping, at: Fixture.date(10))
        try await store.add(paise: 250_00, category: SpendingCategory.cafes, at: Fixture.date(15))
        let comparison = try #require(try await report(store).comparison)
        #expect(comparison.current == .inr(paise: 550_00) && comparison.previous == .inr(paise: 300_00))
        #expect(comparison.currentInterval.duration == comparison.previousInterval.duration)
        #expect(comparison.previousInterval.start == week.previous(calendar).interval.start)
        for (interval, total) in [(comparison.currentInterval, comparison.current), (comparison.previousInterval, comparison.previous)] {
            #expect(try await -sum(store.confirmedRows(matching: LedgerFilter(interval: interval))) == total.minorUnits)
        }
        // A finished week is compared with the whole one before it.
        let past = week.previous(calendar)
        try await store.add(paise: 10_00, at: Fixture.date(10, month: 11))
        for day in [1, 2, 3] { try await store.add(paise: 10_00, at: Fixture.date(day, 18)) }
        #expect(try await report(store, past).comparison?.current == .inr(paise: 18_300_00))
    }

    @Test("Months are only compared over the same number of days")
    func months() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 10_00, at: Fixture.date(1, month: 10))
        for month in [10, 11, 12] { for day in [2, 3, 4, 30] { try await store.add(paise: 100_00, at: Fixture.date(day, month: month)) } }
        let december = try #require(try await report(store, month).comparison)
        #expect(december.current == .inr(paise: 300_00) && december.previous == .inr(paise: 300_00))
        // November has 30 days and October 31, so whole months say nothing.
        #expect(try await report(store, month.previous(calendar)).comparison == nil)
        // On the 31st there is no such stretch of November.
        #expect(try await report(store, month, now: Fixture.date(31, 20)).comparison == nil)
        #expect(try await report(store, month, now: Fixture.date(30, 20)).comparison != nil)
    }

    @Test("No comparison with too little on either side, or before the first record")
    func tooLittle() async throws {
        #expect(try await report(filled()).comparison != nil)
        #expect(try await report(filled([8, 9, 14, 15, 16])).comparison == nil)
        #expect(try await report(filled([7, 8, 9, 15, 16])).comparison == nil)
        let late = try await LedgerStore.fixture()
        for day in [7, 8, 9, 14, 15, 16] { try await late.add(paise: 100_00, at: Fixture.date(day, 9)) }
        #expect(try await report(late).comparison == nil)
        #expect(try await late.today(now: Fixture.now, calendar: calendar).change == nil)
    }

    @Test("No comparison while something in either week is missing", arguments: [9, 15])
    func missing(day: Int) async throws {
        let store = try await filled()
        try await store.add(paise: 400_00, category: SpendingCategory.cafes, at: Fixture.date(15))
        #expect(try await report(store).comparison != nil)
        #expect(try await store.today(now: Fixture.now, calendar: calendar).change != nil)

        // A payment whose amount isn't known.
        // On for long enough and heard from just now, so only the payment counts.
        try await store.connectMessages(.sms, now: Fixture.date(1))
        try await store.writer.write { db in
            try db.execute(sql: "UPDATE sourceConnection SET lastSuccessAt = ?", arguments: [Fixture.now])
        }
        #expect(try await report(store).comparison != nil)
        guard case .keep(let unread) = BankDelivery.sms("INR 700.00 was debited somehow. Axis Bank", sender: nil, receivedAt: Fixture.date(day)) else { Issue.record(); return }
        try await store.record(unread, from: .sms, now: Fixture.now)
        #expect(try await report(store).comparison == nil)
        #expect(try await store.today(now: Fixture.now, calendar: calendar).change == nil)
        let period = day == 9 ? week.previous(calendar) : week
        #expect(try await report(store, period).gaps == [.waitingInReview(1)])
        #expect(try await store.undecidedPayments(in: period.interval).drafts.count == 1)
    }

    @Test("A source turned on or off in between saw more of one week than of the other")
    func unevenSources() async throws {
        let store = try await filled()
        try await store.connectMessages(.sms, now: Fixture.date(14))
        #expect(try await report(store).gaps == [])
        #expect(try await report(store).comparison == nil)
        // Last week had none of it, and says so.
        #expect(try await report(store, week.previous(calendar)).gaps == [.startedOn(.sms, week.interval.start)])
        #expect(try await store.today(now: Fixture.now, calendar: calendar).change == nil)
        // Gmail read a month back when it was connected, so both weeks are covered.
        let gmail = try await filled()
        try await gmail.connectSource(.email, scope: "google-1", label: "Gmail", now: Fixture.date(16, 9))
        try await gmail.writer.write { db in
            try db.execute(sql: "UPDATE sourceConnection SET hasImported = 1, completedThrough = ?, coveredFrom = ?", arguments: [Fixture.now, Fixture.date(16, month: 11)])
        }
        #expect(try await report(gmail).comparison != nil)
        #expect(try await report(gmail).gaps.isEmpty)
        let november = month.previous(calendar)
        try await gmail.add(paise: 1_00, at: Fixture.date(1, 9, month: 10))
        #expect(try await report(gmail, november).gaps == [.startedOn(.email, calendar.startOfDay(for: Fixture.date(16, month: 11)))])
        // Turned off again, with its purchases kept.
        let ended = try await filled()
        try await ended.connectMessages(.sms, now: Fixture.date(1))
        try await ended.writer.write { db in
            try db.execute(sql: "UPDATE sourceConnection SET lastSuccessAt = ?", arguments: [Fixture.now])
            let entry = try #require(try String.fetchOne(db, sql: "SELECT id FROM ledgerEntry WHERE occurredAt = ?", arguments: [Fixture.date(8, 9)]))
            try db.execute(sql: "UPDATE observation SET source = 'sms', transport = 'shortcut' WHERE entryID = ?", arguments: [entry])
            #expect(db.changesCount == 1)
        }
        #expect(try await report(ended).comparison != nil)
        try await ended.writer.write { db in try db.execute(sql: "DELETE FROM sourceConnection") }
        #expect(try await report(ended).comparison == nil)
    }

    @Test("A statement row that waits for an answer is missing from the week")
    func statementQuestion() async throws {
        let store = try await filled()
        try await store.add(paise: 2_000_00, merchant: "Cafe Mocha", category: SpendingCategory.cafes, at: Fixture.date(14))
        #expect(try await report(store).comparison != nil)
        try await store.importStatement(
            try StatementImportTests.card([("16/12/2026", "SOMEWHERE ELSE", -2_000_00)]), into: Fixture.card.id, now: Fixture.now
        )
        #expect(try await store.reviewItems(now: Fixture.now).contains { if case .statementRow = $0 { true } else { false } })
        #expect(try await report(store).gaps == [.waitingInReview(1)])
        #expect(try await store.undecidedPayments(in: week.interval).payments.map(\.amount) == [.inr(paise: -2_000_00)])
        #expect(try await report(store).comparison == nil)
    }

    @Test("An amount still waiting stops a comparison only if it could turn it around", arguments: [true, false])
    func waitingAmounts(isMore: Bool) async throws {
        // ₹200 more in one week than in the other.
        let store = try await filled()
        try await store.add(paise: 200_00, category: SpendingCategory.cafes, at: Fixture.date(isMore ? 16 : 9, 8))
        let lower = isMore ? 8 : 15, higher = isMore ? 15 : 8
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -900_00), at: Fixture.date(higher))
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -150_00), at: Fixture.date(lower))
        #expect(try await report(store).comparison != nil)
        try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -60_00), at: Fixture.date(lower, 13))
        #expect(try await report(store).comparison == nil)
    }

    // MARK: - What may be missing

    @Test("Days before the first record are said, only where they matter")
    func beforeFirst() async throws {
        let store = try await LedgerStore.fixture()
        #expect(try await report(store).gaps.isEmpty)
        try await store.add(paise: 100_00, at: Fixture.date(15, 9))
        #expect(try await report(store).gaps == [.notRecordedBefore(calendar.startOfDay(for: Fixture.date(15)))])
        #expect(try await store.today(now: Fixture.now, calendar: calendar).gaps == report(store).gaps)
        try await store.add(paise: 100_00, at: Fixture.date(1, 9))
        #expect(try await report(store).gaps.isEmpty)
        #expect(try await report(store, month).gaps.isEmpty)
    }

    @Test("A source that needs sign-in or went quiet is named, until the end of what it covered")
    func sources() async throws {
        let store = try await filled()
        try await store.connectSource(.email, scope: "google-1", label: "Gmail", now: Fixture.date(1))
        try await store.connectMessages(.sms, now: Fixture.date(1))
        func set(_ channel: SourceChannel, problem: SourceProblem?, through date: Date?) async throws {
            try await store.writer.write { db in
                var connection = try #require(try SourceConnection.fetchOne(db, key: channel.rawValue))
                connection.hasImported = true
                connection.problem = problem
                connection.completedThrough = channel == .email ? date : nil
                connection.lastSuccessAt = date
                try connection.update(db)
            }
        }
        try await set(.email, problem: nil, through: Fixture.date(16, 18))
        try await set(.sms, problem: nil, through: Fixture.date(12))
        #expect(try await report(store).gaps.isEmpty)
        #expect(try await report(store).comparison != nil)

        try await set(.email, problem: .accessExpired, through: Fixture.date(14))
        #expect(try await report(store).gaps == [.needsSignIn(.email)])
        #expect(try await report(store).comparison == nil)
        // Last week was fully covered.
        #expect(try await report(store, week.previous(calendar)).gaps.isEmpty)

        try await set(.email, problem: .offline, through: Fixture.date(14))
        #expect(try await report(store).gaps == [.nothingSince(.email, Fixture.date(14))])
        try await set(.email, problem: nil, through: Fixture.date(16, 18))
        try await set(.sms, problem: nil, through: Fixture.date(8))
        #expect(try await report(store).gaps == [.nothingSince(.sms, Fixture.date(8))])
    }

    @Test("A price without its rupee amount is counted as missing")
    func foreign() async throws {
        let store = try await filled()
        try await store.insertRaw(.purchase, .confirmed, amount: Money(minorUnits: -12_50, currencyCode: "USD"))
        #expect(try await report(store).gaps == [.noRupeeAmount(1)])
        #expect(try await store.rowsWithoutRupees(in: week.interval).count == 1)
        #expect(try await report(store).comparison == nil)
    }

    // MARK: - Demo

    @Test("The sample's own figures agree with each other", arguments: [SpendingPeriod.Unit.week, .month])
    func demo(unit: SpendingPeriod.Unit) async throws {
        let store = try LedgerStore.inMemory(kind: .demo, now: Fixture.now)
        try await DemoLedger.seedIfEmpty(store, now: Fixture.now, calendar: calendar)
        let now = try await store.currentDate()
        let report = try await report(store, SpendingPeriod(unit, containing: now, calendar: calendar), now: now)
        #expect(try Money.sum(report.categories.map(\.total.confirmed)) == report.total.confirmed)
        #expect(try Money.sum(report.merchants.map(\.total)) == report.total.confirmed)
        #expect(try await store.today(now: now, calendar: calendar).change != nil)
    }
}

@Suite("The weekly nudge")
struct NudgeTests {
    private let calendar = Fixture.calendar
    /// Sundays at 7 in the evening.
    private let sunday = WeeklyNudge(weekday: 1, hour: 19, minute: 0)

    @Test("Each one falls on the chosen day and time, a week apart")
    func weekly() {
        var plan = NudgePlan()
        plan.set(sunday, now: Fixture.now, calendar: calendar)
        #expect(plan.dates.count == NudgePlan.length)
        #expect(plan.dates.first == Fixture.date(20, 19))
        #expect(zip(plan.dates, plan.dates.dropFirst()).allSatisfy { calendar.dateComponents([.day], from: $0, to: $1).day == 7 })
    }

    @Test("Moving the day, or turning it off and on, never gives two in a week")
    func neverTwo() {
        var plan = NudgePlan()
        plan.set(sunday, now: Fixture.now, calendar: calendar)
        // Sunday's came. On Monday the user prefers Wednesday.
        plan.set(WeeklyNudge(weekday: 4, hour: 9, minute: 0), now: Fixture.date(21), calendar: calendar)
        #expect(plan.dates.first == Fixture.date(30, 9))
        plan.set(nil, now: Fixture.date(21, 13), calendar: calendar)
        #expect(plan.dates.isEmpty)
        plan.set(WeeklyNudge(weekday: 3, hour: 9, minute: 0), now: Fixture.date(21, 14), calendar: calendar)
        #expect(plan.dates.first == Fixture.date(29, 9))
    }

    @Test("Before the first one comes, the day can be changed freely")
    func notYetSent() {
        var plan = NudgePlan()
        plan.set(sunday, now: Fixture.now, calendar: calendar)
        plan.set(WeeklyNudge(weekday: 5, hour: 9, minute: 0), now: Fixture.now, calendar: calendar)
        #expect(plan.dates.first == Fixture.date(17, 9))
    }

    @Test("Opening the app tops the plan up without moving anything")
    func topUp() throws {
        var plan = NudgePlan()
        plan.set(sunday, now: Fixture.now, calendar: calendar)
        let before = plan.dates
        plan.set(plan.nudge, now: Fixture.date(27, 20), calendar: calendar)
        #expect(plan.dates.count == NudgePlan.length)
        #expect(Array(plan.dates.dropLast(2)) == Array(before.dropFirst(2)))
        // And it survives being stored.
        #expect(try JSONDecoder().decode(NudgePlan.self, from: JSONEncoder().encode(plan)) == plan)
    }
}

/// What iOS would hold.
@MainActor
private final class FakeDelivery: NudgeDelivery {
    var allows = true
    var asked = 0
    var dates: [Date] = []

    func requestPermission() async -> Bool {
        asked += 1
        await Task.yield()
        return allows
    }
    var delivered = 1
    func clearDelivered() { delivered = 0 }
    func isDenied() async -> Bool { !allows }
    func replace(with dates: [Date], calendar: Calendar) async {
        self.dates = []
        for date in dates {
            await Task.yield()
            self.dates.append(date)
        }
    }
}

@MainActor
@Suite("Scheduling the nudge")
struct NudgeModelTests {
    private let calendar = Fixture.calendar
    private let sunday = WeeklyNudge(weekday: 1, hour: 19, minute: 0)
    private let friday = WeeklyNudge(weekday: 6, hour: 9, minute: 0)
    private let delivery = FakeDelivery()
    private let defaults = UserDefaults(suiteName: "nudge-\(UUID().uuidString)")!

    private func model() -> NudgeModel { NudgeModel(defaults: defaults, delivery: delivery) }

    @Test("Off and silent until it is turned on, and gone once it is turned off")
    func onAndOff() async {
        let model = model()
        await model.extend(now: Fixture.now, calendar: calendar)
        #expect(model.plan.nudge == nil && delivery.asked == 0 && delivery.dates.isEmpty)
        await model.turnOn(sunday, now: Fixture.now, calendar: calendar)
        #expect(delivery.asked == 1 && delivery.dates.first == Fixture.date(20, 19) && delivery.dates.count == NudgePlan.length)
        await model.turnOff(now: Fixture.now, calendar: calendar)
        #expect(model.plan.nudge == nil && delivery.dates.isEmpty)
        // Moving the wheel just before turning it off must not bring it back.
        await model.move(to: friday, now: Fixture.now, calendar: calendar)
        #expect(model.plan.nudge == nil && delivery.dates.isEmpty)
    }

    @Test("A launch weeks later adds more, and erasing takes all of them away")
    func relaunch() async {
        await model().turnOn(sunday, now: Fixture.now, calendar: calendar)
        let later = model()
        #expect(later.plan.nudge == sunday)
        await later.extend(now: Fixture.date(29), calendar: calendar)
        #expect(delivery.dates.count == NudgePlan.length && delivery.dates.first == Fixture.date(3, 19, month: 13))
        // Both at once, as when someone erases right after opening the app.
        async let extending: Void = later.extend(now: Fixture.date(29), calendar: calendar)
        async let erasing: Void = later.forget(calendar: calendar)
        _ = await (extending, erasing)
        #expect(later.plan == NudgePlan() && delivery.dates.isEmpty && delivery.delivered == 0)
        #expect(model().plan == NudgePlan())
    }

    @Test("Refused by iOS it stays off, and allowed later it starts as chosen")
    func permission() async {
        delivery.allows = false
        let model = model()
        await model.turnOn(sunday, now: Fixture.now, calendar: calendar)
        #expect(model.isBlocked && model.plan.nudge == nil && delivery.dates.isEmpty)
        await model.recheck(wanting: friday, now: Fixture.now, calendar: calendar)
        #expect(model.isBlocked && model.plan.nudge == nil)
        delivery.allows = true
        // Allowed while elsewhere: the page stops saying it isn't, and waits.
        let other = NudgeModel(defaults: defaults, delivery: delivery)
        delivery.allows = false
        await other.turnOn(sunday, now: Fixture.now, calendar: calendar)
        delivery.allows = true
        await other.recheck(wanting: nil, now: Fixture.now, calendar: calendar)
        #expect(!other.isBlocked && other.plan.nudge == nil)
        await model.recheck(wanting: friday, now: Fixture.now, calendar: calendar)
        #expect(!model.isBlocked && model.plan.nudge == friday && delivery.dates.first == Fixture.date(18, 9))
    }

    @Test("It starts out on the evening of the week's last day")
    func suggested() {
        var calendar = calendar
        calendar.firstWeekday = 1
        #expect(WeeklyNudge.suggested(calendar).weekday == 7)
        calendar.firstWeekday = 2
        #expect(WeeklyNudge.suggested(calendar).weekday == 1)
    }
}
