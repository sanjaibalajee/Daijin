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
    /// The payment's line of the shared spending query, with the refunds tied
    /// to it taken off. Zero for a payment that failed, is still to come, was
    /// refunded in full or turned out to be a transfer. The visit is still
    /// marked as paid for.
    public var spent: SpendingTotal
}

/// An eating-out payment without a visit, and the figure to show for it.
public struct WaitingPayment: Identifiable, Hashable, Sendable {
    public var payment: EatingOutPayment
    /// What it adds to spending, refunds taken off, as `VisitPayment.spent`.
    public var spent: SpendingTotal

    public var id: LedgerEntry.ID { payment.entryID }
}

/// A purchase in "Cafés & eating out" that no visit stands for yet.
public struct EatingOutPayment: Identifiable, Hashable, Sendable {
    public var entryID: LedgerEntry.ID
    public var merchantKey: String
    public var merchantName: String
    public var occurredAt: Date
    /// `true` only when the payment's own time is known: a tap, or a time the
    /// bank printed. `false` for a day, and for a message stamped with the time
    /// it arrived. Such a payment is never joined to a photo by time alone.
    public var isTimeExact: Bool

    public var id: LedgerEntry.ID { entryID }
}

/// A payment that may be the one behind a visit, for the user to pick from.
public struct VisitCandidate: Identifiable, Hashable, Sendable {
    public var entryID: LedgerEntry.ID
    public var merchantName: String
    public var occurredAt: Date
    public var isTimeExact: Bool
    /// What it adds to spending, refunds taken off, as `VisitPayment.spent`.
    public var spent: SpendingTotal
    /// The visit it stands behind now: the one asked about, or another one
    /// that would lose it if this is picked.
    public var linkedVisitID: Visit.ID?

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

    /// Points a visit's link at another entry, and forgets the tap or message
    /// it was captured from: that evidence is the first entry's, not this one's.
    func moveVisit(_ visitID: Visit.ID, to entryID: LedgerEntry.ID) async throws {
        try await writer.write { db in
            guard try LedgerEntry.exists(db, key: entryID) else { throw LedgerError.entryNotFound }
            try db.execute(sql: "UPDATE visitLink SET entryID = ?, sourceItemID = NULL WHERE visitID = ?", arguments: [entryID, visitID])
        }
    }

    public func unlinkVisit(_ visitID: Visit.ID) async throws {
        _ = try await writer.write { db in try VisitLink.deleteOne(db, key: visitID) }
    }

    public func visitLinks() async throws -> [VisitLink] {
        try await writer.read { db in try VisitLink.order(Column("visitID")).fetchAll(db) }
    }

    /// The visits an entry paid for.
    public func visitLinks(of entryID: LedgerEntry.ID) async throws -> [VisitLink] {
        try await writer.read { db in try VisitLink.filter(Column("entryID") == entryID).order(Column("visitID")).fetchAll(db) }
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
    /// left out. Every figure is made of lines of `SpendingLedger`, the same as
    /// Money: the payment's own, and those of the refunds tied to it.
    public func visitPayments(for visitIDs: some Collection<Visit.ID>) async throws -> [Visit.ID: VisitPayment] {
        let ids = Set(visitIDs)
        return try await writer.read { db in
            let links = try VisitLink.filter(ids.sorted { $0.rawValue < $1.rawValue }.contains(Column("visitID"))).fetchAll(db)
            let spent = try Self.spent(db, matching: LedgerFilter(visitIDs: ids), on: Set(links.map(\.entryID)))
            return Dictionary(uniqueKeysWithValues: links.map {
                ($0.visitID, VisitPayment(entryID: $0.entryID, spent: spent[$0.entryID] ?? .zero))
            })
        }
    }

    /// "Spent here", a week's or a month's figure: the shared spending total over
    /// the entries behind these visits and the refunds tied to them, each
    /// counted once. A dinner refunded in full adds nothing, here as in Money.
    public func visitSpending(for visitIDs: some Collection<Visit.ID>) async throws -> SpendingTotal {
        try await spending(matching: LedgerFilter(visitIDs: Set(visitIDs)))
    }

    /// What one payment adds to spending, refunds taken off: the figure to
    /// show for a payment that no visit stands for yet.
    public func spending(on entryID: LedgerEntry.ID) async throws -> SpendingTotal {
        try await writer.read { db in try Self.spent(db, on: [entryID])[entryID] ?? .zero }
    }

    /// As above for several payments, each with the lines of its own refunds.
    private static func spent(_ db: Database, on entries: Set<LedgerEntry.ID>) throws -> [LedgerEntry.ID: SpendingTotal] {
        let ids = entries.sorted { $0.rawValue < $1.rawValue }
        guard !ids.isEmpty else { return [:] }
        let lines = try SQLRequest<SpendingLine>(literal: """
            \(SpendingLedger.lines(matching: .everything)) AND (e.id IN \(ids) OR e.id IN (
                SELECT r.fromEntryID FROM entryLink r WHERE r.kind = 'refundOf' AND r.state = 'accepted' AND r.toEntryID IN \(ids)
            ))
            """).fetchAll(db)
        let refunded = try refundedPurchases(db, of: lines.filter { !entries.contains($0.entryID) }.map(\.entryID))
        return try Dictionary(grouping: lines) { refunded[$0.entryID] ?? $0.entryID }
            .filter { entries.contains($0.key) }
            .mapValues { try SpendingLedger.total(of: $0) }
    }

    /// What each of `entries` adds to spending under `filter`, with the lines
    /// of its refunds added to its own.
    private static func spent(
        _ db: Database, matching filter: LedgerFilter, on entries: Set<LedgerEntry.ID>
    ) throws -> [LedgerEntry.ID: SpendingTotal] {
        let lines = try SpendingLedger.fetchLines(db, matching: filter)
        let refunded = try refundedPurchases(db, of: lines.filter { !entries.contains($0.entryID) }.map(\.entryID))
        return try Dictionary(grouping: lines) { refunded[$0.entryID] ?? $0.entryID }
            .filter { entries.contains($0.key) }
            .mapValues { try SpendingLedger.total(of: $0) }
    }

    /// The purchase each of these refunds gives money back for, as
    /// `LedgerFilter.visitIDs` counts them.
    private static func refundedPurchases(_ db: Database, of refunds: [LedgerEntry.ID]) throws -> [LedgerEntry.ID: LedgerEntry.ID] {
        let ids = refunds.sorted { $0.rawValue < $1.rawValue }
        guard !ids.isEmpty else { return [:] }
        let links = try EntryLink
            .filter(Column("kind") == EntryLink.Kind.refundOf.rawValue && Column("state") == EntryLink.State.accepted.rawValue)
            .filter(ids.contains(Column("fromEntryID")))
            .order(Column("createdAt"), Column("id"))
            .fetchAll(db)
        return Dictionary(links.map { ($0.fromEntryID, $0.toEntryID) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Payments that are no visits

    /// The user says one payment was no visit. It still counts as spending.
    public func setNotVisit(_ entryID: LedgerEntry.ID, now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [entryID]) }) { db in
            guard try LedgerEntry.exists(db, key: entryID) else { throw LedgerError.entryNotFound }
            try NotVisit(entryID: entryID, createdAt: now).save(db)
        }
    }

    /// Payments at this one's shop are never visits, from now on and so far.
    /// Those that already have a visit keep it.
    public func neverVisit(shopOf entryID: LedgerEntry.ID, now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { db in
            guard let entry = try LedgerEntry.fetchOne(db, key: entryID) else { throw LedgerError.entryNotFound }
            return UndoScope(entryIDs: [], shopKeys: [entry.merchantKey])
        }) { db in
            guard let entry = try LedgerEntry.fetchOne(db, key: entryID) else { throw LedgerError.entryNotFound }
            guard !entry.merchantKey.isEmpty, MerchantIdentity(name: entry.merchantName).canBeRemembered else {
                throw LedgerError.merchantCannotBeRemembered
            }
            try ShopWithoutVisits(merchantKey: entry.merchantKey, merchantName: entry.merchantName, createdAt: now).save(db)
        }
    }

    public func shopsWithoutVisits() async throws -> [ShopWithoutVisits] {
        try await writer.read { db in
            try ShopWithoutVisits.order(Column("merchantName").collating(.localizedCaseInsensitiveCompare), Column("merchantKey")).fetchAll(db)
        }
    }

    /// Takes back "never" for a shop.
    public func allowVisits(atShop merchantKey: String) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [], shopKeys: [merchantKey]) }) { db in
            try ShopWithoutVisits.deleteOne(db, key: merchantKey)
        }
    }

    // MARK: - Payments that may be visits

    /// A payment's time counts as its own within this of a tap or a time the
    /// bank printed. A date the user changed by hand is further off.
    static let exactTimeSlack: TimeInterval = 2 * 60

    /// Purchases in "Cafés & eating out" without a visit, oldest first. Food
    /// delivery, payments to people, failed and scheduled payments are not here,
    /// and neither is what the user said was no visit.
    public func unlinkedEatingOutPayments() async throws -> [EatingOutPayment] {
        try await writer.read { db in
            try Self.payments(db, where: """
                \(Self.eatingOut) AND \(Self.mayBeVisit) AND NOT EXISTS (SELECT 1 FROM visitLink l WHERE l.entryID = e.id)
                """)
        }
    }

    /// `payments` with what each adds to spending. A foreign payment has its
    /// rupees, or none until they are known; a refunded one has what is left.
    public func waiting(_ payments: [EatingOutPayment]) async throws -> [WaitingPayment] {
        let spent = try await writer.read { db in try Self.spent(db, on: Set(payments.map(\.entryID))) }
        return payments.map { WaitingPayment(payment: $0, spent: spent[$0.entryID] ?? .zero) }
    }

    /// Every purchase in "Cafés & eating out" that counts, with or without a
    /// visit, oldest first. One the user said was no visit is here only if it
    /// has one.
    func eatingOutPayments() async throws -> [EatingOutPayment] {
        try await writer.read { db in try Self.payments(db, where: "\(Self.eatingOut) AND \(Self.mayBeVisit)") }
    }

    /// Money that left for something bought or for someone, of any category,
    /// between two moments: what may be the bill for a photo, and what stands
    /// in the way of guessing which one is. Declined and scheduled payments,
    /// transfers and card bills are not here.
    func outgoingPayments(from start: Date, to end: Date) async throws -> [EatingOutPayment] {
        try await writer.read { db in
            try Self.payments(db, where: "\(Self.outgoing) AND e.occurredAt >= \(start) AND e.occurredAt <= \(end)")
        }
    }

    /// Linked entries whose payment was declined or reversed.
    func declinedLinkedEntries() async throws -> Set<LedgerEntry.ID> {
        try await writer.read { db in
            Set(try LedgerEntry.ID.fetchAll(db, sql: """
                SELECT e.id FROM ledgerEntry e
                WHERE e.lifecycle = 'failed' AND EXISTS (SELECT 1 FROM visitLink l WHERE l.entryID = e.id)
                """))
        }
    }

    /// The payment that went through after this one was declined: the only
    /// one at the same shop in the minutes that followed, both with a time of
    /// their own. `nil` when there is none, or more than one.
    func retry(ofDeclined entryID: LedgerEntry.ID, within window: TimeInterval) async throws -> LedgerEntry.ID? {
        try await writer.read { db in
            guard let declined = try LedgerEntry.fetchOne(db, key: entryID), declined.lifecycle == .failed, !declined.merchantKey.isEmpty,
                  Self.isTimeExact(declined, try Self.evidence(db, for: entryID)) else { return nil }
            let retries = try Self.payments(db, where: """
                \(Self.outgoing) AND e.id <> \(entryID)
                    AND e.occurredAt >= \(declined.occurredAt) AND e.occurredAt <= \(declined.occurredAt + window)
                """).filter { $0.isTimeExact && CaptureWindow.isSameShop($0.merchantKey, declined.merchantKey) }
            return retries.count == 1 ? retries[0].entryID : nil
        }
    }

    /// Payments that could be the one behind a visit that started at
    /// `startedAt`, oldest first: any money that left from half an hour before
    /// it to three hours after, or on that day where only the day is known.
    /// Of any category, because a bill often has none yet.
    ///
    /// - Parameter live: The visits the journal still shows. A payment behind
    ///   a deleted visit is offered as nobody's.
    func visitCandidates(
        around startedAt: Date, before lead: TimeInterval, after reach: TimeInterval, sameDay: TimeInterval, among live: Set<Visit.ID>
    ) async throws -> [VisitCandidate] {
        try await writer.read { db in
            let near = try Self.payments(db, where: """
                \(Self.outgoing) AND e.occurredAt >= \(startedAt - sameDay) AND e.occurredAt <= \(startedAt + max(reach, sameDay))
                """).filter { payment in
                    payment.isTimeExact
                        ? (startedAt - lead...startedAt + reach).contains(payment.occurredAt)
                        : abs(payment.occurredAt.timeIntervalSince(startedAt)) <= sameDay
                }
            guard !near.isEmpty else { return [] }
            let ids = Set(near.map(\.entryID))
            let sorted = ids.sorted { $0.rawValue < $1.rawValue }
            // The same lines as a visit's amount, so the figure picked is the figure shown.
            let spent = try Self.spent(db, on: ids)
            let holders = Dictionary(
                try VisitLink.filter(sorted.contains(Column("entryID"))).order(Column("createdAt"), Column("visitID")).fetchAll(db)
                    .filter { live.contains($0.visitID) }.map { ($0.entryID, [$0.visitID]) },
                uniquingKeysWith: +
            )
            return near.map {
                VisitCandidate(
                    entryID: $0.entryID, merchantName: $0.merchantName, occurredAt: $0.occurredAt, isTimeExact: $0.isTimeExact,
                    spent: spent[$0.entryID] ?? .zero, linkedVisitID: holders[$0.entryID]?.first
                )
            }
        }
    }

    // MARK: - Shared pieces

    /// A purchase that counts, filed under "Cafés & eating out".
    private static let eatingOut: SQL = """
        e.kind = 'purchase' AND e.categoryID = \(SpendingCategory.cafes) AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
        """

    /// Not said to be no visit, by itself or with its shop. A visit that is
    /// already there answers for itself.
    private static let mayBeVisit: SQL = """
        (EXISTS (SELECT 1 FROM visitLink v WHERE v.entryID = e.id)
        OR NOT EXISTS (SELECT 1 FROM notVisit n WHERE n.entryID = e.id)
            AND NOT EXISTS (SELECT 1 FROM shopWithoutVisits s WHERE s.merchantKey = e.merchantKey))
        """

    /// Money that left for a shop or a person and counts, or may yet.
    private static let outgoing: SQL = """
        e.kind IN ('purchase', 'unresolved') AND e.amountMinor < 0 AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
        """

    /// Entries of the `ledgerEntry` table aliased as `e`, oldest first, each
    /// with whether its time is its own.
    private static func payments(_ db: Database, where condition: SQL) throws -> [EatingOutPayment] {
        let entries = try SQLRequest<LedgerEntry>(literal: "SELECT e.* FROM ledgerEntry e WHERE \(condition) ORDER BY e.occurredAt, e.id").fetchAll(db)
        let evidence = Dictionary(grouping: try SQLRequest<PaymentObservation>(literal: """
            SELECT o.* FROM observation o JOIN ledgerEntry e ON e.id = o.entryID WHERE \(condition)
            """).fetchAll(db), by: \.entryID)
        return entries.map { entry in
            EatingOutPayment(
                entryID: entry.id, merchantKey: entry.merchantKey, merchantName: entry.merchantName, occurredAt: entry.occurredAt,
                isTimeExact: isTimeExact(entry, evidence[entry.id] ?? [])
            )
        }
    }

    /// Whether the entry's time is the payment's own, to the minute: a tap's or
    /// one the bank printed. A message stamped with when it arrived is not.
    static func isTimeExact(_ entry: LedgerEntry, _ evidence: [PaymentObservation]) -> Bool {
        evidence.contains { $0.isTimed && abs($0.eventAt.timeIntervalSince(entry.occurredAt)) <= exactTimeSlack }
    }
}
