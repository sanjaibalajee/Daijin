import Foundation

/// Everything Today shows, read from the ledger at one moment.
public struct TodaySummary: Equatable, Sendable {
    public typealias Day = SpendingDay

    /// The week containing now, half-open.
    public var week: DateInterval
    public var total: SpendingTotal
    public var awaitingCount: Int
    public var days: [Day]
    public var limit: WeeklyLimitStatus?
    public var change: SpendingChange?
    public var hasEntries: Bool
    /// Why the week's figures may be short.
    public var gaps: [SpendingGap]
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
