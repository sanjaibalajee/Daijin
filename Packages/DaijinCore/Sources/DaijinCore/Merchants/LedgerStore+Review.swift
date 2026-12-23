import Foundation
import GRDB

extension LedgerStore {
    // MARK: - Queue

    /// Everything that needs a decision. Payments without an amount come first,
    /// because no total includes them, then most rupees at stake.
    ///
    /// Pass `now` to be asked about taps no bank has confirmed for a while.
    public func reviewItems(now: Date? = nil) async throws -> [ReviewItem] {
        try await writer.read { db in
            var items: [ReviewItem] = []
            // An alert that may be misread is one question, not three. What it was
            // for can wait until the user agrees it was read correctly.
            let counted: SQL = """
                e.lifecycle IN ('provisional', 'confirmed', 'posted')
                AND NOT EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.needsCheck)
                """
            items += try Self.alertGroups(db)
            items += try Self.rows(db, where: Self.isDeclinedAfterConfirming).map(ReviewItem.declined)
            items += try Self.heldGroups(db)
            items += try PaymentDraft.fetchAll(db).map(ReviewItem.draft)
            if let now, let taps = try Self.unmatchedTaps(db, now: now) { items.append(taps) }

            items += try Self.rows(db, where: """
                e.kind = 'unresolved' AND \(counted) AND NOT EXISTS (
                    SELECT 1 FROM entryLink l WHERE l.kind = 'possibleTransfer' AND l.state = 'open' AND l.fromEntryID = e.id
                )
                """).map(ReviewItem.unidentifiedPayment)

            let uncategorized = try Self.rows(
                db,
                where: "e.categoryID IS NULL AND e.kind IN ('purchase', 'fee', 'refund') AND \(counted)"
            )
            let groups = Dictionary(grouping: uncategorized) { row in
                // Unnamed purchases have nothing in common, so each stands alone.
                // Amounts in different currencies cannot be added up either.
                row.entry.merchantKey.isEmpty ? row.id.rawValue : "\(row.entry.merchantKey)|\(row.entry.currencyCode)"
            }
            items += try groups.values.map { rows in
                let rows = rows.sorted {
                    ($1.entry.amount.magnitude.minorUnits, $0.id.rawValue)
                        < ($0.entry.amount.magnitude.minorUnits, $1.id.rawValue)
                }
                let merchant = MerchantIdentity(name: rows[0].entry.merchantName)
                return .unknownMerchant(.init(
                    merchantKey: rows[0].entry.merchantKey,
                    name: rows[0].entry.merchantName,
                    rows: rows,
                    suggestedCategoryID: merchant.suggestedCategoryID,
                    canBeRemembered: merchant.canBeRemembered && !rows[0].entry.merchantKey.isEmpty,
                    atStake: try Money.sum(rows.map(\.entry.amount.magnitude), currencyCode: rows[0].entry.currencyCode)
                ))
            }

            items += try Self.statementQuestions(db)
            items += try Self.possibleTransfers(db)
            let openPairs = try EntryLink.fetchAll(db, sql: "SELECT l.* FROM entryLink l WHERE \(Self.isOpenDuplicate)")
            items += try openPairs.compactMap { link in
                guard
                    let first = try Self.rows(db, ids: [link.fromEntryID]).first,
                    let second = try Self.rows(db, ids: [link.toEntryID]).first
                else { return nil }
                // A statement says least about a purchase, so it joins the other.
                let firstIsPosted = first.sources == [.statement], secondIsPosted = second.sources == [.statement]
                let keepsSecond = firstIsPosted != secondIsPosted
                    ? firstIsPosted
                    : second.entry.lifecycle.certainty > first.entry.lifecycle.certainty
                return .possibleDuplicate(.init(link: link, kept: keepsSecond ? second : first, other: keepsSecond ? first : second))
            }

            return items.sorted {
                ($1.isMissingAmount ? 1 : 0, $1.atStake.minorUnits, $0.id) < ($0.isMissingAmount ? 1 : 0, $0.atStake.minorUnits, $1.id)
            }
        }
    }

    /// Two entries that may be one payment, for a link `l`. Two rows of a statement
    /// are two payments, whatever they look like.
    static let isOpenDuplicate = """
        (l.kind = 'possibleDuplicate' AND l.state = 'open' AND NOT (
            EXISTS (SELECT 1 FROM observation f WHERE f.entryID = l.fromEntryID AND f.source = 'statement')
            AND EXISTS (SELECT 1 FROM observation t WHERE t.entryID = l.toEntryID AND t.source = 'statement')
        ))
        """

    /// Banks report a card payment within minutes and post it within days.
    static let tapPatience: TimeInterval = 3 * 86_400

    /// Taps nothing else has backed up. Without email alerts or statements this
    /// is where the user confirms them.
    private static func unmatchedTaps(_ db: Database, now: Date) throws -> ReviewItem? {
        let rows = try rows(db, where: """
            e.lifecycle = 'provisional' AND e.currencyCode = 'INR' AND e.occurredAt < \(now - tapPatience)
            AND EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id)
            AND NOT EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND (o.source <> 'wallet' OR o.needsCheck))
            AND NOT EXISTS (
                SELECT 1 FROM entryLink l
                WHERE \(sql: isOpenDuplicate) AND e.id IN (l.fromEntryID, l.toEntryID)
            )
            """)
        guard !rows.isEmpty else { return nil }
        return .unmatchedTaps(.init(rows: rows, atStake: try Money.sum(rows.map(\.entry.amount.magnitude))))
    }

    /// Confirmed by nobody but the user, with a decline that disagrees.
    private static let isDeclinedAfterConfirming: SQL = """
        (EXISTS (SELECT 1 FROM entryOverride v WHERE v.entryID = e.id AND v.field = 'lifecycle')
        AND EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.needsCheck AND o.status = 'failed')
        AND NOT EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.status IN ('confirmed', 'posted')))
        """

    private static func alertGroups(_ db: Database) throws -> [ReviewItem] {
        let versions = Dictionary(
            try Row.fetchAll(db, sql: "SELECT entryID, parserVersion FROM observation WHERE needsCheck")
                .map { ($0["entryID"] as LedgerEntry.ID, $0["parserVersion"] as String) },
            uniquingKeysWith: min
        )
        // An entry that may be a duplicate gets that question first.
        let rows = try rows(db, where: """
            EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.needsCheck)
            AND NOT \(isDeclinedAfterConfirming)
            AND NOT EXISTS (
                SELECT 1 FROM entryLink l
                WHERE \(sql: isOpenDuplicate) AND e.id IN (l.fromEntryID, l.toEntryID)
            )
            """)
        return try Dictionary(grouping: rows) { [versions[$0.id] ?? "", $0.entry.currencyCode] }.map { key, rows in
            .alertsToCheck(.init(
                parserVersion: key[0],
                rows: rows,
                atStake: try Money.sum(rows.map(\.entry.amount.magnitude), currencyCode: key[1])
            ))
        }
    }

    private static func heldGroups(_ db: Database) throws -> [ReviewItem] {
        struct Key: Hashable {
            var hint: AccountHint
            var source: PaymentObservation.Source
            var scope: String
        }
        let held = Dictionary(grouping: try HeldObservation.fetchAll(db)) {
            Key(hint: $0.hint, source: $0.source, scope: $0.sourceScope)
        }
        return try held.map { key, group in
            let payments = group.map(\.candidate).sorted {
                ($1.eventAt, $0.sourceItemID) < ($0.eventAt, $1.sourceItemID)
            }
            let rupees = payments.map(\.amount.magnitude).filter { $0.currencyCode == "INR" }
            return .unknownAccount(.init(
                hint: key.hint, source: key.source, sourceScope: key.scope, payments: payments,
                atStake: rupees.isEmpty ? payments[0].amount.magnitude : try Money.sum(rupees)
            ))
        }
    }

    // MARK: - Categories and merchant memory

    /// Lists what remembering this merchant would change, without changing it.
    public func previewRemembering(
        _ categoryID: SpendingCategory.ID,
        from entryID: LedgerEntry.ID
    ) async throws -> MerchantRulePreview {
        try await writer.read { db in
            guard let entry = try LedgerEntry.fetchOne(db, key: entryID) else { throw LedgerError.entryNotFound }
            let affected = try Self.entriesAffected(db, by: categoryID, from: entry)
            let kept = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM ledgerEntry
                WHERE merchantKey = ? AND merchantKey <> '' AND id <> ?
                    AND categorySource = 'explicit' AND categoryID IS NOT ?
                """, arguments: [entry.merchantKey, entry.id, categoryID]) ?? 0
            return MerchantRulePreview(affected: try Self.rows(db, ids: affected), keptChoices: kept)
        }
    }

    /// Files an entry under a category, and optionally every other entry from
    /// the same merchant now and later. Individual choices are never overwritten.
    public func categorize(
        _ entryID: LedgerEntry.ID,
        as categoryID: SpendingCategory.ID,
        scope: CategoryScope,
        now: Date = .now
    ) async throws -> LedgerChange {
        let undo = try await mutate(scope: { db in
            guard let entry = try LedgerEntry.fetchOne(db, key: entryID) else { throw LedgerError.entryNotFound }
            switch scope {
            case .justThisOne:
                return UndoScope(entryIDs: [entryID])
            case .rememberForMerchant:
                let affected = try Self.entriesAffected(db, by: categoryID, from: entry)
                return UndoScope(entryIDs: Set(affected).union([entryID]), ruleKeys: [entry.merchantKey])
            }
        }) { db in
            try Self.applyCategory(categoryID, to: entryID, scope: scope, now: now, db)
        }
        return LedgerChange(entryID: entryID, undo: undo)
    }

    private static func applyCategory(
        _ categoryID: SpendingCategory.ID,
        to entryID: LedgerEntry.ID,
        scope: CategoryScope,
        now: Date,
        _ db: Database
    ) throws {
        guard var entry = try LedgerEntry.fetchOne(db, key: entryID) else { throw LedgerError.entryNotFound }
        guard entry.kind.isCategorizable else { throw LedgerError.unsupportedEdit }

        switch scope {
        case .justThisOne:
            entry.categoryID = categoryID
            entry.categorySource = .explicit
            entry.updatedAt = now
            try entry.update(db)
            try EntryOverride(entryID: entryID, field: .category, createdAt: now).insert(db)

        case .rememberForMerchant:
            let merchant = MerchantIdentity(name: entry.merchantName)
            guard merchant.canBeRemembered, !entry.merchantKey.isEmpty else {
                throw LedgerError.merchantCannotBeRemembered
            }
            let affected = Set(try entriesAffected(db, by: categoryID, from: entry)).union([entryID])
            try MerchantRule(
                merchantKey: entry.merchantKey,
                merchantName: entry.merchantName,
                categoryID: categoryID,
                createdAt: now
            ).save(db)
            for id in affected {
                guard var match = try LedgerEntry.fetchOne(db, key: id) else { continue }
                match.categoryID = categoryID
                match.categorySource = .rule
                match.updatedAt = now
                try match.update(db)
            }
            // The entry now follows the rule instead of an earlier one-off choice.
            try EntryOverride.deleteOne(db, key: ["entryID": entryID, "field": EntryOverride.Field.category.rawValue])
        }
    }

    private static func entriesAffected(
        _ db: Database,
        by categoryID: SpendingCategory.ID,
        from entry: LedgerEntry
    ) throws -> [LedgerEntry.ID] {
        try LedgerEntry.ID.fetchAll(db, sql: """
            SELECT id FROM ledgerEntry
            WHERE id = :entry
                OR (merchantKey = :key AND merchantKey <> ''
                    AND kind IN ('purchase', 'fee', 'refund')
                    AND lifecycle <> 'failed'
                    AND categorySource IS NOT 'explicit'
                    AND categoryID IS NOT :category)
            """, arguments: ["entry": entry.id, "key": entry.merchantKey, "category": categoryID])
    }

    /// Stops applying a rule to new entries. Past entries keep their category.
    public func forgetMerchant(_ merchantKey: String) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [], ruleKeys: [merchantKey]) }) { db in
            try MerchantRule.deleteOne(db, key: merchantKey)
        }
    }

    // MARK: - Unidentified payments

    /// Counts a payment as spending. Without a chosen category, rules and known
    /// merchants decide, and otherwise it stays in Review as an unknown merchant.
    public func markAsSpending(
        _ id: LedgerEntry.ID,
        categoryID: SpendingCategory.ID?,
        now: Date = .now
    ) async throws -> LedgerChange {
        try await reclassify(id, as: .purchase, now: now) { db, entry in
            let automatic = try CategoryResolver.decide(db, for: MerchantIdentity(name: entry.merchantName))
            entry.categoryID = categoryID ?? automatic.categoryID
            entry.categorySource = categoryID == nil ? automatic.source : .explicit
        }
    }

    /// Takes a payment out of spending because it stayed with the user.
    public func markAsOwnTransfer(_ id: LedgerEntry.ID, now: Date = .now) async throws -> LedgerChange {
        try await reclassify(id, as: .ownTransfer, now: now) { _, entry in
            entry.categoryID = nil
            entry.categorySource = nil
        }
    }

    /// Money that reached a card or left a bank to pay one. Says nothing was spent.
    public func markAsCardBill(_ id: LedgerEntry.ID, now: Date = .now) async throws -> LedgerChange {
        try await reclassify(id, as: .cardRepayment, now: now) { _, entry in
            entry.categoryID = nil
            entry.categorySource = nil
        }
    }

    /// Takes back "card bill" for money a shop returned.
    public func markAsRefund(_ id: LedgerEntry.ID, now: Date = .now) async throws -> LedgerChange {
        try await reclassify(id, as: .refund, now: now) { db, entry in
            let automatic = try CategoryResolver.decide(db, for: MerchantIdentity(name: entry.merchantName))
            entry.categoryID = automatic.categoryID
            entry.categorySource = automatic.source
        }
    }

    private func reclassify(
        _ id: LedgerEntry.ID,
        as kind: LedgerEntry.Kind,
        now: Date,
        setCategory: @escaping @Sendable (Database, inout LedgerEntry) throws -> Void
    ) async throws -> LedgerChange {
        let undo = try await mutate(scope: { _ in UndoScope(entryIDs: [id]) }) { db in
            guard var entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
            // A pair Daijin joined can be wrong. One the user entered is theirs.
            let isEntered = try Self.withCounterparts(db, id).count > 1 && Self.evidence(db, for: id).contains { $0.source == .manual }
            guard !isEntered, entry.kind != kind, let account = try Account.fetchOne(db, key: entry.accountID),
                  EntryRow.canBecome(kind, entry, on: account) else { throw LedgerError.unsupportedEdit }
            entry.kind = kind
            try setCategory(db, &entry)
            entry.updatedAt = now
            try entry.update(db)
            try EntryOverride(entryID: id, field: .kind, createdAt: now).insert(db)
            if entry.categorySource == .explicit {
                try EntryOverride(entryID: id, field: .category, createdAt: now).insert(db)
            }
            try EntryLink.filter(Column("kind") == EntryLink.Kind.transferCounterpart.rawValue)
                .filter(Column("fromEntryID") == id || Column("toEntryID") == id).deleteAll(db)
            try Self.linkMovements(now: now, db)
        }
        return LedgerChange(entryID: id, undo: undo)
    }

    // MARK: - Possible duplicates

    /// Folds the weaker entry into the stronger one, keeping all evidence.
    public func mergeDuplicate(_ linkID: EntryLink.ID, now: Date = .now) async throws -> LedgerChange {
        let pair = try await duplicateEntries(linkID)
        let undo = try await mutate(scope: { _ in UndoScope(entryIDs: [pair.kept, pair.other]) }) { db in
            guard
                var kept = try LedgerEntry.fetchOne(db, key: pair.kept),
                let other = try LedgerEntry.fetchOne(db, key: pair.other)
            else { throw LedgerError.entryNotFound }
            // Never drop money: the amounts and accounts have to agree.
            guard kept.accountID == other.accountID, (kept.amountMinor < 0) == (other.amountMinor < 0) else {
                throw LedgerError.unsupportedEdit
            }
            // Only a statement can say a hold settled at another amount, or what a
            // foreign price came to. Its amount counts, and the first one stays
            // with its evidence.
            if kept.amount != other.amount {
                let keptIsPosted = try Self.isOnStatement(db, kept.id), otherIsPosted = try Self.isOnStatement(db, other.id)
                guard keptIsPosted != otherIsPosted else { throw LedgerError.unsupportedEdit }
                // Counting only a part of what was charged stays the user's choice.
                let isOwnShare = try Self.overrides(db, for: kept.id).contains(.amount)
                    && Self.evidence(db, for: kept.id).contains { $0.amount == other.amount }
                if otherIsPosted, !isOwnShare {
                    Self.settle(&kept, at: other.amount)
                    try EntryOverride.deleteOne(db, key: ["entryID": kept.id, "field": EntryOverride.Field.amount.rawValue])
                }
            }
            let edits = try Self.overrides(db, for: other.id).subtracting(Self.overrides(db, for: kept.id))
            if kept.kind == .unresolved || edits.contains(.kind) { kept.kind = other.kind }
            if edits.contains(.merchant) {
                kept.merchantName = other.merchantName
                kept.merchantKey = other.merchantKey
            }

            try db.execute(
                sql: "UPDATE observation SET entryID = ?, matchReason = ? WHERE entryID = ?",
                arguments: [kept.id, "You confirmed this is the same purchase", other.id]
            )
            // Two reports agree and so does the user, so neither needs a check.
            try Self.clearChecks(db, entryIDs: [kept.id])
            let evidence = try Self.evidence(db, for: kept.id)
            if let strongest = evidence.map(\.status).max(by: { $0.certainty < $1.certainty }),
               strongest.certainty > kept.lifecycle.certainty {
                kept.lifecycle = strongest
                if strongest == .posted { kept.postedAt = evidence.first { $0.status == .posted }?.eventAt }
            }
            // Keep links such as a refund that pointed at the removed entry.
            try db.execute(sql: """
                UPDATE OR IGNORE entryLink SET fromEntryID = :kept
                WHERE fromEntryID = :other AND toEntryID <> :kept
                """, arguments: ["kept": kept.id, "other": other.id])
            try db.execute(sql: """
                UPDATE OR IGNORE entryLink SET toEntryID = :kept
                WHERE toEntryID = :other AND fromEntryID <> :kept
                """, arguments: ["kept": kept.id, "other": other.id])

            if kept.categoryID == nil || (other.categorySource == .explicit && kept.categorySource != .explicit) {
                kept.categoryID = other.categoryID ?? kept.categoryID
                kept.categorySource = other.categoryID == nil ? kept.categorySource : other.categorySource
                if kept.categorySource == .explicit {
                    try EntryOverride(entryID: kept.id, field: .category, createdAt: now).insert(db)
                }
            }
            if !kept.kind.isCategorizable {
                kept.categoryID = nil
                kept.categorySource = nil
            }
            if other.paymentMethod == .applePay { kept.paymentMethod = .applePay }
            if kept.note.isEmpty { kept.note = other.note }
            // The day on a statement is no better than the time already known.
            if edits.contains(.date) {
                kept.occurredAt = other.occurredAt
            } else if try !Self.isOnStatement(db, kept.id) {
                kept.occurredAt = min(kept.occurredAt, other.occurredAt)
            }
            // The user's own changes to the other record stay theirs.
            for field in edits.intersection([.kind, .merchant, .date, .lifecycle]) {
                try EntryOverride(entryID: kept.id, field: field, createdAt: now).insert(db)
            }
            kept.updatedAt = now
            try kept.update(db)
            try LedgerEntry.deleteOne(db, key: other.id)
        }
        return LedgerChange(entryID: pair.kept, undo: undo)
    }

    /// Remembers that two similar entries are separate purchases.
    public func keepBoth(_ linkID: EntryLink.ID) async throws -> LedgerChange {
        let pair = try await duplicateEntries(linkID)
        let undo = try await mutate(scope: { _ in UndoScope(entryIDs: [pair.kept, pair.other]) }) { db in
            try db.execute(
                sql: "UPDATE entryLink SET state = ? WHERE id = ?",
                arguments: [EntryLink.State.dismissed.rawValue, linkID]
            )
        }
        return LedgerChange(entryID: pair.kept, undo: undo)
    }

    private func duplicateEntries(_ linkID: EntryLink.ID) async throws -> (kept: LedgerEntry.ID, other: LedgerEntry.ID) {
        for case .possibleDuplicate(let pair) in try await reviewItems() where pair.link.id == linkID {
            return (pair.kept.id, pair.other.id)
        }
        throw LedgerError.entryNotFound
    }
}
