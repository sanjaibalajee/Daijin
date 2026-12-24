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
                change: try Self.largestChange(db, period: SpendingPeriod(unit: .week, interval: week), now: now, calendar: calendar),
                hasEntries: try LedgerEntry.fetchCount(db) > 0,
                gaps: try Self.gaps(db, in: week, now: now, calendar: calendar)
            )
        }
    }

    static func days(
        in interval: DateInterval,
        lines: [SpendingLine],
        now: Date,
        calendar: Calendar
    ) throws -> [TodaySummary.Day] {
        let byDay = Dictionary(grouping: lines) { calendar.startOfDay(for: $0.occurredAt) }
        let today = calendar.startOfDay(for: now)
        let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0
        return try (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: interval.start) else { return nil }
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

    /// Compares a period so far with exactly the same stretch of the one before.
    /// Returns nothing when `comparableStretches` finds either wanting.
    static func largestChange(
        _ db: Database,
        period: SpendingPeriod,
        now: Date,
        calendar: Calendar
    ) throws -> SpendingChange? {
        guard let (current, previous) = try comparableStretches(db, period: period, now: now, calendar: calendar) else { return nil }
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
            // Awaiting purchases could still erase it, so don't claim it.
            if (change.isIncrease ? thenTotal : nowTotal).awaiting.minorUnits >= size.minorUnits { continue }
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
}
