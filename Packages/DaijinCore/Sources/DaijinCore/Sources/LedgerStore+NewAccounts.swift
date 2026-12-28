import Foundation
import GRDB

/// Which of the user's accounts a bank's name for one stands for.
public struct AccountFiling: Hashable, Sendable {
    public var hint: AccountHint
    public var source: PaymentObservation.Source
    public var sourceScope: String
    public var accountID: Account.ID

    public init(hint: AccountHint, source: PaymentObservation.Source, sourceScope: String, accountID: Account.ID) {
        self.hint = hint
        self.source = source
        self.sourceScope = sourceScope
        self.accountID = accountID
    }
}

/// What a bank calls an account the user took back after Daijin had made it.
struct RefusedAccount: Hashable, Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "refusedAccount"

    var issuer: Account.Issuer
    var instrument: AccountHint.Instrument
    var digits: String

    init(_ hint: AccountHint) {
        issuer = hint.issuer
        instrument = hint.instrument
        digits = hint.digits
    }

    var hint: AccountHint { AccountHint(issuer: issuer, instrument: instrument, digits: digits) }

    static func naming(_ hint: AccountHint) -> QueryInterfaceRequest<RefusedAccount> {
        filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == hint.instrument.rawValue && Column("digits") == hint.digits)
    }
}

/// The accounts one change made by itself, and what had waited for them.
struct AccountMaking: Sendable {
    /// As they were made. One the user has changed since is theirs.
    var accounts: [Account]
    var hints: Set<AccountHint>
    /// The payments that waited, and what was noted of each.
    var held: [HeldObservation]
    var items: [SourceItem]
    /// What still waited afterwards, such as one from another mailbox.
    var left: [HeldObservation]

    static func waiting(for hints: Set<AccountHint>, _ db: Database) throws -> [HeldObservation] {
        try HeldObservation.order(Column("source"), Column("sourceScope"), Column("sourceItemID")).fetchAll(db).filter { hints.contains($0.hint) }
    }

    static func item(of held: HeldObservation, _ db: Database) throws -> SourceItem? {
        try SourceItem.fetchOne(db, key: [
            "source": held.source.rawValue, "sourceScope": held.sourceScope, "sourceItemID": held.sourceItemID,
        ])
    }

    func isAsItWasLeft(_ db: Database) throws -> Bool {
        try accounts.allSatisfy { try Account.fetchOne(db, key: $0.id) == $0 } && Self.waiting(for: hints, db) == left
    }

    /// Everything waits again, the accounts are gone, and the user is asked from now on.
    func takeBack(_ db: Database) throws {
        for payment in held {
            try payment.save(db)
            try CardSnapshot
                .filter(Column("source") == payment.source.rawValue && Column("sourceScope") == payment.sourceScope)
                .filter(Column("sourceItemID") == payment.sourceItemID)
                .deleteAll(db)
        }
        for item in items { try item.save(db) }
        // Refused by the ledger if anything has come to stand on one meanwhile.
        for account in accounts { try Account.deleteOne(db, key: account.id) }
        for hint in hints { try RefusedAccount(hint).save(db) }
    }
}

/// All payments and what hangs on them, for a change that only shows afterwards
/// which ones it reached.
struct LedgerContents {
    var entries: [LedgerEntry]
    var observations: [PaymentObservation]
    var links: [EntryLink]
    var overrides: [EntryOverride]
    var notVisits: [NotVisit]
    var statementRows: [StatementRowRecord]
    var visits: [VisitLink]

    init(_ db: Database) throws {
        entries = try LedgerEntry.fetchAll(db)
        observations = try PaymentObservation.fetchAll(db)
        links = try EntryLink.fetchAll(db)
        overrides = try EntryOverride.fetchAll(db)
        notVisits = try NotVisit.fetchAll(db)
        statementRows = try StatementRowRecord.filter(Column("suggestedEntryID") != nil).fetchAll(db)
        visits = try VisitLink.fetchAll(db)
    }

    /// The payments that aren't the same in both.
    func difference(from other: LedgerContents) -> Set<LedgerEntry.ID> {
        func changed<Value: Hashable>(_ part: (LedgerContents) -> [Value]) -> Set<Value> {
            Set(part(self)).symmetricDifference(part(other))
        }
        var ids = Set(changed(\.entries).map(\.id))
        ids.formUnion(changed(\.observations).map(\.entryID))
        ids.formUnion(changed(\.links).flatMap { [$0.fromEntryID, $0.toEntryID] })
        ids.formUnion(changed(\.overrides).map(\.entryID))
        ids.formUnion(changed(\.notVisits).map(\.entryID))
        ids.formUnion(changed(\.statementRows).compactMap(\.suggestedEntryID))
        ids.formUnion(changed(\.visits).map(\.entryID))
        return ids
    }
}

extension LedgerStore {
    /// Adds accounts a bank named for the first time and files what waited for
    /// them, all or nothing. Undone, the payments wait as before, and the same
    /// name is a question from then on.
    public func makeAccounts(_ accounts: [Account], filing filings: [AccountFiling], now: Date = .now) async throws -> LedgerUndo {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        let accounts = try accounts.map(Self.checked)
        return try await writer.write { db in
            let hints = Set(filings.map(\.hint)), held = try AccountMaking.waiting(for: hints, db)
            let items = try held.compactMap { try AccountMaking.item(of: $0, db) }
            let old = try LedgerContents(db), oldCards = try CardCapture(db)

            for account in accounts { try account.insert(db) }
            try Self.assignBills(db)
            for filing in filings {
                try Self.bind(filing.hint, in: filing.sourceScope, of: filing.source, to: filing.accountID, now: now, db)
            }

            let ids = try LedgerContents(db).difference(from: old), scope = UndoScope(entryIDs: ids, includesCards: true)
            return LedgerUndo(
                scope: scope,
                before: try LedgerCapture(old, of: ids, cards: oldCards, db), after: try LedgerCapture(db, scope: scope),
                visitsBefore: old.visits.filter { ids.contains($0.entryID) }, visitsAfter: try VisitLink.touching(ids, db),
                making: AccountMaking(
                    // Read back: a date loses its last digits in the file.
                    accounts: try accounts.compactMap { try Account.fetchOne(db, key: $0.id) }, hints: hints,
                    held: held, items: items, left: try AccountMaking.waiting(for: hints, db)
                )
            )
        }
    }
}
