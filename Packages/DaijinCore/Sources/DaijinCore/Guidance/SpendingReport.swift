import Foundation

/// A calendar week or month.
public struct SpendingPeriod: Hashable, Sendable {
    public enum Unit: String, Hashable, Sendable, CaseIterable { case week, month }

    public var unit: Unit
    /// Half-open, whole days.
    public var interval: DateInterval

    init(unit: Unit, interval: DateInterval) {
        self.unit = unit
        self.interval = interval
    }

    public init(_ unit: Unit, containing date: Date, calendar: Calendar) {
        guard let interval = calendar.dateInterval(of: unit == .week ? .weekOfYear : .month, for: date) else {
            preconditionFailure("Every date belongs to a week and a month")
        }
        self.init(unit: unit, interval: interval)
    }

    public func previous(_ calendar: Calendar) -> SpendingPeriod {
        SpendingPeriod(unit, containing: interval.start - 1, calendar: calendar)
    }

    public func next(_ calendar: Calendar) -> SpendingPeriod {
        SpendingPeriod(unit, containing: interval.end, calendar: calendar)
    }

    public func contains(_ date: Date) -> Bool { date >= interval.start && date < interval.end }
}

/// Where a week or month went. Every part is a slice of the same lines Today and
/// Activity add up, so the parts always make the whole.
public struct SpendingReport: Equatable, Sendable {
    public var period: SpendingPeriod
    public var total: SpendingTotal
    /// Payments behind `total.awaiting`.
    public var awaitingCount: Int
    /// Every day of the period, also those to come.
    public var days: [SpendingDay]
    /// With `undecided`, these add up to `total`.
    public var categories: [CategorySpending]
    /// Payments that may be spending or a transfer. They have no category yet.
    public var undecided: Money
    /// These add up to `total.confirmed`.
    public var merchants: [MerchantSpending]
    /// These add up to `total`, and so do `accounts`.
    public var ways: [WaySpending]
    public var accounts: [AccountSpending]
    public var flow: CashFlow
    /// `nil` in a week, and in a month without one.
    public var budget: BudgetStatus?
    /// In a week, its share of the monthly budget. `nil` in a month, and in a week
    /// that ends in a month without one.
    public var weekBudget: BudgetStatus?
    public var comparison: SpendingComparison?
    /// The days of the period before. Empty unless there is a `comparison`.
    public var daysBefore: [SpendingDay]
    /// The category that moved most against the same days before.
    public var change: SpendingChange?
    public var habits: SpendingHabits?
    /// The latest payments, newest first.
    public var recent: [EntryRow]
    public var gaps: [SpendingGap]
}

public struct SpendingDay: Identifiable, Hashable, Sendable {
    /// Start of the day.
    public var date: Date
    public var total: SpendingTotal
    public var isToday: Bool
    public var isFuture: Bool
    public var id: Date { date }
}

/// Plain facts about how the days of a period were spent.
public struct SpendingHabits: Hashable, Sendable {
    /// Days so far with the ledger there to see them, today included.
    public var days: Int
    /// Of those, the ones without a single payment.
    public var quietDays: Int
    /// Confirmed spending over `days`, for display only.
    public var perDay: Money
    public var busiest: SpendingDay
    public var largest: EntryRow?

    /// Fewer days than this are no habit.
    public static let fewestDays = 3
}

public struct CategorySpending: Identifiable, Equatable, Sendable {
    /// `nil` for purchases nobody has sorted yet.
    public var category: SpendingCategory?
    /// Refunds have been taken off, so this can be below zero.
    public var total: SpendingTotal
    /// The user's own number for a week. `nil` in a month.
    public var target: Money?
    public var id: SpendingCategory.ID? { category?.id }
}

public struct MerchantSpending: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable, CaseIterable {
        case habit
        /// One purchase far above what the user usually pays anywhere.
        case oneOff
        /// Rent, bills, insurance, bank fees and what comes round once a year.
        case commitment
        /// A payment app, or no name at all: it could be many shops.
        case unnamed
    }

    public var key: String
    public var name: String
    public var kind: Kind
    public var purchases: Int
    /// What the purchases came to, before refunds.
    var spent: Money
    /// Less what the shop gave back.
    public var total: Money
    /// Purchases far above the usual, already part of the total.
    public var unusuallyLarge: Int
    public var id: String { key }

    /// Of the purchases alone: a refund doesn't make them cheaper. For display
    /// only. Never add these up.
    public var average: Money? {
        purchases == 0 ? nil : Money.average(of: spent, over: purchases)
    }
}

extension Money {
    /// To the nearest paisa, for display only.
    static func average(of total: Money, over count: Int) -> Money {
        let (quotient, remainder) = total.minorUnits.quotientAndRemainder(dividingBy: Int64(count))
        let rounding: Int64 = abs(remainder) * 2 >= Int64(count) ? remainder.signum() : 0
        return Money(minorUnits: quotient + rounding, currencyCode: total.currencyCode)
    }
}

/// Two stretches of the same length, one period apart.
public struct SpendingComparison: Hashable, Sendable {
    public var current: Money
    public var previous: Money
    public var currentInterval: DateInterval
    public var previousInterval: DateInterval
}

/// A reason to think a period's figures are short.
public enum SpendingGap: Hashable, Sendable {
    /// The ledger starts inside the period, or after it.
    case notRecordedBefore(Date)
    /// The source was turned on inside the period.
    case startedOn(SourceChannel, Date)
    /// The user has to sign in again.
    case needsSignIn(SourceChannel)
    /// A source that is on has brought nothing since then.
    case nothingSince(SourceChannel, Date)
    case waitingInReview(Int)
    /// Payments in another currency that no statement has settled yet.
    case noRupeeAmount(Int)
}

/// What the user has set for a category's week.
public struct CategoryTarget: Hashable, Codable, Sendable {
    public var categoryID: SpendingCategory.ID
    public var weeklyMinor: Int64

    public init(categoryID: SpendingCategory.ID, weeklyMinor: Int64) {
        self.categoryID = categoryID
        self.weeklyMinor = weeklyMinor
    }

    public var weekly: Money { .inr(paise: weeklyMinor) }
}

/// The last full weeks, for someone choosing a number. A fact, not advice.
public struct UsualSpending: Hashable, Sendable {
    public struct Week: Hashable, Sendable {
        public var interval: DateInterval
        public var total: SpendingTotal
    }

    public static let weekCount = 4

    /// Newest first.
    public var weeks: [Week]
    /// For display only.
    public var average: SpendingTotal
}

/// Payments in Review that may change a period's total.
public struct UndecidedPayments: Hashable, Sendable {
    /// Newest first, as everything here.
    public var rows: [EntryRow]
    /// Without an account yet, or from a statement and unlike anything here.
    public var payments: [ObservationCandidate]
    /// Without an amount.
    public var drafts: [PaymentDraft]

    public var count: Int { rows.count + payments.count + drafts.count }
    public var isEmpty: Bool { count == 0 }
}
