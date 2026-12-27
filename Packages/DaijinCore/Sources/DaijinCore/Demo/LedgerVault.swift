import Foundation
import GRDB

/// Owns the two ledger files and is the only code that knows about both.
///
/// The personal ledger and the demo never share a file, a connection or a
/// query. Clearing the demo only ever opens the demo's file.
public final class LedgerVault: Sendable {
    public let personal: LedgerStore
    /// Opened when somebody first looks at the sample.
    public var demo: LedgerStore { sample.value }
    private let sample: OnFirstUse<LedgerStore>
    private let directory: URL?

    /// - Parameter directory: A folder reserved for Daijin's ledgers.
    public init(directory: URL, now: Date = .now) throws {
        try Self.prepare(directory)
        self.directory = directory
        personal = try LedgerStore(url: directory.appending(path: "personal.sqlite"), kind: .personal, now: now)
        let file = directory.appending(path: "demo.sqlite")
        sample = .sample {
            try LedgerStore(url: file, kind: .demo, now: now)
        } memory: {
            try .inMemory(kind: .demo, now: now)
        }
    }

    private init(personal: LedgerStore, demo: LedgerStore) {
        directory = nil
        self.personal = personal
        sample = OnFirstUse { demo }
    }

    /// Whether the user's payments are left out of iCloud and computer backups,
    /// as they are once anything was read from a mailbox. Then only a backup
    /// made in Daijin, with money ticked, holds them.
    public func isLeftOutOfDeviceBackups() async throws -> Bool { try await personal.holdsMail() }

    /// Keeps anything read from Gmail out of iCloud and computer backups. A
    /// ledger without any is backed up as usual.
    public func updateBackupPolicy() async throws {
        guard var directory else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = try await isLeftOutOfDeviceBackups()
        try directory.setResourceValues(values)
    }

    public static func inMemory(now: Date = .now) throws -> LedgerVault {
        LedgerVault(
            personal: try .inMemory(kind: .personal, now: now),
            demo: try .inMemory(kind: .demo, now: now)
        )
    }

    public func store(for kind: LedgerKind) -> LedgerStore {
        switch kind {
        case .personal: personal
        case .demo: demo
        }
    }

    /// Fills the demo if it is empty. Returns the demo either way.
    @discardableResult
    public func loadDemo(now: Date = .now, calendar: Calendar) async throws -> LedgerStore {
        try await DemoLedger.seedIfEmpty(demo, now: now, calendar: calendar)
        return demo
    }

    /// Entries the user typed while looking around the demo.
    public func entriesAddedInDemo() async throws -> Int {
        try await demo.writer.read { db in
            // A transfer has two sides but was one thing to add.
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM ledgerEntry e
                WHERE e.isSample = 0 AND NOT EXISTS (
                    SELECT 1 FROM entryLink l WHERE l.kind = 'transferCounterpart' AND l.toEntryID = e.id
                ) AND (e.kind <> 'cardRepayment' OR EXISTS (
                    SELECT 1 FROM entryLink l WHERE l.kind = 'transferCounterpart' AND l.fromEntryID = e.id
                ))
                """) ?? 0
        }
    }

    /// Clears the demo. Real entries are out of reach by construction.
    public func clearDemo(now: Date = .now) async throws {
        try await demo.eraseAllRecords(now: now)
    }

    /// Copies entries the user typed in the demo into the personal ledger.
    ///
    /// The demo runs on a fixed clock, so "today" there becomes the real day
    /// each entry was added, at the time the user gave. Entries keep their
    /// identifiers, which makes an interrupted copy safe to repeat.
    @discardableResult
    public func keepEntriesAddedInDemo(calendar: Calendar) async throws -> Int {
        let demoNow = try await demo.currentDate()
        let added = try await demo.export().entriesAddedByUser()
        guard !added.entries.isEmpty else { return 0 }

        return try await personal.writer.write { db in
            var accountIDs: [Account.ID: Account.ID] = [:]
            for account in added.accounts {
                accountIDs[account.id] = try Self.matchingAccount(for: account, db)
            }
            var copied = 0
            for var entry in added.entries where try !LedgerEntry.exists(db, key: entry.id) {
                guard let accountID = accountIDs[entry.accountID] else { continue }
                entry.accountID = accountID
                entry.occurredAt = Self.realDate(for: entry, demoNow: demoNow, calendar: calendar)
                try entry.insert(db)
                copied += 1
                for var observation in added.observations where observation.entryID == entry.id {
                    observation.eventAt = entry.occurredAt
                    try observation.insert(db)
                }
            }
            for link in added.links {
                let hasBothEntries = try LedgerEntry.exists(db, key: link.fromEntryID)
                    && LedgerEntry.exists(db, key: link.toEntryID)
                if hasBothEntries, try !EntryLink.exists(db, key: link.id) { try link.insert(db) }
            }
            for override in added.overrides where try LedgerEntry.exists(db, key: override.entryID) {
                try override.insert(db)
            }
            return copied
        }
    }

    private static func realDate(for entry: LedgerEntry, demoNow: Date, calendar: Calendar) -> Date {
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: demoNow),
            to: calendar.startOfDay(for: entry.createdAt)
        ).day ?? 0
        let moved = calendar.date(byAdding: .day, value: days, to: entry.occurredAt) ?? entry.createdAt
        // The demo's evening may be later than the real moment of typing.
        return min(moved, entry.createdAt)
    }

    /// Reuses an account of the same name and kind, or creates an empty one.
    /// Demo balances and card digits are invented, so they are not carried over.
    private static func matchingAccount(for account: Account, _ db: Database) throws -> Account.ID {
        if let existing = try Account
            .filter(Column("name") == account.name && Column("kind") == account.kind.rawValue)
            .fetchOne(db) {
            return existing.id
        }
        let copy = Account(name: account.name, kind: account.kind, issuer: account.issuer, createdAt: account.createdAt)
        try copy.insert(db)
        return copy.id
    }

    private static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        // Files created here are unreadable while the phone is locked. If that
        // ever blocks a write it must fail visibly, not weaken the protection.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directory.path(percentEncoded: false)
        )
        #endif
    }
}

private extension LedgerExport {
    /// Only what the user typed, with the accounts it needs.
    func entriesAddedByUser() -> LedgerExport {
        var copy = self
        // A sample bill marked as paid says nothing about a real one. A repayment
        // the user typed has an account on each side.
        let linked = Set(links.filter { $0.kind == .transferCounterpart }.flatMap { [$0.fromEntryID, $0.toEntryID] })
        copy.entries = entries.filter { !$0.isSample && ($0.kind != .cardRepayment || linked.contains($0.id)) }
        let ids = Set(copy.entries.map(\.id))
        let accountIDs = Set(copy.entries.map(\.accountID))
        copy.observations = observations.filter { ids.contains($0.entryID) }
        copy.links = links.filter { ids.contains($0.fromEntryID) && ids.contains($0.toEntryID) }
        copy.overrides = overrides.filter { ids.contains($0.entryID) }
        copy.accounts = accounts.filter { accountIDs.contains($0.id) }
        return copy
    }
}
