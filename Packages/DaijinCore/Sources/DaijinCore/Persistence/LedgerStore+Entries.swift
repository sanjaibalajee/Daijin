import Foundation
import GRDB

/// The result of a change the user can reverse.
public struct LedgerChange: Sendable {
    public let entryID: LedgerEntry.ID
    public let undo: LedgerUndo
}

extension LedgerStore {
    // MARK: - Add

    public func add(_ draft: EntryDraft, now: Date = .now) async throws -> LedgerChange {
        try Self.validate(amount: draft.amount)
        let id = LedgerEntry.ID.make()
        let counterpartID = LedgerEntry.ID.make()
        let undo = try await mutate(scope: { _ in UndoScope(entryIDs: [id, counterpartID]) }) { db in
            try Self.insert(draft, id: id, counterpartID: counterpartID, now: now, db)
        }
        return LedgerChange(entryID: id, undo: undo)
    }

    private static func insert(
        _ draft: EntryDraft,
        id: LedgerEntry.ID,
        counterpartID: LedgerEntry.ID,
        now: Date,
        _ db: Database
    ) throws {
        guard let account = try Account.fetchOne(db, key: draft.accountID) else { throw LedgerError.accountNotFound }

        if draft.kind.isMovement {
            try insertMovement(draft, account: account, id: id, counterpartID: counterpartID, now: now, db)
            return
        }

        let name = merchantName(for: draft)
        let merchant = MerchantIdentity(name: draft.merchantName)
        let decision = try category(for: draft, merchant: merchant, db)
        let entry = LedgerEntry(
            id: id,
            accountID: account.id,
            kind: draft.kind,
            lifecycle: .confirmed,
            amount: signedAmount(for: draft),
            merchantName: name,
            merchantKey: merchant.key,
            categoryID: decision.categoryID,
            categorySource: decision.source,
            paymentMethod: draft.paymentMethod,
            note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
            occurredAt: draft.occurredAt,
            createdAt: now
        )
        try entry.insert(db)
        try manualObservation(for: entry, now: now).insert(db)
        if decision.source == .explicit {
            try EntryOverride(entryID: id, field: .category, createdAt: now).insert(db)
        }
        if [.purchase, .refund].contains(entry.kind) { try askAboutReported(entry, now: now, db) }
    }

    /// What the user types may be here already, reported by a source. The nearest
    /// one that could be it is asked about, as when the report comes second.
    private static func askAboutReported(_ typed: LedgerEntry, now: Date, _ db: Database) throws {
        let day: TimeInterval = 86_400
        let reported = try LedgerEntry
            .filter(Column("accountID") == typed.accountID && Column("id") != typed.id)
            .filter(!["failed", "scheduled"].contains(Column("lifecycle")))
            .filter((typed.occurredAt - 3 * day...typed.occurredAt + 5 * day).contains(Column("occurredAt")))
            .order(Column("occurredAt"), Column("id"))
            .fetchAll(db)
            .filter { entry in
                let evidence = try evidence(db, for: entry.id)
                guard !entry.kind.isMovement, evidence.contains(where: { $0.source != .manual }),
                      Self.reported(typed.amount, by: entry, evidence) else { return false }
                // A statement gives the day a payment was posted.
                return isPostedOnly(evidence)
                    ? (-2...4).contains(BankDate.days(from: typed.occurredAt, to: entry.occurredAt))
                    : abs(entry.occurredAt.timeIntervalSince(typed.occurredAt)) <= day
            }
        if let nearest = nearest(to: typed.occurredAt, of: reported) {
            try ask(whether: nearest.id, is: typed.id, now: now, db)
        }
    }

    private static func insertMovement(
        _ draft: EntryDraft,
        account: Account,
        id: LedgerEntry.ID,
        counterpartID: LedgerEntry.ID,
        now: Date,
        _ db: Database
    ) throws {
        let counterpart = try draft.counterpartAccountID.map { id in
            guard let account = try Account.fetchOne(db, key: id) else { throw LedgerError.accountNotFound }
            return account
        }
        if let counterpart, counterpart.id == account.id { throw LedgerError.transferNeedsTwoAccounts }

        let isRepayment = draft.kind == .cardRepayment
        if isRepayment {
            guard account.kind == .creditCard else { throw LedgerError.repaymentNeedsCard }
        } else {
            guard counterpart != nil else { throw LedgerError.transferNeedsTwoAccounts }
        }

        // For a repayment the draft's account is the card, where money arrives.
        let source = isRepayment ? counterpart : account
        let destination = isRepayment ? account : counterpart
        let title = merchantName(for: draft, fallback: isRepayment ? "\(account.name) payment" : "Own transfer")

        func leg(_ legID: LedgerEntry.ID, account: Account, amount: Money) throws {
            let entry = LedgerEntry(
                id: legID,
                accountID: account.id,
                kind: draft.kind,
                lifecycle: .confirmed,
                amount: amount,
                merchantName: title,
                merchantKey: "",
                paymentMethod: draft.paymentMethod,
                note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
                occurredAt: draft.occurredAt,
                createdAt: now
            )
            try entry.insert(db)
            try manualObservation(for: entry, now: now).insert(db)
        }

        let outgoing = Money.inr(paise: -draft.amount.minorUnits)
        switch (source, destination) {
        case (let source?, let destination?):
            // The visible leg is the one leaving, and it carries the returned id.
            try leg(id, account: source, amount: outgoing)
            try leg(counterpartID, account: destination, amount: draft.amount)
            try EntryLink(kind: .transferCounterpart, from: id, to: counterpartID, state: .accepted, createdAt: now)
                .insert(db)
        case (nil, let destination?):
            try leg(id, account: destination, amount: draft.amount)
        default:
            throw LedgerError.transferNeedsTwoAccounts
        }
    }

    // MARK: - Edit

    /// Applies an edit and remembers each changed field as a user decision.
    /// Linked transfers keep their accounts and kind; both sides move together.
    public func update(_ id: LedgerEntry.ID, with draft: EntryDraft, now: Date = .now) async throws -> LedgerChange {
        try Self.validate(amount: draft.amount)
        let undo = try await mutate(scope: { db in
            let ids = try Self.withCounterparts(db, id)
            // On another account the whole of what was paid is looked up as well.
            let amounts = try Set([draft.amount.magnitude] + Self.evidence(db, for: id).map(\.amount.magnitude))
            return UndoScope(entryIDs: try amounts.reduce(into: Self.reversalPartners(of: Array(ids), db).union(ids)) {
                try $0.formUnion(Self.reversalPartners(ofAmount: $1, on: draft.accountID, db))
            })
        }) { db in
            guard let existing = try LedgerEntry.fetchOne(db, key: id) else { throw LedgerError.entryNotFound }
            if existing.kind.isMovement {
                try Self.updateMovement(existing, with: draft, now: now, db)
            } else {
                let before = try Self.returnKeys(of: existing, db)
                try Self.updateEntry(existing, with: draft, now: now, db)
                // Money that came back follows the payment to its new amount or
                // account.
                if existing.amountMinor < 0, let edited = try LedgerEntry.fetchOne(db, key: id) {
                    try Self.settleReversals(before.union(Self.returnKeys(of: edited, db)), now: now, db)
                }
            }
        }
        return LedgerChange(entryID: id, undo: undo)
    }

    private static func updateMovement(_ existing: LedgerEntry, with draft: EntryDraft, now: Date, _ db: Database) throws {
        guard draft.kind == existing.kind else { throw LedgerError.unsupportedEdit }
        for legID in try withCounterparts(db, existing.id) {
            guard var leg = try LedgerEntry.fetchOne(db, key: legID) else { continue }
            leg.amountMinor = leg.amountMinor < 0 ? -draft.amount.minorUnits : draft.amount.minorUnits
            leg.occurredAt = draft.occurredAt
            leg.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
            leg.merchantName = merchantName(for: draft, fallback: leg.merchantName)
            leg.updatedAt = now
            try leg.update(db)
            for field in [EntryOverride.Field.amount, .date] {
                try EntryOverride(entryID: legID, field: field, createdAt: now).insert(db)
            }
        }
    }

    private static func updateEntry(_ existing: LedgerEntry, with draft: EntryDraft, now: Date, _ db: Database) throws {
        guard !draft.kind.isMovement else { throw LedgerError.unsupportedEdit }
        guard try Account.exists(db, key: draft.accountID) else { throw LedgerError.accountNotFound }

        let merchant = MerchantIdentity(name: draft.merchantName)
        var edited = existing
        edited.kind = draft.kind
        edited.amountMinor = signedAmount(for: draft).minorUnits
        if existing.currencyCode != draft.amount.currencyCode {
            // The user supplied what a foreign purchase cost in rupees.
            edited.originalAmountMinor = existing.amountMinor
            edited.originalCurrencyCode = existing.currencyCode
            edited.currencyCode = draft.amount.currencyCode
        }
        edited.merchantName = merchantName(for: draft)
        // An unchanged placeholder such as "Cash purchase" stays unnamed.
        let isNameUnchanged = edited.merchantName == existing.merchantName
        edited.merchantKey = isNameUnchanged ? existing.merchantKey : merchant.key
        edited.accountID = draft.accountID
        edited.paymentMethod = draft.paymentMethod
        edited.occurredAt = draft.occurredAt
        edited.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.updatedAt = now

        if !draft.kind.isCategorizable {
            edited.categoryID = nil
            edited.categorySource = nil
        } else if draft.categoryID != existing.categoryID || (draft.isCategoryChosen && draft.categoryID != nil) {
            let decision = try category(for: draft, merchant: merchant, db)
            edited.categoryID = decision.categoryID
            edited.categorySource = decision.source
        } else if edited.merchantKey != existing.merchantKey, existing.categorySource != .explicit {
            let decision = try CategoryResolver.decide(db, for: merchant)
            edited.categoryID = decision.categoryID
            edited.categorySource = decision.source
        }
        try edited.update(db)

        if edited.categorySource != .explicit {
            try EntryOverride.deleteOne(db, key: ["entryID": edited.id, "field": EntryOverride.Field.category.rawValue])
        }
        let changedFields: [(EntryOverride.Field, Bool)] = [
            (.kind, edited.kind != existing.kind),
            (.amount, edited.amount != existing.amount),
            (.merchant, edited.merchantName != existing.merchantName),
            (.account, edited.accountID != existing.accountID),
            (.date, edited.occurredAt != existing.occurredAt),
            (.category, edited.categorySource == .explicit
                && (edited.categoryID != existing.categoryID || existing.categorySource != .explicit)),
        ]
        for (field, changed) in changedFields where changed {
            try EntryOverride(entryID: edited.id, field: field, createdAt: now).insert(db)
        }
    }

    // MARK: - Delete

    /// Deletes an entry and its evidence. Both sides of a transfer go together.
    public func delete(_ id: LedgerEntry.ID, now: Date = .now) async throws -> LedgerChange {
        let undo = try await mutate(scope: { db in
            let ids = try Self.withCounterparts(db, id)
            return UndoScope(entryIDs: try Self.reversalPartners(of: Array(ids), db).union(ids))
        }) { db in
            guard try LedgerEntry.exists(db, key: id) else { throw LedgerError.entryNotFound }
            for legID in try Self.withCounterparts(db, id) {
                guard let leg = try LedgerEntry.fetchOne(db, key: legID) else { continue }
                let evidence = try Self.evidence(db, for: legID), keys = try Self.returnKeys(of: leg, db)
                try Self.rememberDeletion(of: leg, evidence, now: now, db)
                try leg.delete(db)
                try Self.reopenPayments(returnedBy: evidence, on: leg.accountID, now: now, db)
                // Nothing is left to take money back off.
                try Self.settleReversals(keys, now: now, db)
            }
        }
        return LedgerChange(entryID: id, undo: undo)
    }

    // MARK: - Shared pieces

    /// The entry plus the other side of a linked transfer, if any.
    static func withCounterparts(_ db: Database, _ id: LedgerEntry.ID) throws -> Set<LedgerEntry.ID> {
        let links = try EntryLink
            .filter(Column("kind") == EntryLink.Kind.transferCounterpart.rawValue)
            .filter(Column("fromEntryID") == id || Column("toEntryID") == id)
            .fetchAll(db)
        return links.reduce(into: [id]) { ids, link in
            ids.insert(link.fromEntryID)
            ids.insert(link.toEntryID)
        }
    }

    private static func signedAmount(for draft: EntryDraft) -> Money {
        switch draft.kind {
        case .refund, .income: draft.amount
        case .purchase, .fee, .unresolved, .cardRepayment, .ownTransfer: .inr(paise: -draft.amount.minorUnits)
        }
    }

    private static func merchantName(for draft: EntryDraft, fallback: String? = nil) -> String {
        let trimmed = draft.merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return fallback ?? EntryDraft.placeholderName(kind: draft.kind, paymentMethod: draft.paymentMethod)
    }

    private static func category(
        for draft: EntryDraft,
        merchant: MerchantIdentity,
        _ db: Database
    ) throws -> CategoryResolver.Decision {
        guard draft.kind.isCategorizable else { return .init(categoryID: nil, source: nil) }
        if let chosen = draft.categoryID { return .init(categoryID: chosen, source: .explicit) }
        return try CategoryResolver.decide(db, for: merchant)
    }

    static func manualObservation(for entry: LedgerEntry, now: Date) -> PaymentObservation {
        PaymentObservation(
            entryID: entry.id,
            source: .manual,
            transport: .inApp,
            sourceScope: "this-device",
            sourceItemID: entry.id.rawValue,
            amount: entry.amount,
            merchantText: entry.merchantName,
            status: .confirmed,
            eventAt: entry.occurredAt,
            receivedAt: now,
            parserVersion: "manual-1",
            matchReason: "You added this"
        )
    }
}
