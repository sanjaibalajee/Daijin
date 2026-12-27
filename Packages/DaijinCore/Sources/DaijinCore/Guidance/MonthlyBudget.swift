import Foundation
import GRDB

/// What the user set for a month and those after it, until they change it. Past
/// months keep the amount they had.
public struct MonthlyBudget: Hashable, Codable, Sendable {
    /// Year and month as one number: 202612.
    public var firstMonth: Int
    /// `nil` from the month the user turned it off.
    public var amountMinor: Int64?

    public init(firstMonth: Int, amountMinor: Int64?) {
        self.firstMonth = firstMonth
        self.amountMinor = amountMinor
    }

    /// Months are the calendar's own days, numbered the same whichever calendar
    /// the iPhone shows.
    static func month(of period: SpendingPeriod, _ calendar: Calendar) -> Int {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month], from: period.interval.start)
        return (parts.year ?? 0) * 100 + (parts.month ?? 0)
    }
}

extension MonthlyBudget: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "monthlyBudget"
}

/// The budget of a month, or a week's share of it, beside what was spent.
public struct BudgetStatus: Hashable, Sendable {
    public var amount: Money
    /// Everything spent in the period, from the shared total.
    public var spent: SpendingTotal
    /// An even share of the budget for the days so far, today included. `nil`
    /// once the period is over.
    public var pace: Money?
    /// Today included. Zero once the period is over.
    public var daysLeft: Int

    /// Below zero once over the budget.
    public var remaining: Money { (try? amount.subtracting(spent.confirmed)) ?? .zero }
    /// What is left if everything that awaits turns out to be spending. Below
    /// zero once that would be over the budget.
    public var remainingAfterAwaiting: Money { (try? remaining.subtracting(spent.awaiting)) ?? .zero }
    /// `remainingAfterAwaiting` over the days left, never below zero and never
    /// more than there is. `nil` once the period is over.
    public var perDay: Money? {
        guard daysLeft > 0 else { return nil }
        let left = remainingAfterAwaiting
        return Money(minorUnits: max(0, left.minorUnits) / Int64(daysLeft), currencyCode: left.currencyCode)
    }
    /// Positive when more was spent than an even share. `nil` while what still
    /// awaits could use up the head start.
    public var overPace: Money? {
        guard let pace, let over = try? spent.confirmed.subtracting(pace) else { return nil }
        let isOpen = over.isNegative && !spent.awaiting.isZero && spent.awaiting.minorUnits >= over.magnitude.minorUnits
        return isOpen ? nil : over
    }

    init(amount: Money, spent: SpendingTotal, period: SpendingPeriod, now: Date, calendar: Calendar) {
        self.amount = amount
        self.spent = spent
        let days = calendar.dateComponents([.day], from: period.interval.start, to: period.interval.end).day ?? 30
        guard now < period.interval.end else {
            daysLeft = 0
            return
        }
        let elapsed = now < period.interval.start ? 0 : (calendar.dateComponents([.day], from: period.interval.start, to: now).day ?? 0) + 1
        daysLeft = days - elapsed + 1
        pace = Self.share(of: amount, days: elapsed, outOf: days)
    }

    /// What an even pace comes to after so many days.
    public static func share(of amount: Money, days: Int, outOf count: Int) -> Money {
        guard count > 0 else { return .zero }
        return Money(minorUnits: amount.minorUnits * Int64(days) / Int64(count), currencyCode: amount.currencyCode)
    }
}

extension LedgerStore {
    public func monthlyBudget(for period: SpendingPeriod, calendar: Calendar) async throws -> Money? {
        try await writer.read { db in try Self.monthlyBudget(db, for: period, calendar) }
    }

    static func monthlyBudget(_ db: Database, for period: SpendingPeriod, _ calendar: Calendar) throws -> Money? {
        guard period.unit == .month else { return nil }
        return try MonthlyBudget
            .filter(Column("firstMonth") <= MonthlyBudget.month(of: period, calendar))
            .order(Column("firstMonth").desc)
            .fetchOne(db)?.amountMinor.map(Money.inr(paise:))
    }

    /// A week's even share of the monthly budget, each day by the month it is in.
    /// Days before the first budget count by the one that followed. `nil` when the
    /// month the week ends in has none.
    static func weekBudget(_ db: Database, for period: SpendingPeriod, _ calendar: Calendar) throws -> Money? {
        guard period.unit == .week else { return nil }
        let week = period.interval
        let first = SpendingPeriod(.month, containing: week.start, calendar: calendar)
        let last = SpendingPeriod(.month, containing: week.end - 1, calendar: calendar)
        guard let latest = try monthlyBudget(db, for: last, calendar) else { return nil }
        func days(_ start: Date, _ end: Date) -> Int { calendar.dateComponents([.day], from: start, to: end).day ?? 0 }
        let months = first == last ? [last] : [first, last]
        let shares = try months.map { month in
            let amount = try monthlyBudget(db, for: month, calendar) ?? latest
            return BudgetStatus.share(
                of: amount, days: days(max(week.start, month.interval.start), min(week.end, month.interval.end)),
                outOf: days(month.interval.start, month.interval.end)
            )
        }
        return try Money.sum(shares)
    }

    /// Sets the budget from this month on. Pass `nil` to turn it off from there.
    /// Months before it are left as they were.
    public func setMonthlyBudget(_ amount: Money?, from period: SpendingPeriod, calendar: Calendar) async throws {
        if let amount { try Self.validate(amount: amount) }
        guard period.unit == .month else { throw LedgerError.unsupportedEdit }
        try await writer.write { db in
            let month = MonthlyBudget.month(of: period, calendar)
            try MonthlyBudget.filter(Column("firstMonth") >= month).deleteAll(db)
            guard try amount != nil || MonthlyBudget.fetchCount(db) > 0 else { return }
            try MonthlyBudget(firstMonth: month, amountMinor: amount?.minorUnits).insert(db)
        }
    }
}
