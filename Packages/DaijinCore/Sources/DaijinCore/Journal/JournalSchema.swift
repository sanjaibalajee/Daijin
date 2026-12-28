import Foundation
import GRDB

public enum JournalError: Error, Equatable, Sendable {
    case placeNotFound
    case visitNotFound
    case changedSinceUndo
    case wrongJournalKind
    case companionNotFound
    case nameTaken
}

extension JournalError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .placeNotFound: "That place is no longer in your journal."
        case .visitNotFound: "This visit is no longer in your journal."
        case .changedSinceUndo: "This visit changed afterwards, so the earlier step can’t be undone."
        case .wrongJournalKind: "This file belongs to a different journal, so nothing was changed."
        case .companionNotFound: "They are no longer in your journal."
        case .nameTaken: "Someone else has that name already."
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
        migrator.registerMigration("v2.pairing") { db in
            try db.execute(sql: """
                -- How a visit came by its payment, where that is not plain evidence:
                -- 'keeper' for a tie the keeper worked out and checks on every run,
                -- 'settled' when it is no longer the keeper's to decide.
                ALTER TABLE visit ADD COLUMN pairing TEXT CHECK (pairing IN ('keeper', 'settled'));
                -- A sweep passed this deleted visit: its delete can't be undone.
                ALTER TABLE visit ADD COLUMN sweptAt TEXT;

                -- A shop may be several places: one answer per branch.
                CREATE TABLE shopBranch (
                    merchantKey TEXT NOT NULL CHECK (merchantKey <> ''),
                    placeID TEXT NOT NULL REFERENCES place(id) ON DELETE CASCADE,
                    answeredAt TEXT NOT NULL,
                    PRIMARY KEY (merchantKey, placeID)
                ) STRICT;
                INSERT INTO shopBranch SELECT merchantKey, placeID, answeredAt FROM shopPlace;
                DROP TABLE shopPlace;
                ALTER TABLE shopBranch RENAME TO shopPlace;
                """)
        }
        migrator.registerMigration("v3.closed") { db in
            // When the user said the place has shut for good.
            try db.execute(sql: "ALTER TABLE place ADD COLUMN closedAt TEXT")
        }
        migrator.registerMigration("v3.companions") { db in
            try db.execute(sql: """
                -- Who was there, as the user calls them. Never uploaded.
                CREATE TABLE companion (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    -- The name as it is compared, so one person is one row.
                    key TEXT NOT NULL UNIQUE CHECK (key <> ''),
                    createdAt TEXT NOT NULL
                ) STRICT;

                CREATE TABLE visitCompanion (
                    visitID TEXT NOT NULL REFERENCES visit(id) ON DELETE CASCADE,
                    companionID TEXT NOT NULL REFERENCES companion(id) ON DELETE CASCADE,
                    position INTEGER NOT NULL,
                    PRIMARY KEY (visitID, companionID)
                ) STRICT;
                CREATE INDEX visitCompanion_companionID ON visitCompanion(companionID);
                """)
        }
        migrator.registerMigration("v4.trips") { db in
            try db.execute(sql: """
                -- What the user made of a trip. The trip itself is worked out from
                -- the visits. Its first visit may go and the name stay, so this
                -- points at the visit without being bound to it.
                CREATE TABLE tripLook (
                    tripID TEXT PRIMARY KEY NOT NULL,
                    startedAt TEXT NOT NULL,
                    name TEXT CHECK (name <> ''),
                    coverID TEXT,
                    seenAt TEXT,
                    changedAt TEXT NOT NULL
                ) STRICT;
                """)
        }
        migrator.registerMigration("close.friends") { db in
            // A visit for close friends alone has this mark and 'onlyMe' as its audience.
            try db.execute(sql: "ALTER TABLE visit ADD COLUMN forCloseFriends INTEGER NOT NULL DEFAULT 0")
        }
        migrator.registerMigration("visits.by.hand") { db in
            try db.execute(sql: """
                -- The user said they were there: this mark, and 'photo' as its origin.
                ALTER TABLE visit ADD COLUMN byHand INTEGER NOT NULL DEFAULT 0;
                -- When the file was named for removal. From then on no undo brings it back.
                ALTER TABLE discardedFile ADD COLUMN handedAt TEXT;
                """)
        }
        migrator.registerMigration("visit.choice.and.clock") { db in
            try db.execute(sql: """
                -- When the user said who sees the visit. Before this was kept, the last change is the nearest there is.
                ALTER TABLE visit ADD COLUMN audienceChosenAt TEXT;
                UPDATE visit SET audienceChosenAt = updatedAt WHERE audienceChosen = 1;
                -- Seconds from Greenwich of the clock on the wall there. Not known for earlier visits.
                ALTER TABLE visit ADD COLUMN utcOffset INTEGER;
                """)
        }
        migrator.registerMigration("quiet.shops") { db in
            try db.execute(sql: """
                -- Shops the user is never asked to photograph. Read while the iPhone is locked.
                CREATE TABLE quietShop (
                    merchantKey TEXT PRIMARY KEY NOT NULL CHECK (merchantKey <> ''),
                    name TEXT NOT NULL,
                    addedAt TEXT NOT NULL
                ) STRICT;
                """)
        }
        migrator.registerMigration("ledger.known") { db in
            // When the ledger was begun that `JournalKeeper` last saw, to tell a new one.
            try db.execute(sql: "ALTER TABLE journalInfo ADD COLUMN ledgerBegunAt TEXT")
        }
        migrator.registerMigration("places.by.town") { db in
            try db.execute(sql: """
                -- How a visit made from a payment alone got its place. Empty for the
                -- ones made before this was kept, which stay where they are.
                ALTER TABLE visit ADD COLUMN placing TEXT CHECK (placing IN ('name', 'shop', 'sure'));
                -- The place a tap's shop is named like, where its location was somewhere else. Never where.
                -- A starter place that isn't in the journal can be ruled out too, so this points at no row.
                CREATE TABLE ruledOutPlace (
                    sourceItemID TEXT NOT NULL,
                    placeID TEXT NOT NULL,
                    PRIMARY KEY (sourceItemID, placeID)
                ) STRICT;
                """)
        }
        return migrator
    }

    static func deleteAllRecords(_ db: Database) throws {
        for table in ["ruledOutPlace", "quietShop", "tripLook", "visitCompanion", "companion", "discardedFile", "captureWindow", "shopPlace", "savedPlace", "visit", "place"] {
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
    var ledgerBegunAt: Date?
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
