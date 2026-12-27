import Foundation
import GRDB

extension LedgerStore {
    /// Email handed over by the automation on this iPhone. Gmail's scopes are
    /// Google's account numbers, so the two can't be confused.
    static let mailScope = "this-iphone-mail"
    /// Wallet and a bank's app may both speak of one purchase, so they count as
    /// two witnesses.
    static let walletNoticeScope = "this-iphone-wallet-notices"
    static let bankNoticeScope = "this-iphone-bank-notices"
    /// Messages the user pasted and confirmed. They belong to no source that can
    /// be turned off, because the user added them.
    static let pasteScope = "pasted"

    /// Starts taking in what one kind of automation on this iPhone hands over.
    @discardableResult
    public func connectMessages(_ channel: SourceChannel, now: Date = .now) async throws -> SourceConnection {
        guard let scope = Self.messageScope(of: channel) else { throw LedgerError.sourceSessionEnded }
        return try await connectSource(channel, scope: scope, label: channel.name, now: now)
    }

    private static func messageScope(of channel: SourceChannel) -> String? {
        switch channel {
        case .sms: messageScope
        case .mail: mailScope
        case .walletNotice: walletNoticeScope
        case .bankNotice: bankNoticeScope
        case .wallet, .email: nil
        }
    }

    /// Adds every waiting message, removing each file only once the ledger has it.
    @discardableResult
    public func importMessages(from inbox: MessageInbox, now: Date = .now) async throws -> Int {
        let waiting = try inbox.waiting()
        for item in waiting {
            try await record(item.delivery, from: inbox.channel, now: now)
            try inbox.remove(item)
        }
        return waiting.count
    }

    /// Files one message: a payment, or a draft when it couldn't be read. Refused
    /// while its source is off, so a late write can't bring back what the user
    /// just removed.
    @discardableResult
    func record(_ delivery: BankDelivery, from channel: SourceChannel, now: Date = .now) async throws -> IngestOutcome {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        guard let scope = Self.messageScope(of: channel) else { throw LedgerError.sourceSessionEnded }
        return try await writer.write { db in
            guard var connection = try SourceConnection.fetchOne(db, key: channel.rawValue) else {
                throw LedgerError.sourceSessionEnded
            }
            let outcome: IngestOutcome
            if var candidate = delivery.payment {
                candidate.source = channel.source
                candidate.sourceScope = scope
                candidate.sourceItemID = delivery.id
                outcome = try self.ingest(candidate, now: now, db)
            } else if var bill = delivery.bill {
                bill.source = channel.source
                bill.sourceScope = scope
                bill.sourceItemID = delivery.id
                try Self.record(bill, now: now, db)
                outcome = .noted
            } else {
                outcome = try Self.keep(PaymentDraft(
                    source: channel.source, sourceScope: scope, sourceItemID: delivery.id, accountID: nil, merchantText: "",
                    eventAt: delivery.receivedAt, receivedAt: delivery.receivedAt, parserVersion: delivery.parserVersion
                ), now: now, db)
            }
            connection.hasImported = true
            connection.lastSuccessAt = max(delivery.receivedAt, connection.lastSuccessAt ?? delivery.receivedAt)
            try connection.update(db)
            return outcome
        }
    }

    // MARK: - Paste

    /// What adding a pasted message would do, without doing it.
    public func preview(_ pasted: ObservationCandidate, now: Date = .now) async throws -> PastePreview {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        let pasted = Self.withoutArrival(pasted)
        return try await writer.write { db in
            var preview = PastePreview(accountID: try Self.resolveAccount(for: pasted, db))
            guard let accountID = preview.accountID else { return preview }
            var known: EntryRow?
            try db.inSavepoint {
                if case .attached(let id) = try Self.settle(pasted, accountID: accountID, now: now, db) { known = try Self.rows(db, ids: [id]).first }
                return .rollback
            }
            preview.alreadyHere = known
            return preview
        }
    }

    /// Pasting says nothing about when a message arrived, and a time the user
    /// picked wasn't printed by the bank.
    private static func withoutArrival(_ pasted: ObservationCandidate) -> ObservationCandidate {
        var pasted = pasted
        if !pasted.isEventTimeExact { pasted.receivedAt = pasted.eventAt }
        return pasted
    }

    /// Adds a pasted message the user has seen and confirmed. The account they
    /// chose is remembered for its number.
    ///
    /// - Parameter asAnother: The user saw the purchase it resembles and says this
    ///   is a second one.
    @discardableResult
    public func add(
        _ pasted: ObservationCandidate, to accountID: Account.ID, asAnother: Bool = false, now: Date = .now
    ) async throws -> IngestOutcome {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        let pasted = Self.withoutArrival(pasted)
        return try await writer.write { db in
            guard try Account.exists(db, key: accountID) else { throw LedgerError.accountNotFound }
            if let hint = pasted.accountHint, try Self.resolveAccount(for: pasted, db) != accountID {
                try AccountBinding(
                    source: pasted.source, sourceScope: pasted.sourceScope, issuer: hint.issuer, instrument: hint.instrument,
                    digits: hint.digits, accountID: accountID, createdAt: now
                ).save(db)
            }
            var candidate = pasted
            candidate.accountID = accountID
            guard asAnother else { return try self.ingest(candidate, now: now, db) }
            guard try !Self.isKnown(candidate, db) else { return .replay }
            let outcome = IngestOutcome.created(try Self.insertEntry(for: candidate, accountID: accountID, now: now, db))
            try Self.remember(candidate, outcome: outcome.code, now: now, db)
            return outcome
        }
    }
}

public struct PastePreview: Sendable {
    /// `nil` when the user has to say which account paid.
    public var accountID: Account.ID?
    /// The payment this message is about, when Daijin already has it.
    public var alreadyHere: EntryRow?
}

/// Reads text the user pasted, an SMS or an email.
public enum BankPaste {
    /// The result has no check pending: the user is about to give it.
    public static func read(_ text: String, now: Date = .now) -> AlertReading {
        let id = UUID().uuidString
        var reading = BankMessageReader().read(BankMessage(text: text, sender: nil, receivedAt: now), id: id)
        // Emails use other words for the same thing, and only they say all of a bill.
        // A code or a failure is final.
        if [.ignored(.unreadable), .ignored(.notAPayment), .ignored(.statement)].contains(reading) {
            let mail = BankEmail(handedOver: text, sender: nil, subject: nil, id: id, scope: LedgerStore.pasteScope, receivedAt: now)
            switch BankEmailReader().read(mail) {
            case .payment(let candidate): reading = .payment(candidate)
            case .bill(let notice): return .bill(notice)
            case .ignored: break
            }
        }
        guard case .payment(var candidate) = reading else { return reading }
        candidate.transport = .paste
        candidate.sourceScope = LedgerStore.pasteScope
        candidate.needsCheck = false
        return .payment(candidate)
    }
}

/// Runs a pretend message the whole way: read, saved to a file, added to a
/// ledger. The folder and the ledger are its own, and both are gone afterwards.
public enum MessageSample {
    static let sms = "Spent INR 425 Axis Bank Card no. XX0000 %@ 13:05:22 IST SAMPLE CAFE Avl Limit: INR 88000"
    static let mail = "INR 425.00 spent on your Axis Bank Credit Card ending with 0000 at SAMPLE CAFE on %@, 13:05:22."

    /// Returns `nil` when the message was saved but a locked iPhone keeps it
    /// sealed. Throws when it wasn't saved.
    public static func run(_ channel: SourceChannel, in directory: URL, now: Date = .now) async throws -> EntryRow? {
        defer { try? FileManager.default.removeItem(at: directory) }
        let yesterday = now - 86_400
        let parts = BankDate.calendar.dateComponents([.day, .month, .year], from: yesterday)
        let day = String(format: "%02d-%02d-%04d", parts.day ?? 1, parts.month ?? 1, parts.year ?? 2000)
        let reading = switch channel {
        case .walletNotice:
            BankDelivery.notice(PaymentNotice(title: "Sample Cafe", body: "₹425.00\nAxis Bank •••• 0000", app: "Wallet", receivedAt: now), from: channel)
        case .bankNotice:
            BankDelivery.notice(PaymentNotice(title: "Axis Bank", body: String(format: sms, day), receivedAt: now), from: channel)
        case .mail, .email:
            BankDelivery.mail(String(format: mail, day), sender: "alerts@axisbank.com", subject: "Sample", receivedAt: now)
        case .sms, .wallet:
            BankDelivery.sms(String(format: sms, day), sender: nil, receivedAt: now)
        }
        guard case .keep(let delivery) = reading else { throw MessageInboxError.notSaved }

        let store = try LedgerStore.inMemory(now: now)
        try await store.saveAccount(Account(name: "Sample card", kind: .creditCard, issuer: .axis, lastFour: "0000", createdAt: now))
        try await store.connectMessages(channel, now: now)
        let inbox = MessageInbox(directory: directory, channel: channel)
        try inbox.turnOn()
        try inbox.save(delivery)
        try await store.importMessages(from: inbox, now: now)
        return try await store.awaitingRows(matching: LedgerFilter(interval: DateInterval(start: now - 3 * 86_400, end: now + 60))).first
    }
}
