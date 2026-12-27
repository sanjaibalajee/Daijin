import Foundation
import GRDB

extension CategoryTarget: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "categoryTarget"
}

extension LedgerStore {
    /// Where a week or month went, read at one moment.
    public func spendingReport(for period: SpendingPeriod, now: Date, calendar: Calendar) async throws -> SpendingReport {
        try await writer.read { db in
            let filter = LedgerFilter(interval: period.interval)
            let lines = try SpendingLedger.fetchLines(db, matching: filter)
            let total = try SpendingLedger.total(db, matching: filter)
            let days = try Self.days(in: period.interval, lines: lines, now: now, calendar: calendar)
            let stretches = try Self.comparableStretches(db, period: period, now: now, calendar: calendar)
            let comparison = try stretches.flatMap { try Self.comparison(db, of: $0.current, with: $0.previous) }
            let accounts = Dictionary(uniqueKeysWithValues: try Account.fetchAll(db).map { ($0.id, $0) })
            return SpendingReport(
                period: period,
                total: total,
                awaitingCount: lines.count { $0.awaitingMinor != 0 },
                days: days,
                categories: try Self.categories(db, lines: lines, unit: period.unit),
                undecided: try SpendingLedger.total(of: lines.filter(\.isUndecided)).awaiting,
                merchants: try Self.merchants(lines: lines, in: period.interval) { try self.pastLines(db, in: $0) },
                ways: try Self.parts(of: lines, by: \.way).map { WaySpending(way: $0, total: $1) }.sorted {
                    // Always in the same order, so a week and a month read alike.
                    (PaymentWay.allCases.firstIndex(of: $0.way) ?? 0) < (PaymentWay.allCases.firstIndex(of: $1.way) ?? 0)
                },
                accounts: try Self.parts(of: lines, by: \.accountID).compactMap { id, total in
                    accounts[id].map { AccountSpending(account: $0, total: total) }
                }.sorted {
                    ($1.total.confirmed.minorUnits, $0.account.name, $0.account.id.rawValue)
                        < ($0.total.confirmed.minorUnits, $1.account.name, $1.account.id.rawValue)
                },
                flow: try CashFlow.fetch(db, in: period.interval, spent: total),
                budget: try Self.monthlyBudget(db, for: period, calendar).map {
                    BudgetStatus(amount: $0, spent: total, period: period, now: now, calendar: calendar)
                },
                weekBudget: try Self.weekBudget(db, for: period, calendar).map {
                    BudgetStatus(amount: $0, spent: total, period: period, now: now, calendar: calendar)
                },
                comparison: comparison,
                daysBefore: try comparison == nil ? [] : Self.daysBefore(db, period, now: now, calendar: calendar),
                change: try stretches.flatMap { try Self.largestChange(db, from: $0.previous, to: $0.current) },
                habits: try Self.habits(db, total: total, days: days, lines: lines, calendar: calendar),
                recent: try Self.rows(db, ids: lines.prefix(5).map(\.entryID)),
                gaps: try Self.gaps(db, in: period.interval, now: now, calendar: calendar)
            )
        }
    }

    // MARK: - Targets

    public func categoryTargets() async throws -> [CategoryTarget] {
        try await writer.read { db in try CategoryTarget.order(Column("categoryID")).fetchAll(db) }
    }

    /// Pass `nil` to remove the target.
    public func setCategoryTarget(_ target: Money?, for id: SpendingCategory.ID) async throws {
        if let target { try Self.validate(amount: target) }
        try await writer.write { db in
            guard try SpendingCategory.exists(db, key: id) else { throw LedgerError.unsupportedEdit }
            guard let target else {
                try CategoryTarget.deleteOne(db, key: id)
                return
            }
            try CategoryTarget(categoryID: id, weeklyMinor: target.minorUnits).save(db)
        }
    }

    /// The last four full weeks of a category, or of everything the weekly limit
    /// covers. `nil` unless all four are on record.
    public func usualSpending(on id: SpendingCategory.ID?, now: Date, calendar: Calendar) async throws -> UsualSpending? {
        try await writer.read { db in
            var week = SpendingPeriod(.week, containing: now, calendar: calendar)
            let end = week.interval.start
            var weeks: [UsualSpending.Week] = []
            for _ in 0..<UsualSpending.weekCount {
                week = week.previous(calendar)
                var filter = LedgerFilter(interval: week.interval, flexibleOnly: id == nil)
                filter.category = id.map { .category($0) }
                weeks.append(.init(interval: week.interval, total: try SpendingLedger.total(db, matching: filter)))
            }
            let span = DateInterval(start: week.interval.start, end: end)
            // The number is for the weeks to come, so what is on now must have been
            // on then. A payment that may be a transfer leaves it open.
            guard try Self.isComplete(db, span, now: now, calendar: calendar),
                  try Self.hasSteadySources(db, in: DateInterval(start: span.start, end: max(now, end)), calendar: calendar),
                  try SpendingLedger.total(db, matching: LedgerFilter(interval: span, isDecided: false)) == .zero
            else { return nil }
            return UsualSpending(weeks: weeks, average: SpendingTotal(
                confirmed: .average(of: try Money.sum(weeks.map(\.total.confirmed)), over: weeks.count),
                awaiting: .average(of: try Money.sum(weeks.map(\.total.awaiting)), over: weeks.count)
            ))
        }
    }

    // MARK: - Breakdown

    private static func parts<Key: Hashable>(of lines: [SpendingLine], by key: (SpendingLine) -> Key) throws -> [(Key, SpendingTotal)] {
        try Dictionary(grouping: lines, by: key).map { ($0, try SpendingLedger.total(of: $1)) }
    }

    private static func daysBefore(_ db: Database, _ period: SpendingPeriod, now: Date, calendar: Calendar) throws -> [SpendingDay] {
        let before = period.previous(calendar).interval
        let lines = try SpendingLedger.fetchLines(db, matching: LedgerFilter(interval: before))
        return try days(in: before, lines: lines, now: now, calendar: calendar)
    }

    private static func habits(
        _ db: Database, total: SpendingTotal, days: [SpendingDay], lines: [SpendingLine], calendar: Calendar
    ) throws -> SpendingHabits? {
        guard let first = try firstRecorded(db).map({ calendar.startOfDay(for: $0) }) else { return nil }
        let seen = days.filter { !$0.isFuture && $0.date >= first }
        guard seen.count >= SpendingHabits.fewestDays, !total.confirmed.isNegative, !total.confirmed.isZero,
              let busiest = seen.max(by: { $0.total.confirmed.minorUnits < $1.total.confirmed.minorUnits })
        else { return nil }
        let busy = Set(lines.filter { $0.kind != .refund }.map { calendar.startOfDay(for: $0.occurredAt) })
        let largest = lines.filter(\.isPurchase).max { $0.confirmedMinor < $1.confirmedMinor }
        return SpendingHabits(
            days: seen.count, quietDays: seen.count { !busy.contains($0.date) },
            perDay: .average(of: total.confirmed, over: seen.count), busiest: busiest,
            largest: try largest.flatMap { try rows(db, ids: [$0.entryID]).first }
        )
    }

    static func categories(_ db: Database, lines: [SpendingLine], unit: SpendingPeriod.Unit) throws -> [CategorySpending] {
        let byCategory = Dictionary(grouping: lines.filter { !$0.isUndecided }, by: \.categoryID)
        let targets = unit == .week ? try CategoryTarget.fetchAll(db) : []
        var parts = try SpendingCategory.order(Column("sortOrder")).fetchAll(db).compactMap { category -> CategorySpending? in
            let target = targets.first { $0.categoryID == category.id }?.weekly
            guard byCategory[category.id] != nil || target != nil else { return nil }
            return CategorySpending(category: category, total: try SpendingLedger.total(of: byCategory[category.id] ?? []), target: target)
        }
        if let unsorted = byCategory[nil] {
            parts.append(CategorySpending(category: nil, total: try SpendingLedger.total(of: unsorted)))
        }
        // The most first. Equal ones keep the built-in order.
        return parts.enumerated().sorted {
            ($1.element.total.confirmed.minorUnits, $0.offset) < ($0.element.total.confirmed.minorUnits, $1.offset)
        }.map(\.element)
    }

    // MARK: - Comparison

    /// Fewer purchases than this say nothing about a week.
    static let fewestComparable = 3

    private static func comparison(_ db: Database, of current: DateInterval, with previous: DateInterval) throws -> SpendingComparison? {
        let currentTotal = try SpendingLedger.total(db, matching: LedgerFilter(interval: current))
        let previousTotal = try SpendingLedger.total(db, matching: LedgerFilter(interval: previous))
        let difference = try currentTotal.confirmed.subtracting(previousTotal.confirmed)
        // What still waits on the lower side could turn it around.
        let waiting = (difference.isNegative ? currentTotal : previousTotal).awaiting
        guard waiting.isZero || waiting.minorUnits < difference.magnitude.minorUnits else { return nil }
        return SpendingComparison(
            current: currentTotal.confirmed, previous: previousTotal.confirmed, currentInterval: current, previousInterval: previous
        )
    }

    /// The period so far and exactly as much of the one before it, if both are on
    /// record and hold enough to compare.
    static func comparableStretches(
        _ db: Database, period: SpendingPeriod, now: Date, calendar: Calendar
    ) throws -> (current: DateInterval, previous: DateInterval)? {
        let start = period.interval.start, before = period.previous(calendar).interval
        guard now > start else { return nil }
        // Intervals exclude their end, and a purchase added right now belongs to
        // the period so far. Both stretches get the same extra second.
        let end = min(now + 1, period.interval.end)
        let elapsed = calendar.dateComponents([.day, .hour, .minute, .second], from: start, to: end)
        guard let previousEnd = calendar.date(byAdding: elapsed, to: before.start), previousEnd <= before.end,
              // Two whole months, unless one is longer.
              end < period.interval.end || previousEnd == before.end
        else { return nil }
        let current = DateInterval(start: start, end: end), previous = DateInterval(start: before.start, end: previousEnd)
        for stretch in [current, previous] {
            guard try isComplete(db, stretch, now: now, calendar: calendar),
                  try SpendingLedger.fetchLines(db, matching: LedgerFilter(interval: stretch)).count(where: \.isPurchase) >= fewestComparable
            else { return nil }
        }
        // A source that came or went in between saw more of one than the other.
        guard try hasSteadySources(db, in: DateInterval(start: previous.start, end: current.end), calendar: calendar) else { return nil }
        return (current, previous)
    }

    /// Whether everything known to have happened in this stretch has an amount
    /// and every source was there to see it, from its start to its end.
    private static func isComplete(_ db: Database, _ interval: DateInterval, now: Date, calendar: Calendar) throws -> Bool {
        guard let first = try firstRecorded(db), first <= interval.start else { return false }
        guard try sourceGaps(db, in: interval, now: now).isEmpty, try unpriced(db, in: interval) == 0 else { return false }
        guard try paymentsWithoutEntry(db, in: interval).isEmpty else { return false }
        return try hasSteadySources(db, in: interval, calendar: calendar)
    }

    /// No source was turned on or off in this stretch.
    private static func hasSteadySources(_ db: Database, in interval: DateInterval, calendar: Calendar) throws -> Bool {
        guard try sourceStarts(db, in: interval, calendar: calendar).isEmpty else { return false }
        // The sample has payments from sources nobody ever turned on.
        guard try LedgerInfo.fetchOne(db)?.kind == .personal else { return true }
        // One that brought payments then and isn't connected now was turned off.
        return try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM observation o JOIN ledgerEntry e ON e.id = o.entryID
            WHERE e.occurredAt >= ? AND e.occurredAt < ? AND o.transport IN ('shortcut', 'gmail', 'localMail')
                AND NOT EXISTS (SELECT 1 FROM sourceConnection c WHERE c.channel = CASE
                    WHEN o.transport = 'localMail' THEN 'mail'
                    WHEN \(WalletNoticeReader.isNotice) THEN 'walletNotice'
                    WHEN o.source = 'notification' THEN 'bankNotice' ELSE o.source END)
            """, arguments: [interval.start, interval.end]) == 0
    }

    // MARK: - Gaps

    static func gaps(_ db: Database, in interval: DateInterval, now: Date, calendar: Calendar) throws -> [SpendingGap] {
        var gaps: [SpendingGap] = []
        if let first = try firstRecorded(db).map({ calendar.startOfDay(for: $0) }), first > interval.start {
            gaps.append(.notRecordedBefore(first))
        }
        // Also said of a period that was over before the source began, unless the
        // ledger itself is no older.
        let sinceThen = DateInterval(start: interval.start, end: .distantFuture)
        gaps += try sourceStarts(db, in: sinceThen, calendar: calendar).filter {
            if case .startedOn(_, let day) = $0, let first = try firstRecorded(db) { day > calendar.startOfDay(for: first) } else { false }
        }
        gaps += try sourceGaps(db, in: interval, now: now)
        let waiting = try undecided(db, in: interval)
        if waiting.count > 0 { gaps.append(.waitingInReview(waiting.count)) }
        let unpriced = try unpriced(db, in: interval)
        if unpriced > 0 { gaps.append(.noRupeeAmount(unpriced)) }
        return gaps
    }

    static func firstRecorded(_ db: Database) throws -> Date? {
        try Date.fetchOne(db, sql: "SELECT MIN(occurredAt) FROM ledgerEntry")
    }

    /// Gmail says how far it has looked. An automation can only be silent, and a
    /// silent week may just be a quiet one, so that takes longer to mention.
    private static func sourceGaps(_ db: Database, in interval: DateInterval, now: Date) throws -> [SpendingGap] {
        let day: TimeInterval = 86_400
        let end = min(interval.end, now)
        return try SourceConnection.order(Column("channel")).fetchAll(db).compactMap { connection in
            let isMailbox = connection.channel == .email
            guard connection.hasImported || !isMailbox else { return nil }
            let seen = (isMailbox ? connection.completedThrough : nil) ?? connection.lastSuccessAt ?? connection.connectedAt
            guard seen < end else { return nil }
            if connection.problem == .accessExpired || connection.problem == .accessMissing { return .needsSignIn(connection.channel) }
            return end.timeIntervalSince(seen) >= (isMailbox ? day : 7 * day) ? .nothingSince(connection.channel, seen) : nil
        }
    }

    /// Sources that began partway. Before that, whatever they would have seen is
    /// only here if the user typed it.
    private static func sourceStarts(_ db: Database, in interval: DateInterval, calendar: Calendar) throws -> [SpendingGap] {
        try SourceConnection.order(Column("channel")).fetchAll(db).compactMap { connection in
            guard connection.channel != .email || connection.hasImported else { return nil }
            let day = calendar.startOfDay(for: connection.coveredFrom ?? connection.connectedAt)
            return day > interval.start && day < interval.end ? .startedOn(connection.channel, day) : nil
        }
    }

    /// The payments behind `SpendingGap.waitingInReview`.
    public func undecidedPayments(in interval: DateInterval) async throws -> UndecidedPayments {
        try await writer.read { db in try Self.undecided(db, in: interval) }
    }

    private static func undecided(_ db: Database, in interval: DateInterval) throws -> UndecidedPayments {
        var undecided = try paymentsWithoutEntry(db, in: interval)
        undecided.rows = try rows(db, where: """
            e.occurredAt >= \(interval.start) AND e.occurredAt < \(interval.end) AND e.lifecycle NOT IN ('failed', 'scheduled') AND (
                e.kind = 'unresolved'
                OR EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.needsCheck)
                OR EXISTS (SELECT 1 FROM entryLink l WHERE \(sql: isOpenDuplicate) AND l.toEntryID = e.id)
            )
            """)
        return undecided
    }

    /// Payments that wait for an amount, an account or a match, and count
    /// nowhere yet.
    private static func paymentsWithoutEntry(_ db: Database, in interval: DateInterval) throws -> UndecidedPayments {
        func isInside(_ date: Date) -> Bool { date >= interval.start && date < interval.end }
        func mayBeSpending(_ payment: ObservationCandidate) -> Bool {
            isInside(payment.eventAt) && payment.status != .failed && (payment.kind.isCategorizable || payment.kind == .unresolved)
        }
        var payments: [ObservationCandidate] = []
        // What two sources say about one purchase is one payment, as in Review.
        for held in try HeldObservation.fetchAll(db).map(\.candidate) where mayBeSpending(held) {
            if !payments.contains(where: { isSamePayment($0, held) }) { payments.append(held) }
        }
        payments += try StatementRowRecord.filter(Column("outcome") == StatementRowRecord.Outcome.question.rawValue)
            .fetchAll(db).map(\.candidate).filter(mayBeSpending)
        return UndecidedPayments(
            rows: [], payments: payments.sorted { $0.eventAt > $1.eventAt },
            drafts: try PaymentDraft.order(Column("eventAt").desc).fetchAll(db).filter { isInside($0.eventAt) }
        )
    }

    private static func unpriced(_ db: Database, in interval: DateInterval) throws -> Int {
        try SQLRequest<Int>(literal: "SELECT COUNT(*) FROM ledgerEntry e WHERE \(isUnpriced(in: interval))").fetchOne(db) ?? 0
    }

    private static func isUnpriced(in interval: DateInterval) -> SQL {
        """
        e.occurredAt >= \(interval.start) AND e.occurredAt < \(interval.end) AND e.currencyCode <> 'INR'
            AND e.kind IN ('purchase', 'fee', 'refund', 'unresolved') AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
        """
    }

    /// The payments behind `SpendingGap.noRupeeAmount`.
    public func rowsWithoutRupees(in interval: DateInterval) async throws -> [EntryRow] {
        try await writer.read { db in try Self.rows(db, where: Self.isUnpriced(in: interval)) }
    }
}
