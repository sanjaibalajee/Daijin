import Foundation
import GRDB

public enum JournalError: Error, Equatable, Sendable {
    case placeNotFound
    case visitNotFound
    case changedSinceUndo
    case wrongJournalKind
}

extension JournalError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .placeNotFound: "That place is no longer in your journal."
        case .visitNotFound: "This visit is no longer in your journal."
        case .changedSinceUndo: "This visit changed afterwards, so the earlier step can’t be undone."
        case .wrongJournalKind: "This file belongs to a different journal, so nothing was changed."
        }
    }
}

enum JournalSchema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1.journal") { db in
            // No table here has a column for what anything cost, and a test keeps
            // it that way.
            try db.execute(sql: """
                CREATE TABLE journalInfo (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    kind TEXT NOT NULL CHECK (kind IN ('personal', 'demo')),
                    createdAt TEXT NOT NULL
                ) STRICT;

                CREATE TABLE place (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    neighbourhood TEXT,
                    category TEXT NOT NULL,
                    city TEXT,
                    origin TEXT NOT NULL CHECK (origin IN ('seed', 'apple', 'manual')),
                    -- One row per starter place and per Apple place, however often found.
                    seedID TEXT UNIQUE,
                    appleID TEXT UNIQUE,
                    createdAt TEXT NOT NULL
                ) STRICT;

                -- The photo's facts are columns: a visit has at most one.
                CREATE TABLE visit (
                    id TEXT PRIMARY KEY NOT NULL,
                    placeID TEXT REFERENCES place(id) ON DELETE SET NULL,
                    startedAt TEXT NOT NULL,
                    note TEXT NOT NULL,
                    origin TEXT NOT NULL CHECK (origin IN ('photo', 'payment')),
                    audience TEXT NOT NULL CHECK (audience IN ('friends', 'onlyMe')),
                    audienceChosen INTEGER NOT NULL,
                    fileName TEXT,
                    thumbName TEXT,
                    pixelWidth INTEGER,
                    pixelHeight INTEGER,
                    byteCount INTEGER,
                    sha256 TEXT,
                    takenAt TEXT,
                    lens TEXT,
                    photoLatitude REAL,
                    photoLongitude REAL,
                    photoAccuracy REAL,
                    createdAt TEXT NOT NULL,
                    updatedAt TEXT NOT NULL,
                    deletedAt TEXT
                ) STRICT;
                CREATE INDEX visit_placeID ON visit(placeID);
                CREATE INDEX visit_startedAt ON visit(startedAt);

                -- "Want to go".
                CREATE TABLE savedPlace (
                    placeID TEXT PRIMARY KEY NOT NULL REFERENCES place(id) ON DELETE CASCADE,
                    savedAt TEXT NOT NULL
                ) STRICT;

                -- The user's answer to "which place is this shop?".
                CREATE TABLE shopPlace (
                    merchantKey TEXT PRIMARY KEY NOT NULL CHECK (merchantKey <> ''),
                    placeID TEXT NOT NULL REFERENCES place(id) ON DELETE CASCADE,
                    answeredAt TEXT NOT NULL
                ) STRICT;

                -- The half hour after a payment, by the tap's or message's own ID.
                CREATE TABLE captureWindow (
                    sourceItemID TEXT PRIMARY KEY NOT NULL,
                    openedAt TEXT NOT NULL,
                    latitude REAL,
                    longitude REAL,
                    accuracy REAL,
                    merchantKey TEXT,
                    visitID TEXT REFERENCES visit(id) ON DELETE SET NULL,
                    closedAt TEXT,
                    linkedAt TEXT
                ) STRICT;

                -- Photo files no visit shows any more, to be removed from disk.
                CREATE TABLE discardedFile (
                    name TEXT PRIMARY KEY NOT NULL,
                    discardedAt TEXT NOT NULL
                ) STRICT;
                """)
        }
        return migrator
    }

    static func deleteAllRecords(_ db: Database) throws {
        for table in ["discardedFile", "captureWindow", "shopPlace", "savedPlace", "visit", "place"] {
            try db.execute(sql: "DELETE FROM \(table)")
        }
    }
}

/// The single row that says which journal a file is.
struct JournalInfo: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "journalInfo"

    var id = 1
    var kind: LedgerKind
    var createdAt: Date
}

struct SavedPlace: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "savedPlace"

    var placeID: Place.ID
    var savedAt: Date
}

struct ShopPlace: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "shopPlace"

    var merchantKey: String
    var placeID: Place.ID
    var answeredAt: Date
}

struct DiscardedFile: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "discardedFile"

    var name: String
    var discardedAt: Date
}
