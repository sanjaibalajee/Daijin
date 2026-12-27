import Foundation
import GRDB

/// What has to happen around a payment that goes away: it stays away when
/// another source tells of it, and what belonged to it is looked at again.
extension LedgerStore {
    // MARK: - Staying deleted

    /// Keeps what sources reported of a payment the user is deleting. A statement
    /// still lists what the bank posted, and what the user typed has no source.
    static func rememberDeletion(of entry: LedgerEntry, _ evidence: [PaymentObservation], now: Date, _ db: Database) throws {
        try DeletedPayment.filter(Column("deletedAt") < now - DeletedPayment.memory).deleteAll(db)
        for report in evidence where report.source != .manual && report.source != .statement {
            try DeletedPayment(report, of: entry.id, on: entry.accountID, deletedAt: now).save(db)
        }
    }

    /// The payment is back, and its sources may speak of it again.
    static func forgetDeletion(of ids: [LedgerEntry.ID], _ db: Database) throws {
        for report in try DeletedPayment.filter(ids.contains(Column("entryID"))).fetchAll(db) {
            try SourceItem
                .filter(Column("source") == report.source.rawValue && Column("sourceScope") == report.sourceScope)
                .filter(Column("sourceItemID") == report.sourceItemID && Column("outcome") == IngestOutcome.replay.code)
                .deleteAll(db)
            try report.delete(db)
        }
    }

    /// A deleted payment that a report is about.
    struct Deletion {
        var entryID: LedgerEntry.ID
        var deletedAt: Date
        /// How far apart in time the two are. `nil` when the bank's own number
        /// says that they are one.
        var distance: TimeInterval?
    }

    /// The payment the user deleted that this report tells of, by the bank's
    /// number, or by shop and moment. Each source reports a payment once, so a
    /// second report from one is another payment.
    static func deletion(toldOfBy candidate: ObservationCandidate, accountID: Account.ID, _ db: Database) throws -> Deletion? {
        // What the user pastes, they want here.
        guard candidate.transport != .paste else { return nil }
        let ids = try LedgerEntry.ID.fetchAll(db, sql: """
            SELECT DISTINCT entryID FROM deletedPayment
            WHERE amountMinor = ? AND currencyCode = ? AND deletedAt > ? ORDER BY entryID
            """, arguments: [candidate.amount.minorUnits, candidate.amount.currencyCode, candidate.receivedAt - DeletedPayment.memory])
        guard !ids.isEmpty else { return nil }
        let reports = Dictionary(grouping: try DeletedPayment.filter(ids.contains(Column("entryID"))).fetchAll(db), by: \.entryID)
        let found = ids.compactMap { id in reports[id].flatMap { deletion(of: id, $0, toldOfBy: candidate, accountID: accountID) } }
        return found.min { ($0.distance ?? -1) < ($1.distance ?? -1) }
    }

    private static func deletion(
        of id: LedgerEntry.ID, _ reports: [DeletedPayment], toldOfBy candidate: ObservationCandidate, accountID: Account.ID
    ) -> Deletion? {
        guard !reports.contains(where: { $0.source == candidate.source && $0.sourceScope == candidate.sourceScope }) else { return nil }
        // A decline and a success moments apart are a retry. Only a tap can belong
        // to either.
        let isDeclined = candidate.status == .failed
        if isDeclined != reports.contains(where: { $0.status == .failed }) {
            guard isDeclined ? reports.allSatisfy({ $0.status == .provisional }) : candidate.status == .provisional else { return nil }
        }
        let isOwnCard = reports.contains { $0.accountID == accountID }
        if let kind = candidate.referenceKind {
            let numbered = reports.filter { $0.referenceKind == kind }
            if isOwnCard, numbered.contains(where: { $0.referenceValue == candidate.referenceValue }) {
                return Deletion(entryID: id, deletedAt: reports[0].deletedAt)
            }
            guard numbered.isEmpty else { return nil }
        }
        // What was paid after the deletion is another payment. A report without a
        // time of its own only says when it arrived.
        guard candidate.isTimely, !(candidate.isEventTimeExact && candidate.eventAt > reports[0].deletedAt + printedTolerance), !reports.contains(where: {
            candidate.hasPrintedTime && $0.hasPrintedTime && abs($0.eventAt.timeIntervalSince(candidate.eventAt)) > printedTolerance
        }), let nearest = reports.min(by: {
            abs($0.eventAt.timeIntervalSince(candidate.eventAt)) < abs($1.eventAt.timeIntervalSince(candidate.eventAt))
        }) else { return nil }
        let shop = MerchantLikeness(candidate.merchantText, reports.map(\.merchantText))
        let distance = abs(nearest.eventAt.timeIntervalSince(candidate.eventAt))
        guard isOneMoment(nearest.eventAt, candidate.eventAt, shop) else { return nil }
        // A tap is filed under the card chosen in Settings, whichever one paid.
        let isStrayTap = distance <= 5 * 60 && shop.isSameShop && (candidate.source == .wallet || reports.contains { $0.source == .wallet })
        return isOwnCard || isStrayTap ? Deletion(entryID: id, deletedAt: reports[0].deletedAt, distance: distance) : nil
    }

    // MARK: - Money that came back

    /// Once the word that a payment came back is gone, nobody knows what the
    /// payment was again. What the user said it is stays.
    static func reopenPayments(returnedBy gone: [PaymentObservation], on accountID: Account.ID, now: Date, _ db: Database) throws {
        for report in gone where report.isReversal {
            guard let kind = report.referenceKind, let value = report.referenceValue else { continue }
            let payments = try LedgerEntry.fetchAll(db, sql: """
                SELECT e.* FROM ledgerEntry e
                WHERE e.accountID = ? AND e.kind = 'ownTransfer' AND e.amountMinor < 0
                    AND EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.referenceKind = ? AND o.referenceValue = ?)
                    AND NOT EXISTS (SELECT 1 FROM entryOverride v WHERE v.entryID = e.id AND v.field = 'kind')
                """, arguments: [accountID, kind.rawValue, value])
            for var payment in payments {
                payment.kind = .unresolved
                payment.updatedAt = now
                try payment.update(db)
                try applyPayeeRule(to: payment.id, now: now, db)
            }
        }
    }
}
