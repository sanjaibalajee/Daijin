import Foundation
import GRDB

/// What a backup knows about money.
struct LedgerRows: Sendable {
    var rows: BackupRows
    var weeklyLimitMinor: Int64?
}

extension LedgerStore {
    /// Writes a copy of the ledger for a backup, without the connections: they
    /// name the user's mailbox, and another iPhone has to ask for its own.
    func copyForBackup(to url: URL) async throws {
        guard kind == .personal else { throw BackupError.notPersonal }
        try await writer.vacuum(into: url.path(percentEncoded: false))
        let copy = try LedgerStore(url: url, kind: .personal)
        try await copy.writer.write { db in
            guard try LedgerEntry.filter(Column("isSample") == true).isEmpty(db) else { throw BackupError.sample }
            try db.execute(sql: "DELETE FROM sourceConnection")
        }
        try await copy.writer.vacuum()
        try copy.writer.close()
    }

    static func rows(inBackupAt url: URL) throws -> LedgerRows {
        try BackupRows.inspect(url, LedgerSchema.migrator)
        let store: LedgerStore
        do {
            store = try LedgerStore(url: url, kind: .personal)
        } catch LedgerError.wrongLedgerKind {
            throw BackupError.sample
        } catch is DatabaseError {
            throw BackupError.damaged
        }
        defer { try? store.writer.close() }
        let ledger = try store.writer.read { db in
            LedgerRows(rows: try BackupRows(db), weeklyLimitMinor: try LedgerInfo.fetchOne(db)?.weeklyLimitMinor)
        }
        guard !ledger.rows["ledgerEntry"].contains(where: { $0.number("isSample") != 0 || $0.text("id")?.hasPrefix(DemoJournal.prefix) != false }) else {
            throw BackupError.sample
        }
        return ledger
    }

    /// Whether the payment a visit was made from, or tied to, is here.
    static func hasPayment(for id: Visit.ID, _ db: Database) throws -> Bool {
        let named = String(id.rawValue.dropFirst(Visit.adopted(from: .init("")).rawValue.count))
        return try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM ledgerEntry WHERE id = ?) OR EXISTS (SELECT 1 FROM visitLink WHERE visitID = ?)",
            arguments: [named, id]
        ) ?? false
    }

    /// Puts a backup's payments into this ledger, all in one step. Returns how
    /// many are new here.
    ///
    /// Nothing is counted twice. A payment is known by its identifier and by its
    /// evidence, so the same bank message read on two iPhones is one payment. Two
    /// that only look alike are both kept, and Review asks: an amount and a day
    /// are not enough to throw money away.
    static func take(_ ledger: LedgerRows, replacing: Bool, now: Date, _ db: Database) throws -> Int {
        let rows = ledger.rows
        if replacing {
            try LedgerSchema.deleteAllRecords(db)
            try db.execute(sql: "UPDATE ledgerInfo SET weeklyLimitMinor = ?", arguments: [ledger.weeklyLimitMinor])
        } else {
            try db.execute(sql: "UPDATE ledgerInfo SET weeklyLimitMinor = COALESCE(weeklyLimitMinor, ?)", arguments: [ledger.weeklyLimitMinor])
        }

        for row in rows["category"] { try BackupRows.insert(row, into: "category", db) }
        let accounts = try takeAccounts(rows["account"], db)
        func atHome(_ row: BackupRows.Values) -> BackupRows.Values { row.pointing("accountID", by: accounts) }

        // A statement is told by its file. One that is here has its rows here.
        var imports: [String: String] = [:], newImports: Set<String> = []
        for row in rows["statementImport"] {
            guard let id = row.text("id"), let print = row.text("fingerprint") else { throw BackupError.damaged }
            if let here = try String.fetchOne(db, sql: "SELECT id FROM statementImport WHERE id = ? OR fingerprint = ?", arguments: [id, print]) {
                imports[id] = here
            } else {
                try insist(atHome(row), into: "statementImport", db)
                newImports.insert(id)
            }
        }

        // Payments.
        let oldEntries = replacing ? [] : try Row.fetchAll(db, sql: "SELECT id, accountID, amountMinor, occurredAt FROM ledgerEntry")
        var known = Set(oldEntries.map { $0["id"] as String })
        let evidence = Dictionary(grouping: rows["observation"]) { $0.text("entryID") ?? "" }
            .mapValues { $0.map { $0.pointing("sourceScope", by: imports) } }
        var entries: [String: String] = [:], added: [BackupRows.Values] = []
        for row in rows["ledgerEntry"] {
            guard let id = row.text("id") else { throw BackupError.damaged }
            if known.contains(id) {
                entries[id] = id
            } else if let here = try (evidence[id] ?? []).lazy.compactMap({ try holder(of: $0, db) }).first {
                entries[id] = here
            } else {
                let row = atHome(row)
                try insist(row, into: "ledgerEntry", db)
                known.insert(id)
                entries[id] = id
                added.append(row)
            }
        }
        let new = Set(added.compactMap { $0.text("id") })
        for id in new {
            for row in evidence[id] ?? [] { try insist(row, into: "observation", db) }
        }
        for row in rows["entryOverride"] where new.contains(row.text("entryID") ?? "") {
            try BackupRows.insert(row, into: "entryOverride", db)
        }
        for row in rows["entryLink"] where new.contains(row.text("fromEntryID") ?? "") || new.contains(row.text("toEntryID") ?? "") {
            let link = row.pointing("fromEntryID", by: entries).pointing("toEntryID", by: entries)
            // Two payments there can be one here, which is no pair.
            if link.text("fromEntryID") != link.text("toEntryID") { try BackupRows.insert(link, into: "entryLink", db) }
        }
        try askAboutLookalikes(of: added, among: oldEntries, now: now, db)

        for row in rows["statementRow"] where newImports.contains(row.text("importID") ?? "") {
            try insist(row.pointing("suggestedEntryID", by: entries).pointing("coveredByImportID", by: imports), into: "statementRow", db)
        }

        // What is still waiting for the user, unless it was dealt with here.
        for table in ["heldObservation", "paymentDraft"] {
            for row in rows[table] {
                guard try holder(of: row, db) == nil else { continue }
                let isDone = try !replacing && Bool.fetchOne(
                    db, sql: "SELECT EXISTS (SELECT 1 FROM sourceItem WHERE source = ? AND sourceScope = ? AND sourceItemID = ?)",
                    arguments: [row.text("source"), row.text("sourceScope"), row.text("sourceItemID")]
                ) == true
                if !isDone { try BackupRows.insert(atHome(row), into: table, db) }
            }
        }
        for table in ["merchantRule", "categoryTarget", "sourceItem", "cardSnapshot"] {
            for row in rows[table] { try BackupRows.insert(row, into: table, db) }
        }
        for table in ["accountBinding", "refusedLimit"] {
            for row in rows[table] { try BackupRows.insert(atHome(row), into: table, db) }
        }
        // A budget is one story over the months. Two of them don't mix.
        if try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM monthlyBudget") == 0 {
            for row in rows["monthlyBudget"] { try BackupRows.insert(row, into: "monthlyBudget", db) }
        }
        try takeCards(rows, atHome: atHome, db)
        for row in rows["visitLink"] { try BackupRows.insert(row.pointing("entryID", by: entries), into: "visitLink", db) }

        try BackupRows.carryOthers(of: rows, besides: [
            "category", "account", "statementImport", "statementRow", "ledgerEntry", "observation", "entryOverride", "entryLink", "heldObservation",
            "paymentDraft", "merchantRule", "categoryTarget", "sourceItem", "cardSnapshot", "accountBinding", "refusedLimit", "monthlyBudget",
            "creditLimit", "creditLimitCard", "cardBill", "cardBillSource", "visitLink", "sourceConnection",
        ], db) { atHome($0).pointing("entryID", by: entries) }
        // One phone deleted it and the other still has it, so it is here.
        try forgetDeletion(of: LedgerEntry.ID.fetchAll(db, sql: """
            SELECT DISTINCT entryID FROM deletedPayment WHERE entryID IN (SELECT id FROM ledgerEntry)
            """), db)
        return new.count
    }

    /// The same card set up on two iPhones has two identifiers, and is told by
    /// its bank and digits, or by its name where either side has no digits.
    private static func takeAccounts(_ rows: [BackupRows.Values], _ db: Database) throws -> [String: String] {
        let here = try Account.fetchAll(db)
        var taken = Set(here.map(\.id.rawValue)).intersection(rows.compactMap { $0.text("id") })
        var accounts: [String: String] = [:]
        for row in rows {
            guard let id = row.text("id") else { throw BackupError.damaged }
            if taken.contains(id) {
                accounts[id] = id
                continue
            }
            let digits = row.text("lastFour"), free = here.filter { !taken.contains($0.id.rawValue) && $0.kind.rawValue == row.text("kind") }
            let twin = free.first { digits != nil && $0.lastFour == digits && $0.issuer?.rawValue == row.text("issuer") }
                ?? free.first { $0.name == row.text("name") && $0.issuer?.rawValue == row.text("issuer") && ($0.lastFour == nil || digits == nil) }
            if let twin {
                accounts[id] = twin.id.rawValue
                taken.insert(twin.id.rawValue)
            } else {
                try insist(row, into: "account", db)
                accounts[id] = id
            }
        }
        return accounts
    }

    private static func takeCards(_ rows: BackupRows, atHome: (BackupRows.Values) -> BackupRows.Values, _ db: Database) throws {
        let limited = Set(try String.fetchAll(db, sql: "SELECT accountID FROM creditLimitCard"))
        let cards = rows["creditLimitCard"].map(atHome).filter { !limited.contains($0.text("accountID") ?? "") }
        for row in rows["creditLimit"] where cards.contains(where: { $0.text("limitID") == row.text("id") }) {
            try BackupRows.insert(row, into: "creditLimit", db)
        }
        for row in cards { try insist(row, into: "creditLimitCard", db) }

        var bills: [String: String] = [:]
        for row in rows["cardBill"].map(atHome) {
            guard let id = row.text("id") else { throw BackupError.damaged }
            bills[id] = try String.fetchOne(
                db, sql: "SELECT id FROM cardBill WHERE id = ? OR (accountID = ? AND dueAt = ?)", arguments: [id, row.text("accountID"), row.text("dueAt")]
            )
            if bills[id] == nil {
                try insist(row, into: "cardBill", db)
                bills[id] = id
            }
        }
        for row in rows["cardBillSource"] { try BackupRows.insert(row.pointing("billID", by: bills), into: "cardBillSource", db) }
    }

    /// The payment here that has this very piece of evidence.
    private static func holder(of evidence: BackupRows.Values, _ db: Database) throws -> String? {
        try String.fetchOne(
            db, sql: "SELECT entryID FROM observation WHERE source = ? AND sourceScope = ? AND sourceItemID = ?",
            arguments: [evidence.text("source"), evidence.text("sourceScope"), evidence.text("sourceItemID")]
        )
    }

    /// The same amount on the same account within a day, each from its own
    /// source: possibly one payment, which only the user can say.
    private static func askAboutLookalikes(of added: [BackupRows.Values], among old: [Row], now: Date, _ db: Database) throws {
        struct Look: Hashable {
            var account: String?
            var amount: Int64?
        }
        var candidates = Dictionary(grouping: old) { Look(account: $0["accountID"], amount: $0["amountMinor"]) }
        guard !candidates.isEmpty else { return }
        for row in added {
            let look = Look(account: row.text("accountID"), amount: row.number("amountMinor"))
            guard let id = row.text("id"), let date = row["occurredAt"].flatMap(Date.fromDatabaseValue),
                  let index = candidates[look]?.firstIndex(where: { abs(($0["occurredAt"] as Date).timeIntervalSince(date)) <= 86_400 }),
                  let twin = candidates[look]?.remove(at: index)
            else { continue }
            try EntryLink(kind: .possibleDuplicate, from: twin["id"], to: .init(id), state: .open, createdAt: now).insert(db, onConflict: .ignore)
        }
    }

    /// For what the rest leans on: without it the backup doesn't hold together.
    private static func insist(_ row: BackupRows.Values, into table: String, _ db: Database) throws {
        guard try BackupRows.insert(row, into: table, db) else { throw BackupError.damaged }
    }
}
