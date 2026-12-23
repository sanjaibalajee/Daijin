import Foundation
import GRDB

extension LedgerStore {
    /// Adds evidence to an existing entry without changing what it cost.
    ///
    /// Returns `false` for an exact replay, meaning the same item from the same
    /// source. New evidence can move an entry forward (provisional → confirmed →
    /// posted) in any arrival order, but never backward.
    @discardableResult
    public func attach(_ observation: PaymentObservation, now: Date = .now) async throws -> Bool {
        try await writer.write { db in try Self.attach(observation, now: now, db) }
    }

    @discardableResult
    static func attach(_ observation: PaymentObservation, now: Date, _ db: Database) throws -> Bool {
        let isReplay = try Bool.fetchOne(db, sql: """
            SELECT EXISTS (
                SELECT 1 FROM observation WHERE source = ? AND sourceScope = ? AND sourceItemID = ?
            )
            """, arguments: [observation.source.rawValue, observation.sourceScope, observation.sourceItemID]) ?? false
        guard !isReplay else { return false }

        guard var entry = try LedgerEntry.fetchOne(db, key: observation.entryID) else {
            throw LedgerError.entryNotFound
        }
        try observation.insert(db)

        if observation.status.certainty > entry.lifecycle.certainty {
            entry.lifecycle = observation.status
            if observation.status == .posted { entry.postedAt = observation.eventAt }
            entry.updatedAt = now
            try entry.update(db)
        }
        return true
    }

    /// The user vouches for an entry whose bank confirmation never arrived.
    public func confirm(_ id: LedgerEntry.ID, now: Date = .now) async throws -> LedgerChange {
        let undo = try await mutate(scope: { _ in UndoScope(entryIDs: [id]) }) { db in
            guard var entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
            guard entry.lifecycle == .provisional else { throw LedgerError.unsupportedEdit }
            entry.lifecycle = .confirmed
            entry.updatedAt = now
            try entry.update(db)
            try EntryOverride(entryID: id, field: .lifecycle, createdAt: now).insert(db)
        }
        return LedgerChange(entryID: id, undo: undo)
    }

    /// Separates one piece of evidence that was matched to the wrong purchase
    /// into an entry of its own. The original keeps its remaining evidence.
    public func split(_ observationID: PaymentObservation.ID, now: Date = .now) async throws -> LedgerChange {
        let newID = LedgerEntry.ID.make()
        let undo = try await mutate(scope: { db in
            guard let observation = try PaymentObservation.fetchOne(db, key: observationID) else {
                throw LedgerError.entryNotFound
            }
            return UndoScope(entryIDs: [observation.entryID, newID])
        }) { db in
            guard
                var observation = try PaymentObservation.fetchOne(db, key: observationID),
                var original = try LedgerEntry.fetchOne(db, key: observation.entryID)
            else { throw LedgerError.entryNotFound }

            let remaining = try PaymentObservation
                .filter(Column("entryID") == original.id && Column("id") != observationID)
                .fetchAll(db)
            guard !remaining.isEmpty, original.kind.isCategorizable else { throw LedgerError.unsupportedEdit }

            // The evidence keeps its own direction, even if the user has since
            // turned the original from a purchase into a refund.
            let kind: LedgerEntry.Kind = if observation.amountMinor > 0 {
                .refund
            } else {
                original.kind == .refund ? .purchase : original.kind
            }
            let merchant = MerchantIdentity(name: observation.merchantText)
            let decision = try CategoryResolver.decide(db, for: merchant)
            try LedgerEntry(
                id: newID,
                accountID: original.accountID,
                kind: kind,
                lifecycle: observation.status,
                amount: observation.amount,
                merchantName: observation.merchantText,
                merchantKey: merchant.key,
                categoryID: decision.categoryID,
                categorySource: decision.source,
                paymentMethod: observation.source == .wallet ? .applePay : original.paymentMethod,
                occurredAt: observation.eventAt,
                postedAt: observation.status == .posted ? observation.eventAt : nil,
                createdAt: now,
                isSample: original.isSample
            ).insert(db)

            // The original is only as certain as the evidence it still has,
            // unless the user confirmed it themselves.
            let confirmedByUser = try EntryOverride.exists(
                db,
                key: ["entryID": original.id, "field": EntryOverride.Field.lifecycle.rawValue]
            )
            if !confirmedByUser {
                original.lifecycle = remaining.map(\.status).max { $0.certainty < $1.certainty }
                    ?? original.lifecycle
                if original.lifecycle != .posted { original.postedAt = nil }
            }
            original.updatedAt = now
            try original.update(db)

            observation.entryID = newID
            observation.matchReason = "You separated this from \(original.merchantName)"
            try observation.update(db)
        }
        return LedgerChange(entryID: newID, undo: undo)
    }
}
