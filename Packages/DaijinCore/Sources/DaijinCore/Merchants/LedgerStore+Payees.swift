import Foundation
import GRDB

/// Names a payee so that the same person or UPI ID is known again.
enum PayeeKey {
    /// A UPI ID stays whole. As a shop's name it would lose a long number, and
    /// everyone at the same bank would be one payee.
    static func make(from name: String) -> String? {
        if MerchantText.isUPIID(name) { return "upi:" + name.lowercased() }
        let merchant = MerchantIdentity(name: name)
        return merchant.canBeRemembered ? merchant.key : nil
    }

    static func isUPIID(_ key: String) -> Bool { key.hasPrefix("upi:") }
}

extension LedgerStore {
    // MARK: - Asking about a payee

    public func payeeRules() async throws -> [PayeeRule] {
        try await writer.read { db in
            try PayeeRule.order(Column("payeeName").collating(.localizedCaseInsensitiveCompare), Column("payeeKey")).fetchAll(db)
        }
    }

    /// Whom a payment went to, or `nil` when nothing names them well enough to
    /// remember.
    public func payee(of id: LedgerEntry.ID) async throws -> Payee? {
        try await writer.read { db in
            guard let entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
            guard let key = try Self.payeeKey(of: entry, db) else { return nil }
            let others = try Self.payments(toPayee: key, db).filter { $0.id != id }
            let waiting = others.filter { $0.kind == .unresolved }.map(\.id)
            return Payee(
                key: key, name: entry.merchantName, otherPayments: others.count, waiting: try Self.rows(db, ids: waiting),
                rule: try PayeeRule.fetchOne(db, key: key)
            )
        }
    }

    /// Answers what payments are, and gives every payment to the same payees the
    /// same answer from now on, those still waiting included. Nothing changes
    /// unless all of `ids` can. Undo takes back the answers and the rules.
    public func alwaysSettle(_ ids: [LedgerEntry.ID], as answer: PayeeAnswer, now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { db in
            let payees = try Self.payeesToRemember(ids, db)
            let entries = try Self.paymentsSettled(by: ids, to: payees.keys.sorted(), as: answer, db)
            return UndoScope(
                entryIDs: try entries.reduce(into: []) { $0.formUnion(try Self.reclassified(with: $1, db)) },
                payeeKeys: Set(payees.keys)
            )
        }) { db in
            let payees = try Self.payeesToRemember(ids, db)
            let entries = try Self.paymentsSettled(by: ids, to: payees.keys.sorted(), as: answer, db)
            for (key, name) in payees {
                try PayeeRule(payeeKey: key, payeeName: name, answer: answer, createdAt: now).save(db)
            }
            for id in entries {
                try Self.reclassify(id, as: answer.kind, now: now, db) { _, entry in
                    entry.categoryID = answer.categoryID
                    entry.categorySource = answer.categoryID == nil ? nil : .rule
                }
            }
        }
    }

    /// Stops applying a rule to new payments. Settled ones stay as they are.
    public func forgetPayee(_ payeeKey: String) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [], payeeKeys: [payeeKey]) }) { db in
            try PayeeRule.deleteOne(db, key: payeeKey)
        }
    }

    // MARK: - Applying a rule

    /// Settles a payment nobody has answered for as the user said its payee
    /// always is.
    static func applyPayeeRule(to id: LedgerEntry.ID, now: Date, _ db: Database) throws {
        guard var entry = try LedgerEntry.fetchOne(db, key: id), entry.kind == .unresolved, entry.amountMinor < 0,
              try !overrides(db, for: id).contains(.kind), let key = try payeeKey(of: entry, db),
              let rule = try PayeeRule.fetchOne(db, key: key), let account = try Account.fetchOne(db, key: entry.accountID),
              EntryRow.canBecome(rule.answer.kind, entry, on: account) else { return }
        entry.kind = rule.answer.kind
        entry.categoryID = rule.categoryID
        // A category the user has taught for the same name since then counts.
        if rule.categoryID != nil, let shop = try MerchantRule.fetchOne(db, key: key), shop.createdAt > rule.createdAt {
            entry.categoryID = shop.categoryID
        }
        entry.categorySource = entry.categoryID == nil ? nil : .rule
        entry.updatedAt = now
        try entry.update(db)
    }

    // MARK: - Shared pieces

    /// What a payment's payee is known by: the UPI ID where a report has one,
    /// otherwise the name as it was reported. A name the user gave comes last,
    /// because no later report will print it.
    private static func payeeKey(of entry: LedgerEntry, _ db: Database) throws -> String? {
        let reports = try evidence(db, for: entry.id).filter { $0.source != .manual }.sorted { $0.detailRank < $1.detailRank }
        // A name Daijin made up, such as "Card purchase", has no key.
        let own = entry.merchantKey.isEmpty ? [] : [entry.merchantName]
        let keys = (reports.map(\.merchantText) + own).compactMap(PayeeKey.make(from:))
        return keys.first(where: PayeeKey.isUPIID) ?? keys.first
    }

    /// Money that left for a payee, newest first.
    private static func payments(toPayee key: String, _ db: Database) throws -> [LedgerEntry] {
        let named: SQL = if PayeeKey.isUPIID(key) {
            """
            LOWER(e.merchantName) = \(String(key.dropFirst(4)))
            OR EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND LOWER(o.merchantText) = \(String(key.dropFirst(4))))
            """
        } else {
            "e.merchantKey = \(key)"
        }
        return try SQLRequest<LedgerEntry>(literal: """
            SELECT e.* FROM ledgerEntry e
            WHERE e.amountMinor < 0 AND e.lifecycle NOT IN ('failed', 'scheduled') AND (\(named))
            ORDER BY e.occurredAt DESC, e.id
            """).fetchAll(db)
    }

    /// The keys to remember, each with the name to show for it.
    private static func payeesToRemember(_ ids: [LedgerEntry.ID], _ db: Database) throws -> [String: String] {
        try ids.reduce(into: [:]) { payees, id in
            guard let entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
            guard let key = try payeeKey(of: entry, db) else { throw LedgerError.merchantCannotBeRemembered }
            payees[key] = entry.merchantName
        }
    }

    /// The payments asked about, and the others to the same payees that wait for
    /// the same answer and can take it.
    private static func paymentsSettled(
        by ids: [LedgerEntry.ID], to payees: [String], as answer: PayeeAnswer, _ db: Database
    ) throws -> [LedgerEntry.ID] {
        var all = ids
        for payee in payees {
            for payment in try payments(toPayee: payee, db) where payment.kind == .unresolved && !all.contains(payment.id) {
                guard let account = try Account.fetchOne(db, key: payment.accountID), EntryRow.canBecome(answer.kind, payment, on: account),
                      try payeeKey(of: payment, db) == payee else { continue }
                all.append(payment.id)
            }
        }
        return all
    }
}

extension PayeeAnswer {
    var kind: LedgerEntry.Kind {
        switch self {
        case .spending: .purchase
        case .ownTransfer: .ownTransfer
        }
    }

    var categoryID: SpendingCategory.ID? {
        if case .spending(let category) = self { category } else { nil }
    }
}
