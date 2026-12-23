import Foundation
import GRDB

extension LedgerStore {
    /// Every import with what still keeps it from being verified, newest first.
    public func statementReports() async throws -> [StatementReport] {
        try await writer.read { db in try Self.reports(db) }
    }

    /// The days each account has been checked against its statements without a
    /// gap, up to the latest one. Says nothing about when a source last synced.
    public func checkedPeriods() async throws -> [Account.ID: ClosedRange<Date>] {
        try await writer.read { db in
            var periods: [Account.ID: ClosedRange<Date>] = [:]
            let verified = try Self.reports(db).filter(\.isVerified).map(\.statement)
                .sorted { ($0.periodStart ?? .distantPast, $0.id) < ($1.periodStart ?? .distantPast, $1.id) }
            for statement in verified {
                guard let period = statement.period else { continue }
                if let known = periods[statement.accountID], BankDate.days(from: known.upperBound, to: period.lowerBound) <= 1 {
                    periods[statement.accountID] = known.lowerBound...max(known.upperBound, period.upperBound)
                } else {
                    periods[statement.accountID] = period
                }
            }
            return periods
        }
    }

    private static func reports(_ db: Database) throws -> [StatementReport] {
        let imports = try StatementImport.order(Column("periodEnd").desc, Column("importedAt").desc, Column("id")).fetchAll(db)
        return try imports.map { try report(on: $0, among: imports, db) }
    }

    private static func report(on statement: StatementImport, among imports: [StatementImport], _ db: Database) throws -> StatementReport {
        var questions = 0
        var unsettled: Set<LedgerEntry.ID> = []
        var missing: [ObservationCandidate] = []
        var changed: Int64 = 0
        var used: Set<LedgerEntry.ID> = []
        for row in try rows(of: statement.id, db) {
            var row = row
            if row.outcome == .covered {
                guard let cover = try StatementRowRecord.fetchOne(db, sql: "SELECT * FROM statementRow WHERE importID = ? AND ordinal = ?", arguments: [row.coveredByImportID, row.coveredByOrdinal])
                else { missing.append(row.candidate); continue }
                row = cover
            }
            guard row.outcome == .placed else { questions += 1; continue }
            let evidence = try PaymentObservation
                .filter(Column("source") == "statement" && Column("sourceScope") == row.importID && Column("sourceItemID") == String(row.ordinal))
                .fetchOne(db)
            // Deleted, moved to another account, or merged with another row.
            guard let evidence, let entry = try LedgerEntry.fetchOne(db, key: evidence.entryID),
                  entry.accountID == statement.accountID, used.insert(entry.id).inserted
            else { missing.append(row.candidate); continue }
            if try !PaymentObservation.filter(Column("entryID") == entry.id && Column("needsCheck") == true).isEmpty(db) { unsettled.insert(entry.id) }
            changed += abs(entry.amountMinor - row.amountMinor)
        }

        // A purchase that may also be here a second time isn't settled either.
        for link in try EntryLink.fetchAll(db, sql: "SELECT l.* FROM entryLink l WHERE \(isOpenDuplicate)") {
            unsettled.formUnion(used.intersection([link.fromEntryID, link.toEntryID]))
        }
        let toReview = questions + unsettled.count

        var problems = statement.problems
        if toReview > 0 { problems.append(.toReview(count: toReview)) }
        if !missing.isEmpty { problems.append(.missingRows(count: missing.count)) }
        if changed > 0 { problems.append(.changedAmounts(paise: changed)) }

        guard let period = statement.period else { return StatementReport(statement: statement, problems: problems, missing: missing) }
        let previous = imports.first {
            $0.accountID == statement.accountID && $0.id != statement.id
                && $0.periodEnd.map { BankDate.days(from: $0, to: period.lowerBound) } == 1
        }
        if let ending = previous?.closingMinor, let opening = statement.openingMinor, ending != opening {
            problems.append(.startsElsewhere(paise: opening - ending))
        }

        // A purchase near the end may be posted in the next period, so the next
        // statement answers for it.
        let day: TimeInterval = 86_400
        let settling: TimeInterval = 5 * day
        let from = period.lowerBound - (previous == nil ? 0 : settling - day)
        let until = period.upperBound + day - settling
        var unlisted = try from < until ? rows(db, where: """
            e.accountID = \(statement.accountID) AND e.currencyCode = 'INR' AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
            AND e.occurredAt >= \(from) AND e.occurredAt < \(until)
            AND NOT EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.source = 'statement')
            """) : []
        // Of those last days only what looks like a row that is already here.
        let listed = try rows(db, ids: Array(used))
        unlisted += try rows(db, where: """
            e.accountID = \(statement.accountID) AND e.currencyCode = 'INR' AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
            AND e.occurredAt >= \(max(from, until)) AND e.occurredAt < \(period.upperBound + day)
            AND NOT EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.source = 'statement')
            """).filter { late in
            listed.contains {
                $0.entry.amountMinor == late.entry.amountMinor
                    && abs(BankDate.days(from: late.entry.occurredAt, to: $0.entry.occurredAt)) <= 4
                    && MerchantLikeness(late.entry.merchantName, [$0.entry.merchantName]).isSameShop
            }
        }
        if !unlisted.isEmpty { problems.append(.notOnStatement(count: unlisted.count)) }
        return StatementReport(statement: statement, problems: problems, unlisted: unlisted, missing: missing)
    }
}
