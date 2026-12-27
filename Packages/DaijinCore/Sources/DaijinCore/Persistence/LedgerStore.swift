import Foundation
import GRDB
import Synchronization

/// One ledger backed by one SQLite file. The personal ledger and the demo are
/// separate `LedgerStore`s over separate files, so no query can mix them.
public final class LedgerStore: Sendable {
    public let kind: LedgerKind
    let writer: any DatabaseWriter
    /// See `pastLines(_:in:)`.
    let pastSpending = Mutex<PastSpending?>(nil)

    /// Opens or creates the ledger at `url`. Refuses a file of another kind.
    public convenience init(url: URL, kind: LedgerKind, now: Date = .now) throws {
        try self.init(
            writer: DatabaseQueue(path: url.path(percentEncoded: false), configuration: Self.configuration),
            kind: kind,
            now: now
        )
    }

    /// A ledger that lives in memory, for tests and previews.
    public static func inMemory(kind: LedgerKind = .personal, now: Date = .now) throws -> LedgerStore {
        try LedgerStore(writer: DatabaseQueue(configuration: configuration), kind: kind, now: now)
    }

    private init(writer: any DatabaseWriter, kind: LedgerKind, now: Date) throws {
        self.writer = writer
        self.kind = kind
        try LedgerSchema.migrator.migrate(writer)
        try writer.write { db in
            if let info = try LedgerInfo.fetchOne(db) {
                guard info.kind == kind else { throw LedgerError.wrongLedgerKind }
            } else {
                try LedgerInfo(kind: kind, createdAt: now).insert(db)
                try LedgerSchema.insertEssentials(db, now: now)
            }
        }
    }

    /// GRDB leaves statement arguments out of error descriptions by default, so
    /// amounts and merchants cannot reach a log through a thrown error.
    private static var configuration: Configuration {
        var configuration = Configuration()
        configuration.label = "Daijin.Ledger"
        configuration.prepareDatabase { db in
            // Overwrite deleted rows instead of leaving them in free pages.
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        return configuration
    }

    // MARK: - Clock

    /// The demo keeps the date it was created for; a personal ledger uses `wallClock`.
    public func currentDate(wallClock: Date = .now) async throws -> Date {
        guard kind == .demo else { return wallClock }
        return try await writer.read { db in
            try LedgerInfo.fetchOne(db)?.referenceDate ?? wallClock
        }
    }

    // MARK: - Reference data

    public func accounts(includingArchived: Bool = false) async throws -> [Account] {
        try await writer.read { db in
            try Account.fetchAll(db, sql: """
                SELECT * FROM account
                WHERE isArchived = 0 OR ?
                ORDER BY isArchived, CASE kind WHEN 'creditCard' THEN 0 WHEN 'bank' THEN 1 ELSE 2 END, createdAt, name
                """, arguments: [includingArchived])
        }
    }

    public func categories() async throws -> [SpendingCategory] {
        try await writer.read { db in
            try SpendingCategory.order(Column("sortOrder")).fetchAll(db)
        }
    }

    public func merchantRules() async throws -> [MerchantRule] {
        try await writer.read { db in
            try MerchantRule.order(Column("merchantName").collating(.localizedCaseInsensitiveCompare)).fetchAll(db)
        }
    }

    public func entryCount() async throws -> Int {
        try await writer.read { db in try LedgerEntry.fetchCount(db) }
    }

    // MARK: - Weekly limit

    public func weeklyLimit() async throws -> Money? {
        try await writer.read { db in try Self.weeklyLimit(db) }
    }

    static func weeklyLimit(_ db: Database) throws -> Money? {
        try LedgerInfo.fetchOne(db)?.weeklyLimitMinor.map(Money.inr(paise:))
    }

    /// Pass `nil` to remove the limit.
    public func setWeeklyLimit(_ limit: Money?) async throws {
        if let limit { try Self.validate(amount: limit) }
        try await writer.write { db in
            try db.execute(sql: "UPDATE ledgerInfo SET weeklyLimitMinor = ?", arguments: [limit?.minorUnits])
        }
    }

    // MARK: - Erase

    /// Removes every record from this ledger only and returns it to a fresh state.
    public func eraseAllRecords(now: Date = .now) async throws {
        try await writer.write { db in
            try LedgerSchema.deleteAllRecords(db)
            try LedgerSchema.insertEssentials(db, now: now)
            try db.execute(sql: "UPDATE ledgerInfo SET weeklyLimitMinor = NULL, referenceDate = NULL")
        }
        // The rows are already gone and overwritten. Shrinking the file is
        // housekeeping, so its failure must not read as a failed erase.
        try? await writer.vacuum()
    }

    // MARK: - Validation

    static func validate(amount: Money) throws {
        guard amount.currencyCode == "INR" else { throw LedgerError.unsupportedCurrency }
        guard amount.minorUnits > 0 else { throw LedgerError.amountMustBePositive }
        guard amount.minorUnits <= EntryDraft.largestAmount.minorUnits else { throw LedgerError.amountTooLarge }
    }
}
