import Foundation
import GRDB

/// Which entry stands behind a visit. The only thing the ledger knows about the
/// journal, which lives in another file: a made-up identifier and nothing else.
public struct VisitLink: Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "visitLink"

    public var visitID: Visit.ID
    public var entryID: LedgerEntry.ID
    /// The tap or message the visit was captured from. When that evidence is
    /// separated from the entry, the visit goes with it.
    public var sourceItemID: String?
    public var createdAt: Date

    /// Links to these entries, and where these visits point now.
    static func touching(_ entryIDs: Set<LedgerEntry.ID>, or links: [VisitLink] = [], _ db: Database) throws -> [VisitLink] {
        let entries = entryIDs.sorted { $0.rawValue < $1.rawValue }
        let visits = Set(links.map(\.visitID)).sorted { $0.rawValue < $1.rawValue }
        return try VisitLink
            .filter(entries.contains(Column("entryID")) || visits.contains(Column("visitID")))
            .order(Column("visitID"))
            .fetchAll(db)
    }

    /// Puts back what a change moved or removed, after its entries are back.
    /// A link the journal made or moved since then is not this change's to undo.
    static func restore(before: [VisitLink], after: [VisitLink], current: [VisitLink], _ db: Database) throws {
        let was = Dictionary(before.map { ($0.visitID, $0) }, uniquingKeysWith: { first, _ in first })
        let became = Dictionary(after.map { ($0.visitID, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Dictionary(current.map { ($0.visitID, $0) }, uniquingKeysWith: { first, _ in first })
        // Restoring the entries swept away every link to them.
        for link in current where was[link.visitID] == nil || became[link.visitID] != link {
            if try LedgerEntry.exists(db, key: link.entryID) { try link.save(db) }
        }
        for link in before where now[link.visitID] == became[link.visitID] {
            if try LedgerEntry.exists(db, key: link.entryID) { try link.save(db) }
        }
    }
}

/// The payment behind a visit, and what it adds to spending.
public struct VisitPayment: Hashable, Sendable {
    public var entryID: LedgerEntry.ID
    /// Zero for a payment that failed, is still to come, or turned out to be a
    /// transfer. The visit is still marked as paid for.
    public var spent: SpendingTotal
}

/// A purchase in "Cafés & eating out" that no visit stands for yet.
public struct EatingOutPayment: Identifiable, Hashable, Sendable {
    public var entryID: LedgerEntry.ID
    public var merchantKey: String
    public var merchantName: String
    public var occurredAt: Date
    /// `false` when all that is known is the day. Such a payment is never joined
    /// to a photo by time alone.
    public var isTimeExact: Bool

    public var id: LedgerEntry.ID { entryID }
}

extension LedgerStore {
    // MARK: - Linking

    /// Says which entry paid for a visit. Safe to repeat, and a visit linked
    /// before moves to the entry named now.
    public func linkVisit(
        _ visitID: Visit.ID, to entryID: LedgerEntry.ID, sourceItemID: String? = nil, now: Date = .now
    ) async throws {
        try await writer.write { db in
            guard try LedgerEntry.exists(db, key: entryID) else { throw LedgerError.entryNotFound }
            guard var link = try VisitLink.fetchOne(db, key: visitID) else {
                return try VisitLink(visitID: visitID, entryID: entryID, sourceItemID: sourceItemID, createdAt: now).insert(db)
            }
            link.entryID = entryID
            link.sourceItemID = sourceItemID ?? link.sourceItemID
            try link.update(db)
        }
    }

    public func unlinkVisit(_ visitID: Visit.ID) async throws {
        _ = try await writer.write { db in try VisitLink.deleteOne(db, key: visitID) }
    }

    public func visitLinks() async throws -> [VisitLink] {
        try await writer.read { db in try VisitLink.order(Column("visitID")).fetchAll(db) }
    }

    /// The entry a tap or message became, or merged into since. `nil` while it
    /// still waits for an amount or an account, and for an ID two entries share.
    public func entry(holdingSourceItem sourceItemID: String) async throws -> LedgerEntry.ID? {
        try await writer.read { db in
            // A statement's items are row numbers, and a typed entry has no item.
            let holders = try LedgerEntry.ID.fetchAll(db, sql: """
                SELECT DISTINCT entryID FROM observation
                WHERE sourceItemID = ? AND source NOT IN ('statement', 'manual')
                """, arguments: [sourceItemID])
            return holders.count == 1 ? holders[0] : nil
        }
    }

    // MARK: - Money for visits

    /// What stands behind each of these visits. A visit without a payment is
    /// left out. Every figure is a line of `SpendingLedger`, the same as Money.
    public func visitPayments(for visitIDs: some Collection<Visit.ID>) async throws -> [Visit.ID: VisitPayment] {
        let ids = Set(visitIDs)
        return try await writer.read { db in
            let links = try VisitLink.filter(ids.sorted { $0.rawValue < $1.rawValue }.contains(Column("visitID"))).fetchAll(db)
            let lines = try SpendingLedger.fetchLines(db, matching: LedgerFilter(visitIDs: ids))
            let spent = Dictionary(lines.map { ($0.entryID, SpendingTotal(confirmed: $0.confirmed, awaiting: $0.awaiting)) }, uniquingKeysWith: { first, _ in first })
            return Dictionary(uniqueKeysWithValues: links.map {
                ($0.visitID, VisitPayment(entryID: $0.entryID, spent: spent[$0.entryID] ?? .zero))
            })
        }
    }

    /// "Spent here", a week's or a month's figure: the shared spending total over
    /// the entries behind these visits, each counted once.
    public func visitSpending(for visitIDs: some Collection<Visit.ID>) async throws -> SpendingTotal {
        try await spending(matching: LedgerFilter(visitIDs: Set(visitIDs)))
    }

    // MARK: - Payments that may be visits

    /// Purchases in "Cafés & eating out" without a visit, oldest first. Food
    /// delivery, payments to people, failed and scheduled payments are not here.
    public func unlinkedEatingOutPayments() async throws -> [EatingOutPayment] {
        try await writer.read { db in
            try LedgerEntry.fetchAll(db, sql: """
                SELECT e.* FROM ledgerEntry e
                WHERE e.kind = 'purchase' AND e.categoryID = ? AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
                    AND NOT EXISTS (SELECT 1 FROM visitLink l WHERE l.entryID = e.id)
                ORDER BY e.occurredAt, e.id
                """, arguments: [SpendingCategory.cafes]).map { entry in
                    EatingOutPayment(
                        entryID: entry.id, merchantKey: entry.merchantKey, merchantName: entry.merchantName, occurredAt: entry.occurredAt,
                        isTimeExact: try Self.evidence(db, for: entry.id).contains(where: \.isTimely)
                    )
                }
        }
    }
}
