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
        LedgerChange(entryID: id, undo: try await confirm([id], now: now))
    }

    public func confirm(_ ids: [LedgerEntry.ID], now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { db in UndoScope(entryIDs: try Self.reversalPartners(of: ids, db).union(ids)) }) { db in
            for id in ids {
                guard var entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
                guard entry.lifecycle == .provisional else { throw LedgerError.unsupportedEdit }
                entry.lifecycle = .confirmed
                entry.updatedAt = now
                try entry.update(db)
                try EntryOverride(entryID: id, field: .lifecycle, createdAt: now).insert(db)
            }
            try Self.clearChecks(db, entryIDs: ids)
            for id in ids { try Self.settleReversals(like: id, now: now, db) }
        }
    }

    /// Separates one piece of evidence that was matched to the wrong purchase
    /// into an entry of its own. The original keeps its remaining evidence.
    public func split(_ observationID: PaymentObservation.ID, now: Date = .now) async throws -> LedgerChange {
        let newID = LedgerEntry.ID.make()
        let undo = try await mutate(scope: { db in
            guard let observation = try PaymentObservation.fetchOne(db, key: observationID) else {
                throw LedgerError.entryNotFound
            }
            let id = observation.entryID
            return UndoScope(entryIDs: try Self.reversalPartners(of: [id], db).union([id, newID]))
        }) { db in
            guard
                var observation = try PaymentObservation.fetchOne(db, key: observationID),
                var original = try LedgerEntry.fetchOne(db, key: observation.entryID)
            else { throw LedgerError.entryNotFound }

            let remaining = try PaymentObservation
                .filter(Column("entryID") == original.id && Column("id") != observationID)
                .fetchAll(db)
            guard !remaining.isEmpty, original.kind.isCategorizable else { throw LedgerError.unsupportedEdit }

            let keys = try Self.returnKeys(of: original, db)
            // The evidence keeps its own direction, even if the user has since
            // turned the original from a purchase into a refund.
            let kind: LedgerEntry.Kind = if observation.amountMinor > 0 {
                .refund
            } else {
                original.kind == .refund ? .purchase : original.kind
            }
            let merchant = MerchantIdentity(name: observation.merchantText)
            let paymentMethod = observation.isFromWallet ? .applePay : original.paymentMethod
            let decision = try CategoryResolver.decide(db, for: merchant)
            try LedgerEntry(
                id: newID,
                accountID: original.accountID,
                kind: kind,
                lifecycle: observation.effectiveStatus,
                amount: observation.amount,
                merchantName: observation.merchantText.isEmpty
                    ? EntryDraft.placeholderName(kind: kind, paymentMethod: paymentMethod)
                    : observation.merchantText,
                merchantKey: merchant.key,
                categoryID: decision.categoryID,
                categorySource: decision.source,
                paymentMethod: paymentMethod,
                occurredAt: observation.eventAt,
                postedAt: observation.status == .posted ? observation.eventAt : nil,
                createdAt: now,
                isSample: original.isSample
            ).insert(db)

            // The original goes back to what its own evidence says, and is only as
            // certain as that, unless the user confirmed it themselves.
            try Self.giveBack([observation], from: &original, remaining: remaining, db)
            try Self.settleLifecycle(of: &original, from: remaining, db)
            original.updatedAt = now
            try original.update(db)

            observation.entryID = newID
            observation.matchReason = "You separated this from \(original.merchantName)"
            try observation.update(db)
            // A visit captured from this very tap or message goes where it goes.
            try db.execute(
                sql: "UPDATE visitLink SET entryID = ? WHERE entryID = ? AND sourceItemID = ?",
                arguments: [newID, original.id, observation.sourceItemID]
            )
            try Self.settleReversals(keys, now: now, db)
        }
        return LedgerChange(entryID: newID, undo: undo)
    }

    /// Recomputes certainty from the evidence an entry has left. It never falls
    /// below a confirmation the user gave themselves.
    static func settleLifecycle(
        of entry: inout LedgerEntry,
        from evidence: [PaymentObservation],
        _ db: Database
    ) throws {
        let confirmedByUser = try overrides(db, for: entry.id).contains(.lifecycle)
        let claims = evidence.map(\.effectiveStatus) + (confirmedByUser ? [.confirmed] : [])
        entry.lifecycle = claims.max { $0.certainty < $1.certainty } ?? entry.lifecycle
        entry.postedAt = entry.lifecycle == .posted
            ? evidence.filter { $0.effectiveStatus == .posted }.map(\.eventAt).min() ?? entry.postedAt
            : nil
    }

    /// Follows up after evidence was taken away. An entry nothing vouches for any
    /// more goes with it. Any other gives back what only that evidence said, and
    /// keeps what the user changed.
    static func withdraw(_ removed: [PaymentObservation], now: Date, _ db: Database) throws {
        var changed: Set<ReturnKey> = []
        for (id, gone) in Dictionary(grouping: removed, by: \.entryID) {
            guard var entry = try LedgerEntry.fetchOne(db, key: id) else { continue }
            let remaining = try evidence(db, for: id)
            changed.formUnion(returnKeys(of: entry, gone + remaining))
            guard !remaining.isEmpty else {
                // Confirming a payment or typing its amount is the user's own
                // record of it, as good as one added by hand.
                if try !overrides(db, for: id).isDisjoint(with: [.lifecycle, .amount]) {
                    try manualObservation(for: entry, now: now).insert(db)
                    entry.lifecycle = .confirmed
                    entry.postedAt = nil
                    entry.updatedAt = now
                    try entry.update(db)
                } else {
                    try entry.delete(db)
                    try reopenPayments(returnedBy: gone, on: entry.accountID, now: now, db)
                }
                continue
            }
            try giveBack(gone, from: &entry, remaining: remaining, db)
            try settleLifecycle(of: &entry, from: remaining, db)
            entry.updatedAt = now
            try entry.update(db)
            changed.formUnion(returnKeys(of: entry, remaining))
        }
        // Money that came back takes nothing off a payment that isn't here.
        try settleReversals(changed, now: now, db)
    }

    /// Takes back the time, name and payment method that only `gone` provided.
    private static func giveBack(
        _ gone: [PaymentObservation],
        from entry: inout LedgerEntry,
        remaining: [PaymentObservation],
        _ db: Database
    ) throws {
        let remaining = remaining.sorted { $0.detailRank < $1.detailRank }
        guard let best = remaining.first else { return }
        let edited = try overrides(db, for: entry.id)
        if entry.paymentMethod == .applePay, gone.contains(where: \.isFromWallet),
           !remaining.contains(where: \.isFromWallet) {
            entry.paymentMethod = .card
        }
        // The amount goes back to the best report left, as after undoing a statement.
        if !edited.contains(.amount), entry.amount != best.amount, gone.contains(where: { $0.amount == entry.amount }),
           !remaining.contains(where: { $0.amount == entry.amount }),
           let amount = remaining.max(by: { $0.detailRank < $1.detailRank })?.amount {
            entry.amountMinor = amount.minorUnits
            entry.currencyCode = amount.currencyCode
            if entry.originalCurrencyCode == amount.currencyCode {
                entry.originalAmountMinor = nil
                entry.originalCurrencyCode = nil
            }
        }
        if !edited.contains(.date), gone.contains(where: { $0.eventAt == entry.occurredAt }) {
            entry.occurredAt = best.eventAt
        }
        if !edited.contains(.merchant), gone.contains(where: { $0.merchantText == entry.merchantName }) {
            let name = remaining.map(\.merchantText).first { !$0.isEmpty }
            try rename(&entry, to: name ?? EntryDraft.placeholderName(kind: entry.kind, paymentMethod: entry.paymentMethod), db)
        }
    }

    static func overrides(_ db: Database, for id: LedgerEntry.ID) throws -> Set<EntryOverride.Field> {
        Set(try EntryOverride.filter(Column("entryID") == id).fetchAll(db).map(\.field))
    }

    static func evidence(_ db: Database, for id: LedgerEntry.ID) throws -> [PaymentObservation] {
        try PaymentObservation.filter(Column("entryID") == id).fetchAll(db)
    }

    static func clearChecks(_ db: Database, entryIDs: some Collection<LedgerEntry.ID>) throws {
        try PaymentObservation
            .filter(Array(entryIDs).contains(Column("entryID")) && Column("needsCheck") == true)
            .updateAll(db, Column("needsCheck").set(to: false))
    }

    /// The bank reported a decline for something the user had confirmed, and the
    /// user now says which is right.
    public func settleDecline(_ id: LedgerEntry.ID, wentThrough: Bool, now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [id]) }) { db in
            guard var entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
            try Self.clearChecks(db, entryIDs: [id])
            if !wentThrough {
                try EntryOverride.deleteOne(db, key: ["entryID": id, "field": EntryOverride.Field.lifecycle.rawValue])
            }
            try Self.settleLifecycle(of: &entry, from: try Self.evidence(db, for: id), db)
            entry.updatedAt = now
            try entry.update(db)
        }
    }

    /// The user agrees these bank alerts were read correctly, so each entry now
    /// takes the certainty its evidence claims.
    public func acceptAlerts(_ ids: [LedgerEntry.ID], now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { db in UndoScope(entryIDs: try Self.reversalPartners(of: ids, db).union(ids)) }) { db in
            try Self.clearChecks(db, entryIDs: ids)
            for id in ids {
                guard var entry = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
                let evidence = try Self.evidence(db, for: id)
                try Self.settleLifecycle(of: &entry, from: evidence, db)
                // The user has just looked at what Wallet said and agreed. Asking
                // in three days whether it went through would be asking twice.
                if entry.lifecycle == .provisional, evidence.allSatisfy(\.isFromWallet), evidence.contains(where: { $0.source == .notification }) {
                    entry.lifecycle = .confirmed
                    try EntryOverride(entryID: id, field: .lifecycle, createdAt: now).insert(db)
                }
                entry.updatedAt = now
                try entry.update(db)
            }
            for id in ids { try Self.settleReversals(like: id, now: now, db) }
        }
    }
}

extension PaymentObservation {
    /// Which source describes a purchase best, once several do.
    var detailRank: Int {
        switch source {
        case .manual: 0
        case .wallet: 1
        case .notification where isFromWallet: 2
        case .sms: 3
        case .notification: 4
        case .email: 5
        case .statement: 6
        }
    }
}
