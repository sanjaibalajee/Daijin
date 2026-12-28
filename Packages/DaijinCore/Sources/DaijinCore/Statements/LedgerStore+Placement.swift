import Foundation
import GRDB

extension LedgerStore {
    /// Card statements list the day of purchase, which can precede the period.
    static let earlyDays = 7

    /// Files the rows of one statement, each to at most one purchase and each
    /// purchase to at most one row. The strongest evidence is used up first.
    static func place(_ rows: [StatementRowRecord], of statement: StatementImport, now: Date, _ db: Database) throws {
        var open = try coverRows(rows, of: statement, db)
        guard let first = open.map(\.day).min(), let last = open.map(\.day).max() else { return }

        let day: TimeInterval = 86_400
        var free = try LedgerEntry
            .filter(Column("accountID") == statement.accountID && Column("lifecycle") != LedgerEntry.Lifecycle.scheduled.rawValue)
            .filter((first - 6 * day...last + 6 * day).contains(Column("occurredAt")))
            .order(Column("occurredAt"), Column("id"))
            .fetchAll(db)
            .compactMap { entry -> Purchase? in
                let evidence = try evidence(db, for: entry.id)
                return evidence.contains { $0.source == .statement } ? nil : Purchase(entry: entry, evidence: evidence)
            }

        /// Gives each open row the best free purchase `rank` accepts.
        func pass(_ settle: (StatementRowRecord, Purchase) throws -> Void, _ rank: (StatementRowRecord, Purchase) -> Int?) throws {
            var left: [StatementRowRecord] = []
            for row in open {
                let best = free.indices.compactMap { index in rank(row, free[index]).map { (index, $0) } }.min { $0.1 < $1.1 }
                if let best {
                    try settle(row, free.remove(at: best.0))
                } else {
                    left.append(row)
                }
            }
            open = left
        }
        func attach(_ reason: String) -> (StatementRowRecord, Purchase) throws -> Void {
            { row, purchase in
                var row = row
                row.replacedKind = try post(row.candidate, to: purchase.entry.id, reason: reason, now: now, db)
                try finish(row, .placed, db)
            }
        }
        func ask(_ row: StatementRowRecord, _ purchase: Purchase) throws {
            try finish(row, .question, suggesting: purchase.entry.id, db)
        }

        // 1. The bank's own reference. It also proves a hold that settled at
        // another amount, once the reading itself is trusted.
        try pass(attach("Same bank reference")) { row, purchase in
            purchase.shares(row.candidate) && (purchase.has(row.candidate.amount) || !row.candidate.needsCheck) ? 0 : nil
        }
        try pass(ask) { row, purchase in purchase.shares(row.candidate) ? 0 : nil }

        // 2. The same amount and shop, the closest days first. Purchases that fit
        // equally well are interchangeable; the better confirmed one goes first.
        for days in [0, 1, 2, 3, 4, -1, -2] {
            try pass(attach("Same amount and shop on your statement")) { row, purchase in
                guard purchase.days(to: row) == days, purchase.postingDays.contains(days), purchase.has(row.candidate.amount),
                      purchase.canBe(row.candidate), purchase.agreesOnKind(row.candidate), purchase.isSameShop(row.candidate) else { return nil }
                return -purchase.entry.lifecycle.certainty
            }
        }
        // 3. A payment between accounts carries no shop. The amount and a few days
        // either way are enough when nothing else fits.
        let movements = free.filter(\.entry.kind.isMovement)
        try pass(attach("Same amount within days on your statement")) { row, purchase in
            guard purchase.isMovement(row), row.candidate.kind != .refund, movements.count(where: { $0.isMovement(row) }) == 1 else { return nil }
            return 0
        }
        // 4. Weaker likeness is a question, never a guess. The row waits outside
        // the ledger, so nothing counts twice meanwhile.
        try pass(ask) { row, purchase in
            if purchase.isMovement(row) { return 50 }
            let days = purchase.days(to: row)
            guard (-2...4).contains(days), purchase.has(row.candidate.amount), purchase.canBe(row.candidate) else { return nil }
            return abs(days) + (purchase.sharesWord(row.candidate) ? 0 : 10)
        }
        // 5. The same shop at another amount: a hold that settled, or a price in
        // another currency.
        try pass(ask) { row, purchase in
            let days = purchase.days(to: row)
            guard (0...5).contains(days), purchase.canBe(row.candidate), purchase.isSameShop(row.candidate),
                  purchase.entry.currencyCode != row.candidate.amount.currencyCode
                    || isPlausibleSettlement(purchase.entry.amountMinor, row.amountMinor) else { return nil }
            return days
        }
        // 6. Nothing like it is here yet.
        for row in open {
            _ = try insertEntry(for: row.candidate, accountID: statement.accountID, now: now, db)
            try finish(row, .placed, db)
        }
    }

    /// A payment Daijin knew before the statement.
    private struct Purchase {
        var entry: LedgerEntry
        var evidence: [PaymentObservation]

        /// A purchase is posted within a few days of being made. A day typed from
        /// memory can also be late.
        var postingDays: ClosedRange<Int> { evidence.allSatisfy { $0.source == .manual } ? -2...4 : 0...4 }

        func days(to row: StatementRowRecord) -> Int { BankDate.days(from: entry.occurredAt, to: row.day) }

        /// The user may count only a part of what was paid.
        func has(_ amount: Money) -> Bool { entry.amount == amount || evidence.contains { $0.amount == amount } }

        func shares(_ candidate: ObservationCandidate) -> Bool {
            candidate.referenceKind != nil && isSameDirection(candidate)
                && evidence.contains { $0.referenceKind == candidate.referenceKind && $0.referenceValue == candidate.referenceValue }
        }

        func canBe(_ candidate: ObservationCandidate) -> Bool {
            // A posted debit after a decline is another payment.
            guard entry.lifecycle != .failed, isSameDirection(candidate) else { return false }
            guard (entry.kind == .fee) == (candidate.kind == .fee) || entry.kind != .fee && isSameShop(candidate) else { return false }
            return !evidence.contains { $0.referenceKind != nil && $0.referenceKind == candidate.referenceKind && $0.referenceValue != candidate.referenceValue }
        }

        /// A statement may say what an unidentified payment was, but not that a
        /// purchase was none.
        func agreesOnKind(_ candidate: ObservationCandidate) -> Bool {
            !candidate.kind.isMovement || entry.kind == .unresolved || entry.kind.isMovement
        }

        func isMovement(_ row: StatementRowRecord) -> Bool {
            entry.kind.isMovement && entry.lifecycle != .failed && entry.amount == row.candidate.amount && (-4...4).contains(days(to: row))
                && [.cardRepayment, .ownTransfer, .unresolved, .income, .refund].contains(row.candidate.kind)
        }

        private func isSameDirection(_ candidate: ObservationCandidate) -> Bool { (entry.amountMinor < 0) == (candidate.amount.minorUnits < 0) }
        private func likeness(_ candidate: ObservationCandidate) -> MerchantLikeness {
            MerchantLikeness(candidate.merchantText, [entry.merchantName] + evidence.map(\.merchantText))
        }
        func isSameShop(_ candidate: ObservationCandidate) -> Bool { likeness(candidate).isSameShop }
        func sharesWord(_ candidate: ObservationCandidate) -> Bool { likeness(candidate) != .different }
    }

    // MARK: - Overlapping statements

    /// Two statements covering the same days list the same rows for them. Pairs
    /// them one to one and returns the rows only this statement has, so a third
    /// identical purchase in the later file still counts.
    private static func coverRows(_ rows: [StatementRowRecord], of statement: StatementImport, _ db: Database) throws -> [StatementRowRecord] {
        guard let span = try span(of: statement, db) else { return rows }
        var open = rows
        let others = try StatementImport
            .filter(Column("accountID") == statement.accountID && Column("id") != statement.id)
            .order(Column("importedAt"), Column("id"))
            .fetchAll(db)
        for other in others {
            guard let otherSpan = try self.span(of: other, db), span.overlaps(otherSpan) else { continue }
            let shared = span.clamped(to: otherSpan)
            let early = statement.layout.isCard ? earlyDays : 0
            func isShared(_ row: StatementRowRecord) -> Bool {
                row.day <= shared.upperBound && BankDate.days(from: row.day, to: shared.lowerBound) <= early
            }
            let taken = Set(try StatementRowRecord
                .filter(Column("importID") == statement.id && Column("coveredByImportID") == other.id)
                .fetchAll(db).compactMap(\.coveredByOrdinal))
            var known = try self.rows(of: other.id, db).filter { $0.outcome != .covered && !taken.contains($0.ordinal) && isShared($0) }
            // The same words first. Two files may still word one row differently.
            for needsSameWords in [true, false] {
                var left: [StatementRowRecord] = []
                for row in open {
                    let match = isShared(row) ? known.firstIndex {
                        $0.day == row.day && $0.amountMinor == row.amountMinor && (!needsSameWords || $0.signature == row.signature)
                    } : nil
                    if let match {
                        let cover = known.remove(at: match)
                        var row = row
                        row.outcome = .covered
                        row.coveredByImportID = cover.importID
                        row.coveredByOrdinal = cover.ordinal
                        row.suggestedEntryID = nil
                        try row.update(db)
                    } else {
                        left.append(row)
                    }
                }
                open = left
            }
        }
        return open
    }

    private static func span(of statement: StatementImport, _ db: Database) throws -> ClosedRange<Date>? {
        if let period = statement.period { return period }
        let days = try rows(of: statement.id, db).map(\.day)
        guard let first = days.min(), let last = days.max() else { return nil }
        return first...last
    }

    // MARK: - Writing

    private static func finish(
        _ row: StatementRowRecord, _ outcome: StatementRowRecord.Outcome, suggesting id: LedgerEntry.ID? = nil, _ db: Database
    ) throws {
        var row = row
        row.outcome = outcome
        row.suggestedEntryID = id
        row.coveredByImportID = nil
        row.coveredByOrdinal = nil
        try row.update(db)
    }

    /// Adds a statement row to a purchase that is already here: the posted day, the
    /// settled amount and what it was for, and nothing the user changed. Returns
    /// what it was taken for before, if that changed.
    ///
    /// `isSettled` means the user has just agreed to the new amount.
    static func post(
        _ candidate: ObservationCandidate, to id: LedgerEntry.ID, reason: String, isSettled: Bool = false, now: Date, _ db: Database
    ) throws -> LedgerEntry.Kind? {
        let isReported = try evidence(db, for: id).contains { $0.amount == candidate.amount }
        try attach(candidate.observation(for: id, reason: reason), now: now, db)
        var replaced: LedgerEntry.Kind?
        if var entry = try LedgerEntry.fetchOne(db, key: id) {
            var edited = try overrides(db, for: id)
            if isSettled, !isReported, edited.remove(.amount) != nil {
                try EntryOverride.deleteOne(db, key: ["entryID": id, "field": EntryOverride.Field.amount.rawValue])
            }
            if !edited.contains(.amount) { settle(&entry, at: candidate.amount) }
            // The bank knows that money sent through an app paid a card, and that
            // unexplained credits were a payment towards it.
            let isCardBill = candidate.kind == .cardRepayment
                && (entry.kind == .refund || entry.kind == .purchase && !edited.contains(.category))
            if entry.kind == .unresolved && candidate.kind != .unresolved || isCardBill, !edited.contains(.kind) {
                replaced = entry.kind
                entry.kind = candidate.kind
                if entry.kind.isCategorizable, entry.categorySource != .explicit {
                    let decision = try CategoryResolver.decide(db, for: MerchantIdentity(name: entry.merchantName))
                    entry.categoryID = decision.categoryID
                    entry.categorySource = decision.source
                } else if !entry.kind.isCategorizable {
                    entry.categoryID = nil
                    entry.categorySource = nil
                }
            }
            entry.updatedAt = now
            try entry.update(db)
        }
        try reconcileChecks(on: id, now: now, db)
        return replaced
    }

    /// The first amount stays with the evidence that reported it.
    static func settle(_ entry: inout LedgerEntry, at amount: Money) {
        if entry.currencyCode != amount.currencyCode {
            entry.originalAmountMinor = entry.amountMinor
            entry.originalCurrencyCode = entry.currencyCode
            entry.currencyCode = amount.currencyCode
        }
        entry.amountMinor = amount.minorUnits
    }

    // MARK: - Repayments and refunds

    /// Joins the two sides of a card payment, and refunds to their purchase.
    ///
    /// `entry` limits it to what a change to that one could affect.
    static func linkMovements(around entry: LedgerEntry? = nil, now: Date, _ db: Database) throws {
        let amount: SQL = entry.map { "ABS(e.amountMinor) = \(abs($0.amountMinor))" } ?? "1"
        // Asking is pointless once the debit is known to be something.
        try db.execute(sql: """
            DELETE FROM entryLink WHERE kind = 'possibleTransfer' AND state = 'open'
                AND fromEntryID IN (SELECT id FROM ledgerEntry WHERE kind <> 'unresolved')
            """)
        let unlinked: SQL = """
            NOT EXISTS (SELECT 1 FROM entryLink l WHERE (l.kind = 'transferCounterpart' OR l.kind = 'possibleTransfer' AND l.state = 'open') AND e.id IN (l.fromEntryID, l.toEntryID))
            AND e.currencyCode = 'INR' AND e.lifecycle IN ('provisional', 'confirmed', 'posted') AND \(amount)
            """
        var cards = try SQLRequest<LedgerEntry>(literal: """
            SELECT e.* FROM ledgerEntry e JOIN account a ON a.id = e.accountID
            WHERE a.kind = 'creditCard' AND e.kind = 'cardRepayment' AND e.amountMinor > 0 AND \(unlinked)
            ORDER BY e.occurredAt, e.id
            """).fetchAll(db)
        var banks = try SQLRequest<LedgerEntry>(literal: """
            SELECT e.* FROM ledgerEntry e JOIN account a ON a.id = e.accountID
            WHERE a.kind = 'bank' AND e.kind IN ('cardRepayment', 'unresolved') AND e.amountMinor < 0 AND \(unlinked)
            ORDER BY e.occurredAt, e.id
            """).fetchAll(db)

        // Pairs the user has ruled out. Either side may still belong to another.
        let refused = Set(try EntryLink
            .filter(Column("kind") == EntryLink.Kind.possibleTransfer.rawValue && Column("state") == EntryLink.State.dismissed.rawValue)
            .fetchAll(db).map { [$0.fromEntryID, $0.toEntryID] })

        // The numbers a bank printed for the card it paid, and those of the cards.
        let named = try Dictionary(uniqueKeysWithValues: banks.map { ($0.id, try numbersPaid(by: $0.id, db)) })
        let known = try Dictionary(uniqueKeysWithValues: Set(cards.map(\.accountID)).map { ($0, try numbers(of: $0, db)) })

        /// The bank posts first, or a day after when the card credits at once.
        func distance(_ bank: LedgerEntry, _ card: LedgerEntry) -> Int? {
            guard bank.amountMinor == -card.amountMinor, !refused.contains([bank.id, card.id]) else { return nil }
            if let paid = named[bank.id], let own = known[card.accountID], !paid.isEmpty, !own.isEmpty, own.isDisjoint(with: paid) { return nil }
            let days = BankDate.days(from: bank.occurredAt, to: card.occurredAt)
            return (-2...5).contains(days) ? abs(days) : nil
        }
        // What the bank itself calls a card payment first, then what only fits.
        for isNamed in [true, false] {
            for card in cards {
                let fitting = banks.indices.compactMap { index -> (Int, Int)? in
                    guard (banks[index].kind == .cardRepayment) == isNamed else { return nil }
                    return distance(banks[index], card).map { (index, $0) }
                }
                guard let best = fitting.min(by: { $0.1 < $1.1 }) else { continue }
                let bank = banks.remove(at: best.0)
                cards.removeAll { $0.id == card.id }
                try EntryLink(
                    kind: isNamed ? .transferCounterpart : .possibleTransfer, from: bank.id, to: card.id,
                    state: isNamed ? .accepted : .open, createdAt: now
                ).insert(db)
            }
        }
        try linkRefunds(only: entry?.id, now: now, db)
    }

    private static func linkRefunds(only id: LedgerEntry.ID?, now: Date, _ db: Database) throws {
        let refunds = try LedgerEntry.fetchAll(db, sql: """
            SELECT e.* FROM ledgerEntry e
            WHERE e.kind = 'refund' AND e.merchantKey <> '' AND e.currencyCode = 'INR'
                AND EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.source = 'statement')
                AND NOT EXISTS (SELECT 1 FROM entryLink l WHERE l.kind = 'refundOf' AND l.fromEntryID = e.id)
            """)
        for var refund in refunds where id == nil || refund.id == id {
            let words = refund.merchantName
            let purchases = try LedgerEntry
                .filter(Column("accountID") == refund.accountID && Column("kind") == "purchase" && Column("currencyCode") == "INR")
                .filter(Column("amountMinor") <= -refund.amountMinor)
                .filter((refund.occurredAt - 120 * 86_400...refund.occurredAt + 43_200).contains(Column("occurredAt")))
                .fetchAll(db)
                .filter { MerchantLikeness(withoutRefundWords(words), [$0.merchantName]).isSameShop }
            // With several to choose from, which one came back is anyone's guess.
            guard purchases.count == 1 else { continue }
            try EntryLink(kind: .refundOf, from: refund.id, to: purchases[0].id, state: .accepted, createdAt: now).insert(db)
            if refund.categoryID == nil, let category = purchases[0].categoryID {
                refund.categoryID = category
                refund.categorySource = .rule
                refund.updatedAt = now
                try refund.update(db)
            }
        }
    }

    private static let refundWords = Pattern("\\b(refund|reversal|reversed|credit|of|from|for)\\b")
    private static func withoutRefundWords(_ name: String) -> String { refundWords.replacing(in: name, with: " ") }

    static func possibleTransfers(_ db: Database) throws -> [ReviewItem] {
        try EntryLink
            .filter(Column("kind") == EntryLink.Kind.possibleTransfer.rawValue && Column("state") == EntryLink.State.open.rawValue)
            .fetchAll(db)
            .compactMap { link in
                guard let bank = try rows(db, ids: [link.fromEntryID]).first, bank.entry.kind == .unresolved, try !evidence(db, for: bank.id).contains(where: \.needsCheck),
                      let card = try rows(db, ids: [link.toEntryID]).first else { return nil }
                return .possibleTransfer(.init(link: link, bank: bank, card: card))
            }
    }

    /// The user says whether a bank debit paid the card.
    public func answerTransfer(_ linkID: EntryLink.ID, paidCard: Bool, now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { db in
            guard let link = try EntryLink.fetchOne(db, key: linkID) else { throw LedgerError.entryNotFound }
            return UndoScope(entryIDs: [link.fromEntryID, link.toEntryID])
        }) { db in
            guard var link = try EntryLink.fetchOne(db, key: linkID), link.kind == .possibleTransfer,
                  var bank = try LedgerEntry.fetchOne(db, key: link.fromEntryID) else { throw LedgerError.entryNotFound }
            guard paidCard else {
                link.state = .dismissed
                try link.update(db)
                return
            }
            link.kind = .transferCounterpart
            link.state = .accepted
            try link.update(db)
            bank.kind = .cardRepayment
            bank.categoryID = nil
            bank.categorySource = nil
            bank.updatedAt = now
            try bank.update(db)
            try EntryOverride(entryID: bank.id, field: .kind, createdAt: now).insert(db)
        }
    }
}
