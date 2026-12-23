import Foundation
import GRDB

/// Proof that a write belongs to the mailbox session that is still current.
public struct SourceSession: Hashable, Sendable {
    public let source: PaymentObservation.Source
    public let sourceScope: String
    let sessionID: String
}

extension SourceConnection {
    public var session: SourceSession {
        SourceSession(source: source, sourceScope: sourceScope, sessionID: sessionID)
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
        _ source: PaymentObservation.Source,
        scope: String,
        label: String,
        now: Date = .now
    ) async throws -> SourceConnection {
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        return try await writer.write { db in
            if var existing = try SourceConnection.fetchOne(db, key: source.rawValue) {
                guard existing.sourceScope == scope else { throw LedgerError.anotherSourceConnected }
                existing.label = label
                existing.sessionID = UUID().uuidString
                existing.problem = nil
                try existing.update(db)
                return existing
            }
            let connection = SourceConnection(
                source: source, sourceScope: scope, label: label, sessionID: UUID().uuidString,
                hasImported: false, connectedAt: now
            )
            try connection.insert(db)
            return connection
        }
    }

    public func sourceConnection(_ source: PaymentObservation.Source) async throws -> SourceConnection? {
        try await writer.read { db in try SourceConnection.fetchOne(db, key: source.rawValue) }
    }

    /// Starts a run. Any earlier run for this mailbox can no longer write.
    func beginSourceSession(_ source: PaymentObservation.Source, scope: String) async throws -> SourceConnection {
        try await writer.write { db in
            guard var connection = try SourceConnection.fetchOne(db, key: source.rawValue), connection.sourceScope == scope else {
                throw LedgerError.sourceSessionEnded
            }
            connection.sessionID = UUID().uuidString
            try connection.update(db)
            return connection
        }
    }

    /// Ends the current session at once. Work still under way can't write, and
    /// the saved checkpoint lets a later import continue.
    public func endSourceSession(_ source: PaymentObservation.Source) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "UPDATE sourceConnection SET sessionID = ? WHERE source = ?",
                arguments: [UUID().uuidString, source.rawValue]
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
            let connection = try SourceConnection.fetchOne(db, key: session.source.rawValue),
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

    /// Alerts an earlier parser gave up on or took for something else.
    func unreadableItems(session: SourceSession, olderThan parserVersion: String) async throws -> [String] {
        try await writer.read { db in
            try SourceItem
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
            try connection.update(db)
            return outcomes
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
        return try await writer.write { db in
            guard try Account.exists(db, key: accountID) else { throw LedgerError.accountNotFound }
            try AccountBinding(
                source: source, sourceScope: scope, issuer: hint.issuer, instrument: hint.instrument,
                digits: hint.digits, accountID: accountID, createdAt: now
            ).save(db)

            let waiting = try HeldObservation
                .filter(Column("source") == source.rawValue && Column("sourceScope") == scope)
                .filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == hint.instrument.rawValue)
                .filter(Column("digits") == hint.digits)
                .fetchAll(db)
                .sorted { ($0.candidate.eventAt, $0.sourceItemID) < ($1.candidate.eventAt, $1.sourceItemID) }
            return try waiting.map { held in
                try held.delete(db)
                let outcome = try Self.settle(held.candidate, accountID: accountID, now: now, db)
                try Self.remember(held.candidate, outcome: outcome.code, now: now, db)
                return outcome
            }
        }
    }

    /// Drops payments from a card the user doesn't want to track. They stay
    /// known, so the next import doesn't bring them back.
    public func discardHeld(_ hint: AccountHint, in scope: String, of source: PaymentObservation.Source) async throws {
        try await writer.write { db in
            _ = try HeldObservation
                .filter(Column("source") == source.rawValue && Column("sourceScope") == scope)
                .filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == hint.instrument.rawValue)
                .filter(Column("digits") == hint.digits)
                .deleteAll(db)
        }
    }

    /// The account a hint would be filed under today, without changing anything.
    public func account(for hint: AccountHint, in scope: String, of source: PaymentObservation.Source) async throws -> Account.ID? {
        try await writer.read { db in
            try AccountBinding
                .filter(Column("source") == source.rawValue && Column("sourceScope") == scope)
                .filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == hint.instrument.rawValue)
                .filter(Column("digits") == hint.digits)
                .fetchOne(db)?.accountID ?? Self.accountNamed(by: hint, db)
        }
    }

    // MARK: - Status

    /// Whether a mailbox is connected or left anything behind.
    func holdsMail() async throws -> Bool {
        try await writer.read { db in
            try Bool.fetchOne(db, sql: """
                SELECT EXISTS (SELECT 1 FROM sourceConnection WHERE source = 'email')
                    OR EXISTS (SELECT 1 FROM observation WHERE source = 'email')
                    OR EXISTS (SELECT 1 FROM heldObservation WHERE source = 'email')
                    OR EXISTS (SELECT 1 FROM sourceItem WHERE source = 'email')
                """) ?? false
        }
    }

    public func sourceSummary(_ source: PaymentObservation.Source) async throws -> SourceSummary? {
        try await writer.read { db in
            guard let connection = try SourceConnection.fetchOne(db, key: source.rawValue) else { return nil }
            let key: StatementArguments = [source.rawValue, connection.sourceScope]
            func count(_ sql: String) throws -> Int { try Int.fetchOne(db, sql: sql, arguments: key) ?? 0 }
            let items = "SELECT COUNT(*) FROM sourceItem WHERE source = ? AND sourceScope = ?"

            let isPayment = "outcome IN ('created', 'attached', 'review', 'held', 'draft')"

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
    public func disconnectSource(_ source: PaymentObservation.Source, removingEvidence: Bool, now: Date = .now) async throws {
        try await writer.write { db in
            guard let connection = try SourceConnection.fetchOne(db, key: source.rawValue) else { return }
            try connection.delete(db)
            guard removingEvidence else { return }

            let scope = connection.sourceScope
            let removed = try PaymentObservation
                .filter(Column("source") == source.rawValue && Column("sourceScope") == scope)
                .fetchAll(db)
            for table in ["observation", "heldObservation", "paymentDraft", "sourceItem", "accountBinding"] {
                try db.execute(
                    sql: "DELETE FROM \(table) WHERE source = ? AND sourceScope = ?",
                    arguments: [source.rawValue, scope]
                )
            }
            try Self.withdraw(removed, now: now, db)
        }
    }
}
