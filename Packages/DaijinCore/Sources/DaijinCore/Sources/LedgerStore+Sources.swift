import Foundation
import GRDB

/// Proof that a write belongs to the mailbox session that is still current.
public struct SourceSession: Hashable, Sendable {
    public let channel: SourceChannel
    public let sourceScope: String
    public var source: PaymentObservation.Source { channel.source }
    let sessionID: String
}

extension SourceConnection {
    public var session: SourceSession {
        SourceSession(channel: channel, sourceScope: sourceScope, sessionID: sessionID)
    }
}

/// What a source has contributed so far, counted from the ledger itself.
public struct SourceSummary: Hashable, Sendable {
    public var connection: SourceConnection
    /// Items from a bank Daijin reads, payments or not.
    public var bankItems: Int
    /// Items that were payments, whatever became of them since.
    public var payments: Int
    /// The same, counted from the moment this source was turned on.
    public var sinceConnecting: Int
    /// Entries and unknown cards waiting in Review.
    public var toReview: Int
    /// Looked like payments, but no format fits yet.
    public var unreadable: Int
    public var bindings: [AccountBinding]
}

extension LedgerStore {
    // MARK: - Connection

    /// Binds this ledger to one mailbox. Reconnecting the same mailbox starts a
    /// new session and keeps its progress.
    @discardableResult
    public func connectSource(
        _ channel: SourceChannel,
        scope: String,
        label: String,
        now: Date = .now
    ) async throws -> SourceConnection {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in
            if var existing = try SourceConnection.fetchOne(db, key: channel.rawValue) {
                guard existing.sourceScope == scope else { throw LedgerError.anotherSourceConnected }
                existing.label = label
                existing.sessionID = UUID().uuidString
                existing.problem = nil
                try existing.update(db)
                return existing
            }
            let connection = SourceConnection(
                channel: channel, sourceScope: scope, label: label, sessionID: UUID().uuidString,
                hasImported: false, connectedAt: now
            )
            try connection.insert(db)
            return connection
        }
    }

    public func sourceConnection(_ channel: SourceChannel) async throws -> SourceConnection? {
        try await writer.read { db in try SourceConnection.fetchOne(db, key: channel.rawValue) }
    }

    /// Starts a run. Any earlier run for this mailbox can no longer write.
    func beginSourceSession(_ channel: SourceChannel, scope: String) async throws -> SourceConnection {
        try await writer.write { db in
            guard var connection = try SourceConnection.fetchOne(db, key: channel.rawValue), connection.sourceScope == scope else {
                throw LedgerError.sourceSessionEnded
            }
            connection.sessionID = UUID().uuidString
            try connection.update(db)
            return connection
        }
    }

    /// Ends the current session at once. Work still under way can't write, and
    /// the saved checkpoint lets a later import continue.
    public func endSourceSession(_ channel: SourceChannel) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "UPDATE sourceConnection SET sessionID = ? WHERE channel = ?",
                arguments: [UUID().uuidString, channel.rawValue]
            )
        }
    }

    public func recordProblem(_ problem: SourceProblem?, session: SourceSession) async throws {
        try await writer.write { db in
            var connection = try Self.connection(for: session, db)
            connection.problem = problem
            try connection.update(db)
        }
    }

    private static func connection(for session: SourceSession, _ db: Database) throws -> SourceConnection {
        guard
            let connection = try SourceConnection.fetchOne(db, key: session.channel.rawValue),
            connection.session == session
        else { throw LedgerError.sourceSessionEnded }
        return connection
    }

    // MARK: - Importing

    /// The items already dealt with. One that gave no payment, but might have been
    /// misjudged, is offered again once the parser has changed.
    public func knownItems(among ids: [String], session: SourceSession, parserVersion: String) async throws -> Set<String> {
        try await writer.read { db in
            try Set(SourceItem
                .filter(Column("source") == session.source.rawValue && Column("sourceScope") == session.sourceScope)
                .filter(ids.contains(Column("sourceItemID")))
                .fetchAll(db)
                .filter { !IgnoredReason.worthRetrying.contains($0.outcome) || $0.parserVersion == parserVersion }
                .map(\.sourceItemID))
        }
    }

    /// Alerts an earlier parser gave up on or took for something else, a hundred at
    /// a time, and those it read without their limit.
    func itemsToReadAgain(session: SourceSession, olderThan parserVersion: String) async throws -> [String] {
        try await writer.read { db in
            try Self.alertsWithoutFigures(source: session.source, scope: session.sourceScope, db) + SourceItem
                .filter(Column("source") == session.source.rawValue && Column("sourceScope") == session.sourceScope)
                .filter(IgnoredReason.worthRetrying.contains(Column("outcome")) && Column("parserVersion") != parserVersion)
                .order(Column("processedAt").desc)
                .limit(100)
                .fetchAll(db)
                .map(\.sourceItemID)
        }
    }

    /// Saves one page and its checkpoint together, or neither.
    @discardableResult
    public func commit(_ page: ObservationPage, session: SourceSession, now: Date = .now) async throws -> [IngestOutcome] {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in
            var connection = try Self.connection(for: session, db)
            let outcomes = try page.candidates.map { candidate in
                guard candidate.source == session.source, candidate.sourceScope == session.sourceScope else {
                    throw LedgerError.sourceSessionEnded
                }
                return try self.ingest(candidate, now: now, db)
            }
            for bill in page.bills {
                guard bill.source == session.source, bill.sourceScope == session.sourceScope else { throw LedgerError.sourceSessionEnded }
                try Self.record(bill, now: now, db)
            }
            for item in page.ignored {
                try SourceItem(
                    source: session.source, sourceScope: session.sourceScope, sourceItemID: item.sourceItemID,
                    outcome: item.reason.rawValue, parserVersion: item.parserVersion, processedAt: now
                ).save(db)
            }
            connection.hasImported = true
            connection.checkpoint = page.nextCheckpoint
            connection.problem = nil
            if let completed = page.completedThrough {
                connection.completedThrough = max(completed, connection.completedThrough ?? completed)
                // Not simply now: finishing an old import says nothing about since.
                connection.lastSuccessAt = max(min(completed, now), connection.lastSuccessAt ?? .distantPast)
            }
            if let from = page.coveredFrom { connection.coveredFrom = min(from, connection.coveredFrom ?? from) }
            try connection.update(db)
            return outcomes
        }
    }

    /// Whether nobody told of this payment before the report that ended so.
    func isFirstWord(_ candidate: ObservationCandidate, _ outcome: IngestOutcome) async throws -> Bool {
        switch outcome {
        case .created: return true
        case .attached, .needsAmount, .noted, .replay: return false
        case .needsReview(let id):
            // Either a new payment with a question about it, or one more report of
            // an old one. A new one that may be the same as another isn't sure to be new.
            return try await writer.read { db in
                let first = try PaymentObservation.fetchOne(db, sql: "SELECT * FROM observation WHERE entryID = ? ORDER BY rowid LIMIT 1", arguments: [id])
                guard let first, first.source == candidate.source, first.sourceScope == candidate.sourceScope,
                      first.sourceItemID == candidate.sourceItemID else { return false }
                return try EntryLink
                    .filter(Column("kind") == EntryLink.Kind.possibleDuplicate.rawValue && Column("toEntryID") == id)
                    .isEmpty(db)
            }
        case .needsAccount:
            // Its card is unknown, so it was compared with nothing. The same amount
            // from another source, moments apart, is taken for the same payment.
            return try await writer.read { db in
                let from = candidate.eventAt - CaptureWindow.length, until = candidate.eventAt + CaptureWindow.length
                let isFiled = try Bool.fetchOne(db, sql: """
                    SELECT EXISTS (
                        SELECT 1 FROM observation
                        WHERE amountMinor = ? AND currencyCode = ? AND eventAt BETWEEN ? AND ? AND NOT (source = ? AND sourceScope = ?)
                    )
                    """, arguments: [
                        candidate.amount.minorUnits, candidate.amount.currencyCode, from, until, candidate.source.rawValue, candidate.sourceScope,
                    ]) ?? false
                guard !isFiled else { return false }
                return try !HeldObservation.fetchAll(db).contains {
                    ($0.source != candidate.source || $0.sourceScope != candidate.sourceScope)
                        && $0.candidate.amount == candidate.amount && (from...until).contains($0.candidate.eventAt)
                }
            }
        }
    }

    // MARK: - Accounts

    /// Payments waiting for the user to say which account a number belongs to.
    public func heldObservations() async throws -> [HeldObservation] {
        try await writer.read { db in try HeldObservation.fetchAll(db) }
    }

    /// Remembers whose card this is and files everything that waited for it.
    @discardableResult
    public func bind(
        _ hint: AccountHint,
        in scope: String,
        of source: PaymentObservation.Source,
        to accountID: Account.ID,
        now: Date = .now
    ) async throws -> [IngestOutcome] {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in try Self.bind(hint, in: scope, of: source, to: accountID, now: now, db) }
    }

    @discardableResult
    static func bind(
        _ hint: AccountHint, in scope: String, of source: PaymentObservation.Source, to accountID: Account.ID, now: Date, _ db: Database
    ) throws -> [IngestOutcome] {
        guard try Account.exists(db, key: accountID) else { throw LedgerError.accountNotFound }
        try AccountBinding(
            source: source, sourceScope: scope, issuer: hint.issuer, instrument: hint.instrument,
            digits: hint.digits, accountID: accountID, createdAt: now
        ).save(db)
        // Whatever was taken back before, now there is an answer.
        try RefusedAccount.naming(hint).deleteAll(db)

        // The same number seen elsewhere is the same card, unless the user said
        // otherwise there. Nobody is asked twice.
        let waiting = try HeldObservation
            .filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == hint.instrument.rawValue)
            .filter(Column("digits") == hint.digits)
            .fetchAll(db)
            .filter { held in
                if held.source == source, held.sourceScope == scope { return true }
                return try hint.namesOneNumber && resolveAccount(for: held.candidate, db) == accountID
            }
            .sorted { ($0.candidate.eventAt, $0.sourceItemID) < ($1.candidate.eventAt, $1.sourceItemID) }
        let outcomes = try waiting.map { held in
            try held.delete(db)
            try keepBinding(of: held.candidate, to: accountID, now: now, db)
            let outcome = try file(held.candidate, under: accountID, now: now, db)
            try remember(held.candidate, outcome: outcome.code, now: now, db)
            return outcome
        }
        try assignBills(db)
        return outcomes
    }

    /// Drops payments from a card the user doesn't want to track. They stay
    /// known, so the next import doesn't bring them back.
    public func discardHeld(_ hint: AccountHint, in scope: String, of source: PaymentObservation.Source) async throws {
        try await writer.write { db in
            let held = try HeldObservation
                .filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == hint.instrument.rawValue)
                .filter(Column("digits") == hint.digits)
                .fetchAll(db)
            // Everything the one question was about.
            for item in held where item.source == source && item.sourceScope == scope
                || Self.sharesAnswers(hint, in: scope, of: source, with: item.sourceScope, of: item.source) {
                try item.delete(db)
            }
        }
    }

    /// The account a hint would be filed under today, without changing anything.
    public func account(for hint: AccountHint, in scope: String, of source: PaymentObservation.Source) async throws -> Account.ID? {
        try await writer.read { db in
            try Self.boundAccount(for: hint, in: scope, of: source, db) ?? Self.accountNamed(by: hint, db)
        }
    }

    // MARK: - Status

    /// Whether a mailbox is connected or left anything behind.
    func holdsMail() async throws -> Bool {
        try await writer.read { db in
            try Bool.fetchOne(db, sql: """
                SELECT EXISTS (SELECT 1 FROM sourceConnection WHERE channel IN ('email', 'mail'))
                    OR EXISTS (SELECT 1 FROM observation WHERE source = 'email')
                    OR EXISTS (SELECT 1 FROM heldObservation WHERE source = 'email')
                    OR EXISTS (SELECT 1 FROM sourceItem WHERE source = 'email')
                """) ?? false
        }
    }

    public func sourceSummary(_ channel: SourceChannel) async throws -> SourceSummary? {
        try await writer.read { db in
            guard let connection = try SourceConnection.fetchOne(db, key: channel.rawValue) else { return nil }
            let source = channel.source
            let key: StatementArguments = [source.rawValue, connection.sourceScope]
            func count(_ sql: String) throws -> Int { try Int.fetchOne(db, sql: sql, arguments: key) ?? 0 }
            let items = "SELECT COUNT(*) FROM sourceItem WHERE source = ? AND sourceScope = ?"

            let isPayment = "outcome IN ('created', 'attached', 'review', 'held', 'draft', 'deleted')"

            let checks = try count("""
                SELECT COUNT(DISTINCT o.entryID) FROM observation o
                WHERE o.source = ? AND o.sourceScope = ? AND (o.needsCheck OR EXISTS (
                    SELECT 1 FROM entryLink l
                    WHERE \(Self.isOpenDuplicate) AND o.entryID IN (l.fromEntryID, l.toEntryID)
                ))
                """)
            let held = try count("SELECT COUNT(*) FROM heldObservation WHERE source = ? AND sourceScope = ?")
            let drafts = try count("SELECT COUNT(*) FROM paymentDraft WHERE source = ? AND sourceScope = ?")
            return SourceSummary(
                connection: connection,
                bankItems: try count("\(items) AND outcome NOT IN ('unrelated', 'gone')"),
                payments: try count("\(items) AND \(isPayment)"),
                sinceConnecting: try SourceItem
                    .filter(Column("source") == source.rawValue && Column("sourceScope") == connection.sourceScope)
                    .filter(Column("processedAt") >= connection.connectedAt)
                    .filter(sql: isPayment)
                    .fetchCount(db),
                toReview: checks + held + drafts,
                unreadable: try count("\(items) AND outcome = 'unreadable'"),
                bindings: try AccountBinding
                    .filter(Column("source") == source.rawValue && Column("sourceScope") == connection.sourceScope)
                    .order(Column("issuer"), Column("instrument"), Column("digits"))
                    .fetchAll(db)
            )
        }
    }

    // MARK: - Disconnect

    /// Forgets the mailbox. With `removingEvidence`, also removes what it
    /// contributed: an entry survives if anything else vouches for it.
    public func disconnectSource(_ channel: SourceChannel, removingEvidence: Bool, now: Date = .now) async throws {
        try await writer.write { db in
            guard let connection = try SourceConnection.fetchOne(db, key: channel.rawValue) else { return }
            try connection.delete(db)
            if channel == .wallet, let card = connection.accountID { try Self.keepNoticesOn(card, now: now, db) }
            guard removingEvidence else { return }

            let scope = connection.sourceScope, source = connection.source
            let paid = try Self.paidBills(db)
            let removed = try PaymentObservation
                .filter(Column("source") == source.rawValue && Column("sourceScope") == scope)
                .fetchAll(db)
            for table in ["observation", "heldObservation", "paymentDraft", "sourceItem", "accountBinding", "cardSnapshot", "cardBillSource", "deletedPayment"] {
                try db.execute(
                    sql: "DELETE FROM \(table) WHERE source = ? AND sourceScope = ?",
                    arguments: [source.rawValue, scope]
                )
            }
            // Bills and limits the user agreed to are theirs.
            try db.execute(sql: "DELETE FROM cardBill WHERE state <> 'confirmed' AND id NOT IN (SELECT billID FROM cardBillSource)")
            try Self.withdraw(removed, now: now, db)
            // Unless what paid one has just gone. It would ask to be paid again.
            for bill in try paid.subtracting(Self.paidBills(db)) { try CardBill.deleteOne(db, key: bill) }
        }
    }

    /// Wallet's notifications often name no card and went by the one chosen for
    /// taps. They stay on it when taps are turned off.
    private static func keepNoticesOn(_ card: Account.ID, now: Date, _ db: Database) throws {
        guard try SourceConnection.exists(db, key: SourceChannel.walletNotice.rawValue),
              let account = try Account.fetchOne(db, key: card), !account.isArchived else { return }
        for issuer in Set([.other, account.issuer ?? .other]) {
            for instrument in [AccountHint.Instrument.card, .debitCard] {
                try AccountBinding(
                    source: .notification, sourceScope: walletNoticeScope, issuer: issuer, instrument: instrument, digits: "",
                    accountID: card, createdAt: now
                ).save(db)
            }
        }
    }
}
