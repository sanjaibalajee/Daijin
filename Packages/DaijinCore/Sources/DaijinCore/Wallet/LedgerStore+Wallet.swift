import Foundation
import GRDB

/// A payment that can't be counted because its amount is missing or unclear.
public struct PaymentDraft: Hashable, Codable, Sendable, FetchableRecord, PersistableRecord, Identifiable {
    public static let databaseTableName = "paymentDraft"

    public var source: PaymentObservation.Source
    public var sourceScope: String
    public var sourceItemID: String
    public var accountID: Account.ID?
    public var merchantText: String
    public var eventAt: Date
    public var receivedAt: Date
    public var parserVersion: String

    public var id: String { sourceItemID }
}

extension LedgerStore {
    /// There is one Wallet: the one on this iPhone.
    static let walletScope = "this-iphone"
    /// Messages handed over by the automation on this iPhone.
    static let messageScope = "this-iphone"

    /// Turns Apple Pay on for one card, or moves it to another from now on.
    @discardableResult
    public func connectWallet(to accountID: Account.ID, now: Date = .now) async throws -> SourceConnection {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in
            guard let account = try Account.fetchOne(db, key: accountID), account.kind != .cash else {
                throw LedgerError.accountNotFound
            }
            var connection = try SourceConnection.fetchOne(db, key: SourceChannel.wallet.rawValue) ?? SourceConnection(
                channel: .wallet, sourceScope: Self.walletScope, label: "Apple Pay", sessionID: UUID().uuidString,
                hasImported: true, connectedAt: now
            )
            connection.accountID = accountID
            try connection.save(db)
            return connection
        }
    }

    // MARK: - Taking taps in

    /// Adds every waiting tap, removing each file only once the ledger has it.
    @discardableResult
    public func importTaps(from inbox: WalletInbox, now: Date = .now) async throws -> Int {
        let waiting = try inbox.waiting()
        for item in waiting {
            try await record(item.tap, now: now)
            try inbox.remove(item)
        }
        return waiting.count
    }

    /// Files one tap: a provisional purchase, or a draft when the amount is
    /// unclear. Refused while Apple Pay is off, so a late write can't bring back
    /// what the user just removed.
    @discardableResult
    func record(_ tap: WalletTap, now: Date = .now) async throws -> IngestOutcome {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in
            guard var connection = try SourceConnection.fetchOne(db, key: SourceChannel.wallet.rawValue) else {
                throw LedgerError.sourceSessionEnded
            }
            // The card chosen when the tap was made. If that account is gone the
            // tap waits for an answer, and never moves to another card by itself.
            let account = try (tap.accountID ?? connection.accountID).flatMap { try Account.fetchOne(db, key: $0) }
            let outcome = if let amount = tap.amount {
                try self.ingest(tap.candidate(amount: amount, account: account), now: now, db)
            } else {
                try Self.keep(PaymentDraft(
                    source: .wallet, sourceScope: Self.walletScope, sourceItemID: tap.id, accountID: account?.id,
                    merchantText: tap.merchantText, eventAt: tap.eventAt, receivedAt: tap.receivedAt, parserVersion: WalletTap.version
                ), now: now, db)
            }
            connection.lastSuccessAt = max(tap.receivedAt, connection.lastSuccessAt ?? tap.receivedAt)
            try connection.update(db)
            return outcome
        }
    }

    // MARK: - Drafts

    static func keep(_ draft: PaymentDraft, now: Date, _ db: Database) throws -> IngestOutcome {
        let key = ["source": draft.source.rawValue, "sourceScope": draft.sourceScope, "sourceItemID": draft.sourceItemID]
        guard try !SourceItem.exists(db, key: key) else { return .replay }
        try draft.insert(db)
        try SourceItem(
            source: draft.source, sourceScope: draft.sourceScope, sourceItemID: draft.sourceItemID,
            outcome: IngestOutcome.needsAmount.code, parserVersion: draft.parserVersion, processedAt: now
        ).insert(db)
        return .needsAmount
    }

    /// Files a draft with the amount the user gave. A tap still waits for the bank
    /// like any other. Either joins a report that is already here.
    @discardableResult
    public func complete(
        _ draft: PaymentDraft,
        amount: Money,
        merchant: String,
        accountID: Account.ID,
        isRefund: Bool = false,
        now: Date = .now
    ) async throws -> IngestOutcome {
        try Self.validate(amount: amount)
        return try await writer.write { db in
            guard try draft.delete(db) else { throw LedgerError.entryNotFound }
            guard let account = try Account.fetchOne(db, key: accountID) else { throw LedgerError.accountNotFound }
            let isTap = draft.isFromWallet
            let candidate = ObservationCandidate(
                source: draft.source, transport: draft.source == .email ? .localMail : .shortcut, sourceScope: draft.sourceScope, sourceItemID: draft.sourceItemID,
                accountID: accountID, kind: isRefund ? .refund : .purchase, paymentMethod: isTap ? .applePay : account.kind == .creditCard ? .card : .bankTransfer,
                amount: .inr(paise: isRefund ? amount.minorUnits : -amount.minorUnits),
                merchantText: MerchantText.clean(merchant), status: isTap ? .provisional : .confirmed,
                eventAt: draft.eventAt, isEventTimeExact: draft.source == .wallet, receivedAt: draft.receivedAt, parserVersion: draft.parserVersion
            )
            // A card the user picked is no guess, so no other card's report moves it.
            let isPicked = accountID != draft.accountID
            let outcome = try Self.settle(candidate, accountID: accountID, isAccountCertain: isPicked, now: now, db)
            try Self.remember(candidate, outcome: outcome.code, now: now, db)
            // Only the user knows this amount, so it stays theirs. On an entry that
            // was here already, another source said what it cost.
            if let id = outcome.entryID, try Self.evidence(db, for: id).count == 1 {
                for field in isPicked ? [EntryOverride.Field.amount, .account] : [.amount] {
                    try EntryOverride(entryID: id, field: field, createdAt: now).insert(db)
                }
            }
            return outcome
        }
    }

    /// Drops a draft that wasn't a purchase. The item stays known.
    public func discard(_ draft: PaymentDraft) async throws {
        _ = try await writer.write { db in try draft.delete(db) }
    }
}

/// Runs a pretend tap the whole way: read, saved to a file, added to a ledger.
/// The folder and the ledger are its own, and both are gone afterwards.
public enum WalletSample {
    /// Returns `nil` when the tap was saved but a locked iPhone keeps it sealed.
    /// Throws when it wasn't saved.
    public static func run(in directory: URL, now: Date = .now) async throws -> EntryRow? {
        defer { try? FileManager.default.removeItem(at: directory) }
        let card = Account(name: "Sample card", kind: .creditCard, createdAt: now)
        let store = try LedgerStore.inMemory(now: now)
        try await store.saveAccount(card)
        try await store.connectWallet(to: card.id, now: now)

        let inbox = WalletInbox(directory: directory)
        try inbox.turnOn(for: card.id)
        try inbox.save {
            WalletTap(amountText: "₹425.00", merchantText: "Sample Cafe", cardLabel: nil, time: nil, receivedAt: now, accountID: $0)
        }
        try await store.importTaps(from: inbox, now: now)
        return try await store.awaitingRows(matching: LedgerFilter(interval: DateInterval(start: now - 60, end: now + 60))).first
    }
}
