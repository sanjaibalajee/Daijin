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

        let status = observation.effectiveStatus
        if status.certainty > entry.lifecycle.certainty {
            entry.lifecycle = status
            if status == .posted { entry.postedAt = observation.eventAt }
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
            try Self.clearChecks(db, entryIDs: [id])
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
                lifecycle: observation.effectiveStatus,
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
            try Self.settleLifecycle(of: &original, from: remaining, db)
            original.updatedAt = now
            try original.update(db)

            observation.entryID = newID
            observation.matchReason = "You separated this from \(original.merchantName)"
            try observation.update(db)
        }
        return LedgerChange(entryID: newID, undo: undo)
    }

    /// Recomputes certainty from the evidence an entry has left. A lifecycle
    /// the user confirmed themselves stays.
    static func settleLifecycle(
        of entry: inout LedgerEntry,
        from evidence: [PaymentObservation],
        _ db: Database
    ) throws {
        let confirmedByUser = try EntryOverride.exists(
            db,
            key: ["entryID": entry.id, "field": EntryOverride.Field.lifecycle.rawValue]
        )
        guard !confirmedByUser else { return }
        entry.lifecycle = evidence.map(\.effectiveStatus).max { $0.certainty < $1.certainty } ?? entry.lifecycle
        entry.postedAt = entry.lifecycle == .posted
            ? evidence.filter { $0.effectiveStatus == .posted }.map(\.eventAt).min() ?? entry.postedAt
            : nil
    }

    static func evidence(_ db: Database, for id: LedgerEntry.ID) throws -> [PaymentObservation] {
        try PaymentObservation.filter(Column("entryID") == id).fetchAll(db)
    }

    static func clearChecks(_ db: Database, entryIDs: some Collection<LedgerEntry.ID>) throws {
        try PaymentObservation
            .filter(Array(entryIDs).contains(Column("entryID")) && Column("needsCheck") == true)
            .updateAll(db, Column("needsCheck").set(to: false))
    }

    /// The user agrees these bank alerts were read correctly, so each entry now
    /// takes the certainty its evidence claims.
    public func acceptAlerts(_ ids: [LedgerEntry.ID], now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: Set(ids)) }) { db in
            try Self.clearChecks(db, entryIDs: ids)
            for id in ids {
                guard var entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
                try Self.settleLifecycle(of: &entry, from: try Self.evidence(db, for: id), db)
                entry.updatedAt = now
                try entry.update(db)
            }
        }
    }
}
