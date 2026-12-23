import Foundation
import GRDB

extension LedgerStore {
    public func today(now: Date, calendar: Calendar) async throws -> TodaySummary {
        try await writer.read { db in
            guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else {
                preconditionFailure("Every date belongs to a week")
            }
            let weekFilter = LedgerFilter(interval: week)
            let lines = try SpendingLedger.fetchLines(db, matching: weekFilter)

            return TodaySummary(
                week: week,
                total: try SpendingLedger.total(db, matching: weekFilter),
                awaitingCount: lines.count { $0.awaitingMinor != 0 },
                days: try Self.days(in: week, lines: lines, now: now, calendar: calendar),
                limit: try Self.weeklyLimit(db).map { limit in
                    WeeklyLimitStatus(
                        limit: limit,
                        spent: try SpendingLedger.total(db, matching: LedgerFilter(interval: week, flexibleOnly: true)),
                        undecided: try SpendingLedger.total(of: lines.filter(\.isUndecided)).awaiting
                    )
                },
                change: try Self.largestChange(db, week: week, now: now, calendar: calendar),
                cards: try Self.cardSummaries(db),
                hasEntries: try LedgerEntry.fetchCount(db) > 0
            )
        }
    }

    private static func days(
        in week: DateInterval,
        lines: [SpendingLine],
        now: Date,
        calendar: Calendar
    ) throws -> [TodaySummary.Day] {
        let byDay = Dictionary(grouping: lines) { calendar.startOfDay(for: $0.occurredAt) }
        let today = calendar.startOfDay(for: now)
        return try (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: week.start) else { return nil }
            return TodaySummary.Day(
                date: date,
                total: try SpendingLedger.total(of: byDay[date] ?? []),
                isToday: date == today,
                isFuture: date > today
            )
        }
    }

    // MARK: - Largest change

    /// A change smaller than this is noise, not an explanation.
    static let smallestNotableChange = Money.inr(paise: 100_00)

    /// Compares the week so far with exactly the same stretch of last week.
    /// Returns nothing when last week is only partly recorded.
    static func largestChange(
        _ db: Database,
        week: DateInterval,
        now: Date,
        calendar: Calendar
    ) throws -> SpendingChange? {
        guard
            let previousStart = calendar.date(byAdding: .day, value: -7, to: week.start),
            let previousNow = calendar.date(byAdding: .day, value: -7, to: now),
            now > week.start,
            let firstRecorded = try Date.fetchOne(db, sql: "SELECT MIN(occurredAt) FROM ledgerEntry"),
            firstRecorded <= previousStart
        else { return nil }

        // Intervals exclude their end, and a purchase added right now belongs to
        // the week so far. Both periods get the same extra second.
        let current = DateInterval(start: week.start, end: now + 1)
        let previous = DateInterval(start: previousStart, end: previousNow + 1)
        let currentLines = try categorizedLines(db, in: current)
        let previousLines = try categorizedLines(db, in: previous)

        var largest: SpendingChange?
        // Built-in order breaks ties the same way every time.
        for category in try SpendingCategory.order(Column("sortOrder")).fetchAll(db) {
            let now = currentLines[category.id] ?? []
            let then = previousLines[category.id] ?? []
            let nowTotal = try SpendingLedger.total(of: now)
            let thenTotal = try SpendingLedger.total(of: then)
            let change = SpendingChange(
                category: category,
                current: nowTotal.confirmed,
                previous: thenTotal.confirmed,
                currentCount: now.count { $0.confirmedMinor > 0 },
                previousCount: then.count { $0.confirmedMinor > 0 },
                currentInterval: current,
                previousInterval: previous
            )
            let size = change.difference.magnitude
            guard size.minorUnits >= smallestNotableChange.minorUnits else { continue }
            // Awaiting purchases could still erase a drop, so don't claim one.
            if !change.isIncrease, nowTotal.awaiting.minorUnits >= size.minorUnits { continue }
            if size.minorUnits > (largest?.difference.magnitude.minorUnits ?? 0) { largest = change }
        }
        return largest
    }

    private static func categorizedLines(
        _ db: Database,
        in interval: DateInterval
    ) throws -> [SpendingCategory.ID: [SpendingLine]] {
        let lines = try SpendingLedger.fetchLines(db, matching: LedgerFilter(interval: interval))
        return Dictionary(grouping: lines.filter { $0.categoryID != nil }) { $0.categoryID! }
    }

    // MARK: - Cards

    static func cardSummaries(_ db: Database) throws -> [CardSummary] {
        let cards = try Account.fetchAll(
            db,
            sql: "SELECT * FROM account WHERE kind = 'creditCard' AND isArchived = 0 ORDER BY createdAt, name"
        )
        return try cards.map { card in
            let recorded = try Int64.fetchOne(db, sql: """
                SELECT COALESCE(SUM(amountMinor), 0) FROM ledgerEntry
                WHERE accountID = ? AND currencyCode = 'INR' AND lifecycle IN ('confirmed', 'posted')
                """, arguments: [card.id]) ?? 0
            let balance = try Money.inr(paise: card.openingBalanceMinor).adding(.inr(paise: recorded))
            let repayment = try LedgerEntry.fetchOne(db, sql: """
                SELECT * FROM ledgerEntry
                WHERE accountID = ? AND kind = 'cardRepayment' AND lifecycle IN ('confirmed', 'posted')
                ORDER BY occurredAt DESC LIMIT 1
                """, arguments: [card.id])
            return CardSummary(
                account: card,
                outstanding: try Money.zero.subtracting(balance),
                lastRepayment: repayment?.amount,
                lastRepaymentDate: repayment?.occurredAt
            )
        }
    }
}
