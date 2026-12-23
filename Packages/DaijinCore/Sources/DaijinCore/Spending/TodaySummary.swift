import Foundation

/// Everything Today shows, read from the ledger at one moment.
public struct TodaySummary: Equatable, Sendable {
    public struct Day: Identifiable, Equatable, Sendable {
        /// Start of the day.
        public var date: Date
        public var total: SpendingTotal
        public var isToday: Bool
        public var isFuture: Bool
        public var id: Date { date }
    }

    /// The week containing now, half-open.
    public var week: DateInterval
    public var total: SpendingTotal
    public var awaitingCount: Int
    public var days: [Day]
    public var limit: WeeklyLimitStatus?
    public var change: SpendingChange?
    public var cards: [CardSummary]
    public var hasEntries: Bool
}

public struct WeeklyLimitStatus: Equatable, Sendable {
    public var limit: Money
    /// Flexible spending only, from the shared total.
    public var spent: SpendingTotal
    /// Payments this week that may be spending or a transfer. The limit leaves
    /// them out until Review settles which.
    public var undecided: Money

    /// Left after confirmed spending. Negative once over the limit.
    public var remaining: Money {
        (try? limit.subtracting(spent.confirmed)) ?? .zero
    }

    /// Left if everything awaiting confirmation goes through.
    public var remainingAfterAwaiting: Money {
        (try? remaining.subtracting(spent.awaiting)) ?? .zero
    }
}

/// The single largest category change against the same stretch of last week.
public struct SpendingChange: Equatable, Sendable {
    public var category: SpendingCategory
    public var current: Money
    public var previous: Money
    /// Purchases counted in each period, not refunds.
    public var currentCount: Int
    public var previousCount: Int
    public var currentInterval: DateInterval
    public var previousInterval: DateInterval

    /// Positive when spending went up.
    public var difference: Money { (try? current.subtracting(previous)) ?? .zero }
    public var isIncrease: Bool { !difference.isNegative }
}

/// What a credit card owes, shown apart from spending.
public struct CardSummary: Identifiable, Equatable, Sendable {
    public var account: Account
    /// Positive when money is owed. Based only on recorded entries.
    public var outstanding: Money
    public var lastRepayment: Money?
    public var lastRepaymentDate: Date?
    public var id: Account.ID { account.id }
}
