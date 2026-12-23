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

    /// Turns Apple Pay on for one card, or moves it to another from now on.
    @discardableResult
    public func connectWallet(to accountID: Account.ID, now: Date = .now) async throws -> SourceConnection {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in
            guard let account = try Account.fetchOne(db, key: accountID), account.kind != .cash else {
                throw LedgerError.accountNotFound
            }
            var connection = try SourceConnection.fetchOne(db, key: PaymentObservation.Source.wallet.rawValue) ?? SourceConnection(
                source: .wallet, sourceScope: Self.walletScope, label: "Apple Pay", sessionID: UUID().uuidString,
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
            guard var connection = try SourceConnection.fetchOne(db, key: PaymentObservation.Source.wallet.rawValue) else {
                throw LedgerError.sourceSessionEnded
            }
            // The card chosen when the tap was made. If that account is gone the
            // tap waits for an answer, and never moves to another card by itself.
            let account = try (tap.accountID ?? connection.accountID).flatMap { try Account.fetchOne(db, key: $0) }
            let outcome = if let amount = tap.amount {
                try self.ingest(tap.candidate(amount: amount, account: account), now: now, db)
            } else {
                try Self.keepDraft(of: tap, accountID: account?.id, now: now, db)
            }
            connection.lastSuccessAt = max(tap.receivedAt, connection.lastSuccessAt ?? tap.receivedAt)
            try connection.update(db)
            return outcome
        }
    }

    // MARK: - Drafts

    private static func keepDraft(of tap: WalletTap, accountID: Account.ID?, now: Date, _ db: Database) throws -> IngestOutcome {
        let key = ["source": PaymentObservation.Source.wallet.rawValue, "sourceScope": walletScope, "sourceItemID": tap.id]
        guard try !SourceItem.exists(db, key: key) else { return .replay }
        try PaymentDraft(
            source: .wallet, sourceScope: walletScope, sourceItemID: tap.id, accountID: accountID,
            merchantText: tap.merchantText, eventAt: tap.eventAt, receivedAt: tap.receivedAt, parserVersion: WalletTap.version
        ).insert(db)
        try SourceItem(
            source: .wallet, sourceScope: walletScope, sourceItemID: tap.id,
            outcome: IngestOutcome.needsAmount.code, parserVersion: WalletTap.version, processedAt: now
        ).insert(db)
        return .needsAmount
    }

    /// Files a draft with the amount the user gave. It still waits for the bank
    /// like any other tap, or joins an alert that is already here.
    @discardableResult
    public func complete(
        _ draft: PaymentDraft,
        amount: Money,
        merchant: String,
        accountID: Account.ID,
        now: Date = .now
    ) async throws -> IngestOutcome {
        try Self.validate(amount: amount)
        return try await writer.write { db in
            guard try draft.delete(db) else { throw LedgerError.entryNotFound }
            guard try Account.exists(db, key: accountID) else { throw LedgerError.accountNotFound }
            let candidate = ObservationCandidate(
                source: draft.source, transport: .shortcut, sourceScope: draft.sourceScope, sourceItemID: draft.sourceItemID,
                accountID: accountID, paymentMethod: .applePay, amount: .inr(paise: -amount.minorUnits),
                merchantText: MerchantText.clean(merchant), status: .provisional,
                eventAt: draft.eventAt, receivedAt: draft.receivedAt, parserVersion: draft.parserVersion
            )
            let outcome = try Self.settle(candidate, accountID: accountID, now: now, db)
            try Self.remember(candidate, outcome: outcome.code, now: now, db)
            switch outcome {
            case .created(let id), .needsReview(let id):
                // Only the user knows this amount, so it stays theirs.
                try EntryOverride(entryID: id, field: .amount, createdAt: now).insert(db)
            default: break
            }
            return outcome
        }
    }

    /// Drops a draft that wasn't a purchase. The tap stays known.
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
        return try await store.awaitingRows(in: DateInterval(start: now - 60, end: now + 60)).first
    }
}
