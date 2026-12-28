import Foundation
import GRDB

extension LedgerStore {
    /// Adds the account, or replaces the one with the same identifier.
    public func saveAccount(_ account: Account) async throws {
        let saved = try Self.checked(account)
        try await writer.write { db in
            if let existing = try Account.fetchOne(db, key: saved.id), existing.kind != saved.kind {
                // Repayments and card totals depend on the kind of a used account.
                guard try !Self.hasEntries(db, accountID: saved.id) else { throw LedgerError.unsupportedEdit }
            }
            try saved.save(db)
            // Its digits may be the ones a bill was waiting for.
            if saved.kind == .creditCard { try Self.assignBills(db) }
        }
    }

    static func checked(_ account: Account) throws -> Account {
        var account = account
        account.name = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.name.isEmpty else { throw LedgerError.accountNameMissing }
        if let lastFour = account.lastFour, !Account.isValidLastFour(lastFour) {
            throw LedgerError.invalidLastFour
        }
        // Beyond this a card's balance could overflow and block the whole ledger.
        guard Money.inr(paise: account.openingBalanceMinor).magnitude.minorUnits <= EntryDraft.largestAmount.minorUnits else {
            throw LedgerError.amountTooLarge
        }
        return account
    }

    /// Only an unused account can be deleted. Archive one that has history.
    public func deleteAccount(_ id: Account.ID) async throws {
        try await writer.write { db in
            guard try !Self.hasEntries(db, accountID: id) else { throw LedgerError.accountInUse }
            let hasSource = try Bool.fetchOne(db, sql: """
                SELECT EXISTS (SELECT 1 FROM sourceConnection WHERE accountID = ?)
                    OR EXISTS (SELECT 1 FROM paymentDraft WHERE accountID = ?)
                """, arguments: [id, id]) ?? false
            guard !hasSource else { throw LedgerError.accountHasSource }
            guard try StatementImport.filter(Column("accountID") == id).isEmpty(db) else { throw LedgerError.accountHasStatements }
            guard try Account.deleteOne(db, key: id) else { throw LedgerError.accountNotFound }
            try Self.dropUnusedLimits(db)
        }
    }

    public func accountHasEntries(_ id: Account.ID) async throws -> Bool {
        try await writer.read { db in try Self.hasEntries(db, accountID: id) }
    }

    private static func hasEntries(_ db: Database, accountID: Account.ID) throws -> Bool {
        try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS (SELECT 1 FROM ledgerEntry WHERE accountID = ?)",
            arguments: [accountID]
        ) ?? false
    }
}
