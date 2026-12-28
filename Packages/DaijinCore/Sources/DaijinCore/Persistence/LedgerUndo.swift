import Foundation
import GRDB

/// Everything needed to reverse one ledger change exactly.
///
/// Kept in memory only: a deleted entry should not live on inside a history table.
public struct LedgerUndo: Sendable {
    let scope: UndoScope
    let before: LedgerCapture
    let after: LedgerCapture
    /// The visits these entries stood behind, kept apart from the captures: the
    /// journal may link a visit at any moment, and that must not refuse an undo.
    let visitsBefore: [VisitLink]
    let visitsAfter: [VisitLink]
    /// The accounts the change made, and what had waited for them.
    var making: AccountMaking?
}

/// The entries and merchant rules one change is allowed to touch.
struct UndoScope: Sendable {
    var entryIDs: Set<LedgerEntry.ID>
    var ruleKeys: Set<String> = []
    var payeeKeys: Set<String> = []
    /// Shops said to be no visits.
    var shopKeys: Set<String> = []
    /// The statement row an answer was about.
    var question: StatementQuestion?
    /// The change is about limits and bills.
    var includesCards = false
}

/// The stored rows for an `UndoScope` at one moment.
struct LedgerCapture: Equatable, Sendable {
    var entries: [LedgerEntry]
    var observations: [PaymentObservation]
    var links: [EntryLink]
    var overrides: [EntryOverride]
    var rules: [MerchantRule]
    var payeeRules: [PayeeRule]
    var notVisits: [NotVisit]
    var shopsWithoutVisits: [ShopWithoutVisits]
    /// Rows waiting for an answer about these entries.
    var statementRows: [StatementRowRecord]
    /// The evidence its source still remembers. Removing a source forgets it.
    var knownItems: Set<PaymentObservation.ID>
    /// The statements this came from that are still there. The sample has none.
    var statements: Set<String>
    var cards: CardCapture?

    init(_ db: Database, scope: UndoScope) throws {
        let ids = scope.entryIDs.sorted { $0.rawValue < $1.rawValue }
        entries = try LedgerEntry.filter(ids.contains(Column("id"))).order(Column("id")).fetchAll(db)
        observations = try PaymentObservation.filter(ids.contains(Column("entryID"))).order(Column("id")).fetchAll(db)
        links = try EntryLink
            .filter(ids.contains(Column("fromEntryID")) || ids.contains(Column("toEntryID")))
            .order(Column("id"))
            .fetchAll(db)
        overrides = try EntryOverride
            .filter(ids.contains(Column("entryID")))
            .order(Column("entryID"), Column("field"))
            .fetchAll(db)
        rules = try MerchantRule
            .filter(scope.ruleKeys.sorted().contains(Column("merchantKey")))
            .order(Column("merchantKey"))
            .fetchAll(db)
        payeeRules = try PayeeRule
            .filter(scope.payeeKeys.sorted().contains(Column("payeeKey"))).order(Column("payeeKey")).fetchAll(db)
        notVisits = try NotVisit.filter(ids.contains(Column("entryID"))).order(Column("entryID")).fetchAll(db)
        shopsWithoutVisits = try ShopWithoutVisits
            .filter(scope.shopKeys.sorted().contains(Column("merchantKey"))).order(Column("merchantKey")).fetchAll(db)
        statementRows = try StatementRowRecord
            .filter(ids.contains(Column("suggestedEntryID"))
                || Column("importID") == scope.question?.importID && Column("ordinal") == scope.question?.ordinal)
            .order(Column("importID"), Column("ordinal"))
            .fetchAll(db)
        knownItems = try Self.knownItems(observations, db)
        statements = try Self.statements(of: observations, db)
        cards = scope.includesCards ? try CardCapture(db) : nil
    }

    static func knownItems(_ observations: [PaymentObservation], _ db: Database) throws -> Set<PaymentObservation.ID> {
        Set(try observations.filter {
            try SourceItem.exists(db, key: ["source": $0.source.rawValue, "sourceScope": $0.sourceScope, "sourceItemID": $0.sourceItemID])
        }.map(\.id))
    }

    static func statements(of observations: [PaymentObservation], _ db: Database) throws -> Set<String> {
        try Set(observations.filter { $0.source == .statement }.map(\.sourceScope)).filter { try StatementImport.exists(db, key: $0) }
    }

    /// The part of `all` that is about these entries, as it was then.
    init(_ all: LedgerContents, of ids: Set<LedgerEntry.ID>, cards: CardCapture, _ db: Database) throws {
        entries = all.entries.filter { ids.contains($0.id) }
        observations = all.observations.filter { ids.contains($0.entryID) }
        links = all.links.filter { ids.contains($0.fromEntryID) || ids.contains($0.toEntryID) }
        overrides = all.overrides.filter { ids.contains($0.entryID) }
        rules = []
        payeeRules = []
        notVisits = all.notVisits.filter { ids.contains($0.entryID) }
        shopsWithoutVisits = []
        statementRows = all.statementRows.filter { $0.suggestedEntryID.map(ids.contains) ?? false }
        knownItems = try Self.knownItems(observations, db)
        statements = try Self.statements(of: observations, db)
        self.cards = cards
    }

    /// Replaces whatever the scope holds now with this capture.
    func restore(_ db: Database, scope: UndoScope) throws {
        let ids = Array(scope.entryIDs)
        try EntryLink
            .filter(ids.contains(Column("fromEntryID")) || ids.contains(Column("toEntryID")))
            .deleteAll(db)
        try PaymentObservation.filter(ids.contains(Column("entryID"))).deleteAll(db)
        try EntryOverride.filter(ids.contains(Column("entryID"))).deleteAll(db)
        try LedgerEntry.filter(ids.contains(Column("id"))).deleteAll(db)
        try MerchantRule.filter(Array(scope.ruleKeys).contains(Column("merchantKey"))).deleteAll(db)
        try PayeeRule.filter(Array(scope.payeeKeys).contains(Column("payeeKey"))).deleteAll(db)
        try ShopWithoutVisits.filter(Array(scope.shopKeys).contains(Column("merchantKey"))).deleteAll(db)

        for entry in entries { try entry.insert(db) }
        for observation in observations { try observation.insert(db) }
        for link in links { try link.insert(db) }
        for override in overrides { try override.insert(db) }
        for rule in rules { try rule.insert(db) }
        for rule in payeeRules { try rule.insert(db) }
        for payment in notVisits { try payment.insert(db) }
        for shop in shopsWithoutVisits { try shop.insert(db) }
        for row in statementRows { try row.update(db) }
        try cards?.restore(db)
    }
}

extension LedgerStore {
    /// Reverses `undo` if nothing it touched has changed since, or throws
    /// `LedgerError.changedSinceUndo` and leaves the ledger alone.
    public func undo(_ undo: LedgerUndo) async throws {
        try await writer.write { db in
            guard try LedgerCapture(db, scope: undo.scope) == undo.after else {
                throw LedgerError.changedSinceUndo
            }
            if let making = undo.making {
                guard try making.isAsItWasLeft(db) else { throw LedgerError.changedSinceUndo }
            }
            // The statement it came from was undone meanwhile.
            guard try undo.before.statements.isSubset(of: LedgerCapture.statements(of: undo.before.observations, db)) else {
                throw LedgerError.changedSinceUndo
            }
            // Or its source was turned off, and what it added removed for good.
            guard try undo.before.knownItems.isSubset(of: LedgerCapture.knownItems(undo.before.observations, db)) else {
                throw LedgerError.changedSinceUndo
            }
            let visits = try VisitLink.touching(undo.scope.entryIDs, or: undo.visitsBefore + undo.visitsAfter, db)
            do {
                try undo.before.restore(db, scope: undo.scope)
                try VisitLink.restore(before: undo.visitsBefore, after: undo.visitsAfter, current: visits, db)
                try Self.forgetDeletion(of: undo.before.entries.map(\.id), db)
                try undo.making?.takeBack(db)
            } catch let error as DatabaseError where error.resultCode == .SQLITE_CONSTRAINT {
                // An account or linked entry this change relied on is gone.
                throw LedgerError.changedSinceUndo
            }
        }
    }

    /// Runs one atomic change and records how to reverse it.
    func mutate(
        scope: @escaping @Sendable (Database) throws -> UndoScope,
        _ change: @escaping @Sendable (Database) throws -> Void
    ) async throws -> LedgerUndo {
        try await writer.write { db in
            let scope = try scope(db)
            let before = try LedgerCapture(db, scope: scope)
            let visitsBefore = try VisitLink.touching(scope.entryIDs, db)
            try change(db)
            return LedgerUndo(
                scope: scope, before: before, after: try LedgerCapture(db, scope: scope),
                visitsBefore: visitsBefore, visitsAfter: try VisitLink.touching(scope.entryIDs, db)
            )
        }
    }
}
