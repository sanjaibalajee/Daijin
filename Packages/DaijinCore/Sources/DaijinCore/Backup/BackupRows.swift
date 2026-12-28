import Foundation
import GRDB

/// Every row of a database file, by table. A backup's database is only ever
/// read into this: its file is never put in place of a real one, and none of
/// its own code (a trigger, a view) can run beside the user's data.
struct BackupRows: Sendable {
    typealias Values = [String: DatabaseValue]

    private(set) var tables: [String: [Values]]

    /// Tables that say what a file is, not what is in it.
    private static let own: Set<String> = ["grdb_migrations", "journalInfo", "ledgerInfo"]

    init(_ db: Database) throws {
        tables = [:]
        for table in try Self.names(db) {
            tables[table] = try Row.fetchAll(db, sql: "SELECT * FROM \(table.quotedDatabaseIdentifier)").map { row in
                Dictionary(row.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
            }
        }
    }

    subscript(_ table: String) -> [Values] { tables[table] ?? [] }

    static func names(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")
            .filter { !own.contains($0) }
    }

    /// Adds a row unless one with its keys is there. Returns whether it was added.
    @discardableResult
    static func insert(_ values: Values, into table: String, _ db: Database) throws -> Bool {
        let columns = values.keys.sorted()
        try db.execute(
            sql: """
                INSERT OR IGNORE INTO \(table.quotedDatabaseIdentifier) (\(columns.map(\.quotedDatabaseIdentifier).joined(separator: ", ")))
                VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")))
                """,
            arguments: StatementArguments(columns.map { values[$0] ?? .null })
        )
        return db.changesCount > 0
    }

    /// Looks at a file from outside before the app's own code opens it.
    ///
    /// - Parameter migrator: Of the store it belongs to. A file with a step
    ///   this Daijin doesn't know comes from a newer one.
    static func inspect(_ url: URL, _ migrator: DatabaseMigrator) throws {
        var configuration = Configuration()
        configuration.readonly = true
        configuration.prepareDatabase { try $0.execute(sql: "PRAGMA trusted_schema = OFF") }
        do {
            try DatabaseQueue(path: url.path(percentEncoded: false), configuration: configuration).read { db in
                guard try String.fetchOne(db, sql: "PRAGMA quick_check(1)") == "ok",
                      try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type NOT IN ('table', 'index'))") == false
                else { throw BackupError.damaged }
                if try migrator.hasBeenSuperseded(db) { throw BackupError.newerVersion }
            }
        } catch is DatabaseError {
            throw BackupError.damaged
        }
    }
}

extension BackupRows.Values {
    func text(_ column: String) -> String? { self[column].flatMap { String.fromDatabaseValue($0) } }
    func number(_ column: String) -> Int64? { self[column].flatMap { Int64.fromDatabaseValue($0) } }

    /// The row with an identifier swapped for the one it goes by here.
    func pointing(_ column: String, by names: [String: String]) -> Self {
        guard let old = text(column), let new = names[old], new != old else { return self }
        var copy = self
        copy[column] = new.databaseValue
        return copy
    }

    /// Several columns as one key.
    func key(_ columns: String...) -> String { columns.map { text($0) ?? "" }.joined(separator: "\u{1F}") }
}
