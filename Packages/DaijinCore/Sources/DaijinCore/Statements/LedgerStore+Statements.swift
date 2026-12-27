import Foundation
import GRDB

extension LedgerStore {
    // MARK: - Import

    /// Refuses a file that was imported before, and suggests the account whose
    /// saved bank and digits are the ones printed on it.
    public func suggestedAccount(for readout: StatementReadout) async throws -> Account.ID? {
        try await writer.read { db in
            if let known = try StatementImport.filter(Column("fingerprint") == readout.fingerprint).fetchOne(db) {
                throw StatementError.alreadyImported(known.importedAt)
            }
            return try readout.hint.flatMap { try Self.accountNamed(by: $0, db) }
        }
    }

    /// Tries the import and takes it back, so the preview can't differ from it.
    public func planStatement(_ readout: StatementReadout, into accountID: Account.ID) async throws -> StatementPlan {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in
            var plan = StatementPlan()
            try db.inSavepoint {
                let id = try Self.insertStatement(readout, into: accountID, now: .now, db)
                let rows = try Self.rows(of: id, db)
                plan.covered = rows.count { $0.outcome == .covered }
                plan.toAsk = rows.count { $0.outcome == .question }
                // A new entry has only this statement to vouch for it.
                plan.added = try Int.fetchOne(db, sql: """
                    SELECT COUNT(*) FROM observation o WHERE o.source = 'statement' AND o.sourceScope = ?
                    AND NOT EXISTS (SELECT 1 FROM observation x WHERE x.entryID = o.entryID AND x.id <> o.id)
                    """, arguments: [id]) ?? 0
                let digits = try Account.fetchOne(db, key: accountID)?.lastFour
                plan.hasOtherDigits = digits != nil && readout.digits != nil && digits != readout.digits
                plan.matched = rows.count - plan.covered - plan.toAsk - plan.added
                return .rollback
            }
            return plan
        }
    }

    /// Adds a whole statement, or nothing.
    @discardableResult
    public func importStatement(_ readout: StatementReadout, into accountID: Account.ID, now: Date = .now) async throws -> StatementImport.ID {
        // The demo is a fixed story. Nothing real may enter it.
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in try Self.insertStatement(readout, into: accountID, now: now, db) }
    }

    private static func insertStatement(_ readout: StatementReadout, into accountID: Account.ID, now: Date, _ db: Database) throws -> String {
        guard let account = try Account.fetchOne(db, key: accountID) else { throw LedgerError.accountNotFound }
        guard (account.kind == .creditCard) == readout.layout.isCard, account.kind != .cash else {
            throw StatementError.wrongAccountKind(needsCard: readout.layout.isCard)
        }
        guard account.issuer == nil || account.issuer == .other || account.issuer == readout.layout.issuer else {
            throw StatementError.wrongBank(readout.layout.issuer)
        }
        if let known = try StatementImport.filter(Column("fingerprint") == readout.fingerprint).fetchOne(db) {
            throw StatementError.alreadyImported(known.importedAt)
        }
        let statement = StatementImport(
            id: UUID().uuidString, accountID: accountID, fingerprint: readout.fingerprint, layout: readout.layout,
            periodStart: readout.period?.lowerBound, periodEnd: readout.period?.upperBound, rowCount: readout.rows.count,
            openingMinor: readout.totals.openingMinor, closingMinor: readout.totals.closingMinor,
            problems: readout.problems, importedAt: now
        )
        try statement.insert(db)
        let rows = readout.rows.enumerated().map { index, row in
            StatementRowRecord(importID: statement.id, ordinal: index + 1, candidate: row.candidate)
        }
        for row in rows { try row.insert(db) }
        try place(rows, of: statement, now: now, db)
        try linkMovements(now: now, db)
        return statement.id
    }

    static func rows(of importID: String, _ db: Database) throws -> [StatementRowRecord] {
        try StatementRowRecord.filter(Column("importID") == importID).order(Column("ordinal")).fetchAll(db)
    }

    static func isOnStatement(_ db: Database, _ id: LedgerEntry.ID) throws -> Bool {
        try !PaymentObservation.filter(Column("entryID") == id && Column("source") == "statement").isEmpty(db)
    }

    // MARK: - Undo

    /// Takes a whole import back, today or months later. Whatever another source
    /// or the user also recorded stays, as it was before the statement.
    public func removeStatement(_ id: StatementImport.ID, now: Date = .now) async throws {
        try await writer.write { db in
            guard try StatementImport.exists(db, key: id) else { return }
            try Self.handOver(rowsOf: id, db)
            let kinds = try Self.replacedKinds(by: id, db)
            let evidence = PaymentObservation.filter(Column("source") == "statement" && Column("sourceScope") == id)
            let removed = try evidence.fetchAll(db)
            try evidence.deleteAll(db)
            try StatementImport.deleteOne(db, key: id)
            try Self.withdraw(removed, now: now, db)
            for (entryID, kind) in kinds { try Self.giveBack(kind, to: entryID, now: now, db) }
            for (entryID, _) in kinds { try Self.settleReversals(like: entryID, now: now, db) }
            try Self.linkMovements(now: now, db)
        }
    }

    /// Rows an overlapping statement also lists become that statement's own, with
    /// everything the user did to their purchases, a deletion included.
    private static func handOver(rowsOf id: String, _ db: Database) throws {
        let covered = try StatementRowRecord
            .filter(Column("coveredByImportID") == id).order(Column("importID"), Column("ordinal")).fetchAll(db)
        for (ordinal, heirs) in Dictionary(grouping: covered, by: \.coveredByOrdinal) {
            guard let ordinal, var heir = heirs.first,
                  let row = try StatementRowRecord.fetchOne(db, key: ["importID": id, "ordinal": ordinal]) else { continue }
            heir.outcome = row.outcome
            heir.suggestedEntryID = row.suggestedEntryID
            heir.replacedKind = row.replacedKind
            heir.coveredByImportID = nil
            heir.coveredByOrdinal = nil
            try heir.update(db)
            try db.execute(sql: """
                UPDATE observation SET sourceScope = ?, sourceItemID = ? WHERE source = 'statement' AND sourceScope = ? AND sourceItemID = ?
                """, arguments: [heir.importID, String(heir.ordinal), id, String(ordinal)])
            for var other in heirs.dropFirst() {
                other.coveredByImportID = heir.importID
                other.coveredByOrdinal = heir.ordinal
                try other.update(db)
            }
        }
    }

    private static func replacedKinds(by id: String, _ db: Database) throws -> [(LedgerEntry.ID, LedgerEntry.Kind)] {
        try rows(of: id, db).compactMap { row in
            guard row.outcome == .placed, let kind = row.replacedKind else { return nil }
            let entryID = try PaymentObservation
                .filter(Column("source") == "statement" && Column("sourceScope") == id && Column("sourceItemID") == String(row.ordinal))
                .fetchOne(db)?.entryID
            return entryID.map { ($0, kind) }
        }
    }

    /// Without the statement nobody knows what the payment was for again, unless
    /// the user said so.
    private static func giveBack(_ kind: LedgerEntry.Kind, to id: LedgerEntry.ID, now: Date, _ db: Database) throws {
        guard var entry = try LedgerEntry.fetchOne(db, key: id), try overrides(db, for: id).isDisjoint(with: [.kind, .category]) else { return }
        entry.kind = kind
        if !kind.isCategorizable {
            entry.categoryID = nil
            entry.categorySource = nil
        } else {
            let decision = try CategoryResolver.decide(db, for: MerchantIdentity(name: entry.merchantName))
            entry.categoryID = decision.categoryID
            entry.categorySource = decision.source
        }
        entry.updatedAt = now
        try entry.update(db)
        try EntryLink.filter(Column("kind") == EntryLink.Kind.transferCounterpart.rawValue)
            .filter(Column("fromEntryID") == id || Column("toEntryID") == id).deleteAll(db)
        try applyPayeeRule(to: id, now: now, db)
    }

    // MARK: - Questions

    static func statementQuestions(_ db: Database) throws -> [ReviewItem] {
        try StatementRowRecord.filter(Column("outcome") == StatementRowRecord.Outcome.question.rawValue).fetchAll(db).compactMap { row in
            guard let statement = try StatementImport.fetchOne(db, key: row.importID) else { return nil }
            return .statementRow(StatementQuestion(
                importID: row.importID, ordinal: row.ordinal, candidate: row.candidate, accountID: statement.accountID,
                match: try row.suggestedEntryID.flatMap { try Self.rows(db, ids: [$0]).first }
            ))
        }
    }

    /// The user says whether the row is the suggested purchase or one of its own.
    /// Either way they have now checked it.
    public func answer(_ question: StatementQuestion, isSame: Bool, now: Date = .now) async throws -> LedgerUndo {
        let id = isSame ? question.match?.id : LedgerEntry.ID.make()
        guard let id else { throw LedgerError.entryNotFound }
        return try await mutate(scope: { db in
            let row = question.candidate
            let partners = try isSame ? [] : Self.reversalPartners(ofAmount: row.amount, on: question.accountID, db)
            return UndoScope(entryIDs: partners.union([id]), question: question)
        }) { db in
            guard var row = try StatementRowRecord.fetchOne(db, key: ["importID": question.importID, "ordinal": question.ordinal]),
                  row.outcome == .question else { throw LedgerError.entryNotFound }
            var candidate = row.candidate
            candidate.needsCheck = false
            if isSame {
                guard try !Self.isOnStatement(db, id) else { throw LedgerError.unsupportedEdit }
                row.replacedKind = try Self.post(
                    candidate, to: id, reason: Self.confirmedReason, isSettled: true, now: now, db
                )
            } else {
                _ = try Self.insertEntry(for: candidate, id: id, accountID: question.accountID, now: now, db)
            }
            row.outcome = .placed
            row.suggestedEntryID = nil
            try row.update(db)
            try Self.linkMovements(now: now, db)
        }
    }
}
