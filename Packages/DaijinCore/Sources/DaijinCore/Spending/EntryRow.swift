import Foundation
import GRDB

/// An entry together with the names a list needs to show it.
public struct EntryRow: Identifiable, Hashable, Sendable {
    public var entry: LedgerEntry
    public var account: Account
    public var category: SpendingCategory?
    /// The other side of a transfer or repayment.
    public var counterpart: Account?
    public var sources: [PaymentObservation.Source]

    public var id: LedgerEntry.ID { entry.id }

    /// What the user may say this was instead. A transfer they entered stays one.
    public func canBecome(_ kind: LedgerEntry.Kind) -> Bool {
        (counterpart == nil || !sources.contains(.manual)) && entry.kind != kind && Self.canBecome(kind, entry, on: account)
    }

    static func canBecome(_ kind: LedgerEntry.Kind, _ entry: LedgerEntry, on account: Account) -> Bool {
        let isLeaving = entry.amountMinor < 0
        return switch kind {
        case .purchase: isLeaving
        // Money can also come in from the user's own account elsewhere.
        case .ownTransfer: isLeaving || account.kind == .bank
        case .income: !isLeaving && account.kind == .bank
        case .cardRepayment: account.kind == (isLeaving ? .bank : .creditCard)
        case .refund: !isLeaving && account.kind != .cash
        case .fee, .unresolved: false
        }
    }
}

/// A day of Activity with its spending taken from the shared total.
public struct ActivityDay: Identifiable, Equatable, Sendable {
    public var date: Date
    public var total: SpendingTotal
    public var rows: [EntryRow]
    public var id: Date { date }
}

public struct ActivitySummary: Equatable, Sendable {
    /// Of everything the filter covers, also what is on later pages.
    public var total: SpendingTotal
    public var days: [ActivityDay]
    /// Where the next page goes on. `nil` when nothing is earlier.
    public var continuesBefore: Date?

    public var isEmpty: Bool { days.isEmpty }
    public var rowCount: Int { days.reduce(0) { $0 + $1.rows.count } }
}

/// An entry with the evidence and links behind it.
public struct EntryDetail: Equatable, Sendable {
    public struct Related: Identifiable, Equatable, Sendable {
        public var link: EntryLink
        public var row: EntryRow
        public var id: EntryLink.ID { link.id }
    }

    public var row: EntryRow
    public var observations: [PaymentObservation]
    public var related: [Related]
    public var overrides: Set<EntryOverride.Field>
    public var rule: MerchantRule?
}

extension LedgerStore {
    public func activity(matching filter: LedgerFilter, calendar: Calendar) async throws -> ActivitySummary {
        try await writer.read { db in
            ActivitySummary(
                total: try SpendingLedger.total(db, matching: filter),
                days: try Self.activityDays(db, matching: filter, calendar: calendar)
            )
        }
    }

    /// The days on one page of Activity, counted from its newest entry.
    static let activityPageDays = 90

    /// Activity a stretch at a time, newest first. Its days are whole, and so are
    /// their totals. `total` covers everything the filter does, on every page.
    ///
    /// - Parameter end: `continuesBefore` of the page before. `nil` for the first.
    public func activityPage(matching filter: LedgerFilter, before end: Date? = nil, calendar: Calendar) async throws -> ActivitySummary {
        try await writer.read { db in
            let shown: SQL = "\(filter.condition) AND \(Self.hidesArrivingLeg(filter))"
            func newest(before moment: Date) throws -> Date? {
                try SQLRequest<Date>(literal: """
                    SELECT e.occurredAt FROM ledgerEntry e
                    WHERE \(shown) AND e.occurredAt < \(moment) ORDER BY e.occurredAt DESC LIMIT 1
                    """).fetchOne(db)
            }
            var page = ActivitySummary(total: try SpendingLedger.total(db, matching: filter), days: [])
            let until = min(end ?? .distantFuture, filter.interval?.end ?? .distantFuture)
            guard let latest = try newest(before: until) else { return page }
            let day = calendar.startOfDay(for: latest)
            let first = calendar.date(byAdding: .day, value: 1 - Self.activityPageDays, to: day) ?? day
            var stretch = filter
            stretch.interval = DateInterval(start: max(first, filter.interval?.start ?? first), end: until)
            page.days = try Self.activityDays(db, matching: stretch, calendar: calendar)
            page.continuesBefore = try newest(before: first) == nil ? nil : first
            return page
        }
    }

    private static func activityDays(_ db: Database, matching filter: LedgerFilter, calendar: Calendar) throws -> [ActivityDay] {
        let rows = try rows(db, where: "\(filter.condition) AND \(hidesArrivingLeg(filter))")
        let lines = try SpendingLedger.fetchLines(db, matching: filter)
        let linesByDay = Dictionary(grouping: lines) { calendar.startOfDay(for: $0.occurredAt) }
        let rowsByDay = Dictionary(grouping: rows) { calendar.startOfDay(for: $0.entry.occurredAt) }
        return try rowsByDay.keys.sorted(by: >).map { date in
            ActivityDay(date: date, total: try SpendingLedger.total(of: linesByDay[date] ?? []), rows: rowsByDay[date] ?? [])
        }
    }

    /// A linked transfer has a row per account. Show it once unless one account
    /// is being inspected on its own.
    private static func hidesArrivingLeg(_ filter: LedgerFilter) -> SQL {
        filter.accountID == nil
            ? "NOT EXISTS (SELECT 1 FROM entryLink l WHERE l.kind = 'transferCounterpart' AND l.toEntryID = e.id)"
            : "1"
    }

    /// The entries behind an amount awaiting confirmation.
    public func awaitingRows(matching filter: LedgerFilter) async throws -> [EntryRow] {
        try await writer.read { db in
            let lines = try SpendingLedger.fetchLines(db, matching: filter)
            return try Self.rows(db, ids: lines.filter { $0.awaitingMinor != 0 }.map(\.entryID))
        }
    }

    /// The entries counted as confirmed spending for a filter.
    public func confirmedRows(matching filter: LedgerFilter) async throws -> [EntryRow] {
        try await writer.read { db in
            let lines = try SpendingLedger.fetchLines(db, matching: filter)
            return try Self.rows(db, ids: lines.filter { $0.confirmedMinor != 0 }.map(\.entryID))
        }
    }

    public func detail(for id: LedgerEntry.ID) async throws -> EntryDetail {
        try await writer.read { db in
            guard let row = try Self.rows(db, ids: [id]).first else { throw LedgerError.entryNotFound }
            let links = try EntryLink
                .filter(Column("fromEntryID") == id || Column("toEntryID") == id)
                .filter(Column("state") != EntryLink.State.dismissed.rawValue)
                .order(Column("createdAt"))
                .fetchAll(db)
            return EntryDetail(
                row: row,
                observations: try PaymentObservation
                    .filter(Column("entryID") == id)
                    .order(Column("receivedAt"), Column("id"))
                    .fetchAll(db),
                related: try links.compactMap { link in
                    let otherID = link.fromEntryID == id ? link.toEntryID : link.fromEntryID
                    return try Self.rows(db, ids: [otherID]).first.map { EntryDetail.Related(link: link, row: $0) }
                },
                overrides: Set(try EntryOverride.filter(Column("entryID") == id).fetchAll(db).map(\.field)),
                rule: try MerchantRule.fetchOne(db, key: row.entry.merchantKey)
            )
        }
    }

    // MARK: - Row loading

    static func rows(_ db: Database, ids: [LedgerEntry.ID]) throws -> [EntryRow] {
        guard !ids.isEmpty else { return [] }
        return try rows(db, where: "e.id IN \(ids)")
    }

    static func rows(_ db: Database, where condition: SQL) throws -> [EntryRow] {
        let entries = try SQLRequest<LedgerEntry>(literal: """
            SELECT e.* FROM ledgerEntry e
            WHERE \(condition)
            ORDER BY e.occurredAt DESC, e.id
            """).fetchAll(db)
        guard !entries.isEmpty else { return [] }
        // A few entries are looked up by themselves, many all at once.
        let ids = entries.map(\.id), isFew = ids.count <= 500
        let theirReports: SQL = isFew ? "entryID IN \(ids)" : "1"
        let theirLinks: SQL = isFew ? "(l.fromEntryID IN \(ids) OR l.toEntryID IN \(ids))" : "1"

        let accounts = Dictionary(uniqueKeysWithValues: try Account.fetchAll(db).map { ($0.id, $0) })
        let categories = Dictionary(uniqueKeysWithValues: try SpendingCategory.fetchAll(db).map { ($0.id, $0) })

        var sources: [LedgerEntry.ID: [PaymentObservation.Source]] = [:]
        for row in try SQLRequest<Row>(literal: "SELECT DISTINCT entryID, source FROM observation WHERE \(theirReports)").fetchAll(db) {
            guard let source = PaymentObservation.Source(rawValue: row["source"]) else { continue }
            sources[row["entryID"], default: []].append(source)
        }

        var counterparts: [LedgerEntry.ID: Account.ID] = [:]
        for row in try SQLRequest<Row>(literal: """
            SELECT l.fromEntryID AS fromID, l.toEntryID AS toID, f.accountID AS fromAccount, t.accountID AS toAccount
            FROM entryLink l
            JOIN ledgerEntry f ON f.id = l.fromEntryID
            JOIN ledgerEntry t ON t.id = l.toEntryID
            WHERE l.kind = 'transferCounterpart' AND \(theirLinks)
            """).fetchAll(db) {
            counterparts[row["fromID"]] = row["toAccount"] as Account.ID
            counterparts[row["toID"]] = row["fromAccount"] as Account.ID
        }

        return entries.compactMap { entry in
            guard let account = accounts[entry.accountID] else { return nil }
            let order = PaymentObservation.Source.allCases
            return EntryRow(
                entry: entry,
                account: account,
                category: entry.categoryID.flatMap { categories[$0] },
                counterpart: counterparts[entry.id].flatMap { accounts[$0] },
                sources: (sources[entry.id] ?? []).sorted {
                    (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0)
                }
            )
        }
    }
}
