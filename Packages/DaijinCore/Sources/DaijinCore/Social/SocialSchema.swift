import Foundation
import GRDB

enum SocialSchema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1.social") { db in
            // Like the journal, no table here has a column for what anything
            // cost, and a test keeps it that way.
            try db.execute(sql: """
                CREATE TABLE socialInfo (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    kind TEXT NOT NULL CHECK (kind IN ('personal', 'demo')),
                    createdAt TEXT NOT NULL
                ) STRICT;

                -- Who is signed in, their profile, and how far this phone has read.
                CREATE TABLE signedIn (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    userID TEXT NOT NULL,
                    handle TEXT,
                    displayName TEXT,
                    avatarPath TEXT,
                    signedInAt TEXT NOT NULL,
                    -- Visits from before this are shared only when the user says so.
                    sharingSince TEXT,
                    cursorAt TEXT,
                    cursorID TEXT,
                    feedSeenAt TEXT,
                    -- After the server couldn't be reached: how often, and when to try again.
                    failures INTEGER NOT NULL DEFAULT 0,
                    retryAt TEXT
                ) STRICT;

                CREATE TABLE profile (
                    id TEXT PRIMARY KEY NOT NULL,
                    handle TEXT NOT NULL,
                    displayName TEXT NOT NULL,
                    avatarPath TEXT
                ) STRICT;

                -- The server's whole list, replaced on every read.
                CREATE TABLE friendship (
                    userID TEXT PRIMARY KEY NOT NULL,
                    status TEXT NOT NULL CHECK (status IN ('pending', 'accepted')),
                    requestedByMe INTEGER NOT NULL,
                    createdAt TEXT NOT NULL,
                    acceptedAt TEXT
                ) STRICT;

                CREATE TABLE blockedProfile (
                    id TEXT PRIMARY KEY NOT NULL,
                    handle TEXT NOT NULL,
                    displayName TEXT NOT NULL,
                    blockedAt TEXT NOT NULL
                ) STRICT;

                -- Places by the server's identifier, as the server describes them.
                CREATE TABLE sharedPlace (
                    id TEXT PRIMARY KEY NOT NULL,
                    provider TEXT NOT NULL CHECK (provider IN ('seed', 'apple', 'manual')),
                    providerPlaceID TEXT,
                    name TEXT NOT NULL,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    city TEXT,
                    category TEXT
                ) STRICT;
                CREATE INDEX sharedPlace_provider ON sharedPlace(provider, providerPlaceID);

                -- Friends' visits, and this user's own as the server has them.
                CREATE TABLE sharedVisit (
                    id TEXT PRIMARY KEY NOT NULL,
                    userID TEXT NOT NULL,
                    placeID TEXT NOT NULL,
                    visitedAt TEXT NOT NULL,
                    visibleAt TEXT NOT NULL,
                    note TEXT,
                    photoPath TEXT,
                    thumbPath TEXT,
                    updatedAt TEXT NOT NULL,
                    hidden INTEGER NOT NULL
                ) STRICT;
                CREATE INDEX sharedVisit_userID ON sharedVisit(userID);
                CREATE INDEX sharedVisit_placeID ON sharedVisit(placeID);
                CREATE INDEX sharedVisit_visitedAt ON sharedVisit(visitedAt);

                -- At most one per person and visit, so the reactions of a visit are a set.
                CREATE TABLE reaction (
                    visitID TEXT NOT NULL REFERENCES sharedVisit(id) ON DELETE CASCADE,
                    userID TEXT NOT NULL,
                    kind TEXT NOT NULL CHECK (kind = 'paw'),
                    createdAt TEXT NOT NULL,
                    PRIMARY KEY (visitID, userID)
                ) STRICT;

                -- What this phone still owes the server, one row per journal visit.
                CREATE TABLE outbox (
                    visitID TEXT PRIMARY KEY NOT NULL,
                    remoteID TEXT NOT NULL UNIQUE,
                    -- The visit as it should be on the server, and as the server last confirmed it.
                    wanted TEXT NOT NULL,
                    sent TEXT,
                    removal INTEGER NOT NULL,
                    -- The journal's file names the two paths were made for.
                    photoName TEXT NOT NULL,
                    thumbName TEXT NOT NULL,
                    photoSentAt TEXT,
                    thumbSentAt TEXT,
                    -- Paths of an earlier photo, to be removed from the server.
                    stalePaths TEXT NOT NULL,
                    revision INTEGER NOT NULL,
                    pendingSince TEXT,
                    -- Set before the first call, so a crash can't hide that the server may know the visit.
                    touchedAt TEXT,
                    -- A tombstone of this phone's own may still come back in a read.
                    goneAt TEXT,
                    -- Taken back from another phone, until the journal has it as "Only me" too.
                    withdrawnAt TEXT,
                    attempts INTEGER NOT NULL,
                    nextAttemptAt TEXT
                ) STRICT;

                -- A paw given or taken back and not yet confirmed.
                CREATE TABLE pawOutbox (
                    visitID TEXT PRIMARY KEY NOT NULL,
                    isOn INTEGER NOT NULL,
                    queuedAt TEXT NOT NULL,
                    attempts INTEGER NOT NULL,
                    nextAttemptAt TEXT
                ) STRICT;
                """)
        }
        migrator.registerMigration("v2.social") { db in
            try db.execute(sql: """
                -- What the server sent under its first rules is read again from
                -- the start: an Apple place had a name somebody else chose.
                DELETE FROM reaction;
                DELETE FROM sharedVisit;
                DROP TABLE sharedPlace;
                UPDATE signedIn SET cursorAt = NULL, cursorID = NULL;

                -- An Apple place is its identifier and a city, nothing more.
                CREATE TABLE sharedPlace (
                    id TEXT PRIMARY KEY NOT NULL,
                    provider TEXT NOT NULL CHECK (provider IN ('seed', 'apple', 'manual')),
                    providerPlaceID TEXT,
                    name TEXT,
                    latitude REAL,
                    longitude REAL,
                    city TEXT,
                    category TEXT
                ) STRICT;
                CREATE INDEX sharedPlace_provider ON sharedPlace(provider, providerPlaceID);

                -- At an Apple place: where the author's photo was taken, and their own name for it.
                ALTER TABLE sharedVisit ADD COLUMN latitude REAL;
                ALTER TABLE sharedVisit ADD COLUMN longitude REAL;
                ALTER TABLE sharedVisit ADD COLUMN placeLabel TEXT;

                -- When a read last ran to its end. The server forgets a deleted
                -- visit after thirty days, so a phone away longer reads it all again.
                ALTER TABLE signedIn ADD COLUMN pulledAt TEXT;
                -- Nobody was asked about earlier visits (the session was simply
                -- still there): what the server already has stays shared.
                ALTER TABLE signedIn ADD COLUMN keepsEarlierShares INTEGER NOT NULL DEFAULT 0;

                -- What this phone still owes the server after a session ended:
                -- a visit to take back, files to remove. Identifiers and paths
                -- only. It outlives signing out and is sent when the same
                -- person is signed in again.
                CREATE TABLE owedRemoval (
                    userID TEXT NOT NULL,
                    remoteID TEXT NOT NULL,
                    tombstone INTEGER NOT NULL,
                    paths TEXT NOT NULL,
                    queuedAt TEXT NOT NULL,
                    PRIMARY KEY (userID, remoteID)
                ) STRICT;
                """)
        }
        migrator.registerMigration("v3.social") { db in
            try db.execute(sql: """
                -- A second reaction, "I want to go": one of each kind per person and visit.
                CREATE TABLE reactionNew (
                    visitID TEXT NOT NULL REFERENCES sharedVisit(id) ON DELETE CASCADE,
                    userID TEXT NOT NULL,
                    kind TEXT NOT NULL CHECK (kind IN ('paw', 'want')),
                    createdAt TEXT NOT NULL,
                    PRIMARY KEY (visitID, userID, kind)
                ) STRICT;
                INSERT INTO reactionNew SELECT visitID, userID, kind, createdAt FROM reaction;
                DROP TABLE reaction;
                ALTER TABLE reactionNew RENAME TO reaction;

                CREATE TABLE pawOutboxNew (
                    visitID TEXT NOT NULL,
                    kind TEXT NOT NULL CHECK (kind IN ('paw', 'want')),
                    isOn INTEGER NOT NULL,
                    queuedAt TEXT NOT NULL,
                    attempts INTEGER NOT NULL,
                    nextAttemptAt TEXT,
                    PRIMARY KEY (visitID, kind)
                ) STRICT;
                INSERT INTO pawOutboxNew SELECT visitID, 'paw', isOn, queuedAt, attempts, nextAttemptAt FROM pawOutbox;
                DROP TABLE pawOutbox;
                ALTER TABLE pawOutboxNew RENAME TO pawOutbox;

                -- When the profile was made, and when the list of what friends did was last looked at.
                ALTER TABLE signedIn ADD COLUMN joinedAt TEXT;
                ALTER TABLE signedIn ADD COLUMN activitySeenAt TEXT;

                -- Visits the user reported. They are out of sight here at once,
                -- whatever the moderator says later.
                CREATE TABLE reportedVisit (
                    visitID TEXT PRIMARY KEY NOT NULL,
                    reportedAt TEXT NOT NULL
                ) STRICT;
                """)
        }
        migrator.registerMigration("v4.social") { db in
            try db.execute(sql: """
                -- A reported visit stays out of sight when the same person signs
                -- in again, so the row says whose report it was. Identifiers only.
                CREATE TABLE reportedVisitNew (
                    userID TEXT NOT NULL,
                    visitID TEXT NOT NULL,
                    reportedAt TEXT NOT NULL,
                    PRIMARY KEY (userID, visitID)
                ) STRICT;
                INSERT INTO reportedVisitNew SELECT signedIn.userID, visitID, reportedAt FROM reportedVisit, signedIn;
                DROP TABLE reportedVisit;
                ALTER TABLE reportedVisitNew RENAME TO reportedVisit;
                """)
        }
        migrator.registerMigration("v5.social") { db in
            try db.execute(sql: """
                -- Plans, left notes, replies and favourites come whole each
                -- time, so the last answer is kept as it came.
                CREATE TABLE togetherAnswer (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    answer TEXT NOT NULL
                ) STRICT;

                -- What the user did to them and the server hasn't confirmed, in
                -- order. Screens read the answer with these laid over it.
                CREATE TABLE togetherOutbox (
                    number INTEGER PRIMARY KEY AUTOINCREMENT,
                    change TEXT NOT NULL,
                    queuedAt TEXT NOT NULL,
                    -- Set before the first call: from then on the server may know it.
                    touchedAt TEXT
                ) STRICT;

                -- How far the replies between the user and one person about one visit were read.
                CREATE TABLE replySeen (
                    visitID TEXT NOT NULL,
                    personID TEXT NOT NULL,
                    seenAt TEXT NOT NULL,
                    PRIMARY KEY (visitID, personID)
                ) STRICT;

                -- Move when this phone changed something on the server that a
                -- read already under way can't know. Its answer is then too old to be taken.
                ALTER TABLE signedIn ADD COLUMN peopleEdition INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE signedIn ADD COLUMN togetherEdition INTEGER NOT NULL DEFAULT 0;
                """)
        }
        migrator.registerMigration("mute.social") { db in
            try db.execute(sql: """
                -- Friends whose visits the user doesn't want to see everywhere.
                -- On this phone only, for the person who said so, and like a
                -- report still there when they sign in again. Identifiers only.
                CREATE TABLE mutedFriend (
                    userID TEXT NOT NULL,
                    friendID TEXT NOT NULL,
                    mutedAt TEXT NOT NULL,
                    PRIMARY KEY (userID, friendID)
                ) STRICT;
                """)
        }
        migrator.registerMigration("close.social") { db in
            try db.execute(sql: """
                -- A line about each person, which comes with their name.
                ALTER TABLE profile ADD COLUMN about TEXT NOT NULL DEFAULT '';
                ALTER TABLE signedIn ADD COLUMN about TEXT NOT NULL DEFAULT '';
                -- The moderator stopped this account, as the last read had it.
                ALTER TABLE signedIn ADD COLUMN isSuspended INTEGER NOT NULL DEFAULT 0;
                -- The identifier under which this phone gets pushes, once the server has its token.
                ALTER TABLE signedIn ADD COLUMN pushDeviceID TEXT;

                -- Which friends one of the user's own visits is for. Nothing for a friend's.
                ALTER TABLE sharedVisit ADD COLUMN audience TEXT CHECK (audience IN ('friends', 'close'));

                -- The user's own list, the server's whole answer each time.
                CREATE TABLE closeFriend (
                    friendID TEXT PRIMARY KEY NOT NULL
                ) STRICT;

                -- What the user wants to hear of, and whether the server still has to be told.
                CREATE TABLE noticeChoice (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    choices TEXT NOT NULL,
                    waiting INTEGER NOT NULL
                ) STRICT;
                """)
        }
        migrator.registerMigration("safety.social") { db in
            try db.execute(sql: """
                -- The server won't take the visit as it is. It isn't sent
                -- again until it changes or the user asks.
                ALTER TABLE outbox ADD COLUMN refusedAt TEXT;
                -- Whether people who search find the user, as last heard.
                ALTER TABLE signedIn ADD COLUMN isFindable INTEGER NOT NULL DEFAULT 1;

                -- People the user reported. Nothing of theirs shows until the
                -- user says so. Friends or not, on this phone only, and like a
                -- mute still there at the next sign-in. Their name is kept so
                -- that the list can say who it is about.
                CREATE TABLE hiddenPerson (
                    userID TEXT NOT NULL,
                    personID TEXT NOT NULL,
                    handle TEXT NOT NULL,
                    displayName TEXT NOT NULL,
                    hiddenAt TEXT NOT NULL,
                    PRIMARY KEY (userID, personID)
                ) STRICT;
                """)
        }
        migrator.registerMigration("owed.social") { db in
            try db.execute(sql: """
                -- What the user took back of plans, notes and replies and the
                -- server hadn't heard when their session ended. Like
                -- owedRemoval it holds identifiers only and is sent at the next sign-in.
                CREATE TABLE owedChange (
                    number INTEGER PRIMARY KEY AUTOINCREMENT,
                    userID TEXT NOT NULL,
                    change TEXT NOT NULL,
                    queuedAt TEXT NOT NULL
                ) STRICT;

                -- The server won't take this reply. It is kept as not sent,
                -- until the user sends it again or deletes it.
                ALTER TABLE togetherOutbox ADD COLUMN refusedAt TEXT;
                """)
        }
        migrator.registerMigration("first-test.social") { db in
            try db.execute(sql: """
                -- How often it was decided who sees one of the user's own
                -- visits, as last read. Not to be mixed up with `revision`,
                -- which counts this phone's own edits.
                ALTER TABLE outbox ADD COLUMN serverRevision INTEGER;
                -- The user chose on this phone to share it again, or with more people.
                ALTER TABLE outbox ADD COLUMN again INTEGER NOT NULL DEFAULT 0;
                -- Chosen on another phone, until the journal has it too.
                ALTER TABLE outbox ADD COLUMN takenAudience TEXT CHECK (takenAudience IN ('friends', 'close'));
                -- The server said that it was changed elsewhere. It waits until a read says how.
                ALTER TABLE outbox ADD COLUMN changedAt TEXT;
                ALTER TABLE sharedVisit ADD COLUMN revision INTEGER;
                -- Which list of what is uploaded the user said yes to, as the server has it.
                ALTER TABLE signedIn ADD COLUMN consentVersion INTEGER;

                -- What this phone knew of the user's own visits on the server
                -- when their session ended, and which of them it has since read
                -- to be gone without having them in its outbox. So a phone
                -- signed in again, or with a backup in it, brings nothing back
                -- that another took away. Identifiers only.
                CREATE TABLE ownVisitMark (
                    userID TEXT NOT NULL,
                    remoteID TEXT NOT NULL,
                    revision INTEGER,
                    -- This phone took it back itself.
                    isGone INTEGER NOT NULL DEFAULT 0,
                    -- Which photo the server has (`SocialPaths.mark`).
                    photoMark TEXT,
                    -- When a read said that it is gone.
                    seenGoneAt TEXT,
                    PRIMARY KEY (userID, remoteID)
                ) STRICT;

                -- Plans the user was on when they were asked again: another
                -- time or place. That is told also when its maker is muted.
                CREATE TABLE movedPlan (
                    planID TEXT PRIMARY KEY NOT NULL
                ) STRICT;

                -- Chosen before there was a column to say so.
                UPDATE outbox SET again = 1
                WHERE pendingSince IS NOT NULL AND removal = 0 AND sent IS NOT NULL
                  AND (json_extract(sent, '$.deleted') OR (json_extract(sent, '$.audience') = 'close' AND json_extract(wanted, '$.audience') = 'friends'));
                -- Everything is read once more, for the revisions.
                UPDATE signedIn SET cursorAt = NULL, cursorID = NULL;
                """)
        }
        migrator.registerMigration("shared-again.social") { db in
            // When a read said that another phone shares it again after it was
            // taken back here. Until the journal has it too.
            try db.execute(sql: "ALTER TABLE outbox ADD COLUMN revivedAt TEXT")
        }
        migrator.registerMigration("first-read.social") { db in
            // The profile was made in this session: the server had nothing to read before.
            try db.execute(sql: "ALTER TABLE signedIn ADD COLUMN isNew INTEGER NOT NULL DEFAULT 0")
        }
        return migrator
    }

    /// The tables a session fills. Not the row that says which file this is,
    /// and not what is still owed to the server.
    private static let sessionTables = [
        "closeFriend", "noticeChoice", "replySeen", "movedPlan", "togetherOutbox", "togetherAnswer",
        "pawOutbox", "outbox", "reaction", "sharedVisit", "sharedPlace", "blockedProfile", "friendship", "profile", "signedIn",
    ]

    /// Ends a session on this phone. What it owed the server stays.
    static func deleteSessionRecords(_ db: Database) throws {
        for table in sessionTables {
            try db.execute(sql: "DELETE FROM \(table)")
        }
    }

    /// Everything but the row that says which file this is.
    static func deleteAllRecords(_ db: Database) throws {
        try deleteSessionRecords(db)
        try db.execute(sql: "DELETE FROM reportedVisit")
        try db.execute(sql: "DELETE FROM mutedFriend")
        try db.execute(sql: "DELETE FROM hiddenPerson")
        try db.execute(sql: "DELETE FROM owedRemoval")
        try db.execute(sql: "DELETE FROM owedChange")
        try db.execute(sql: "DELETE FROM ownVisitMark")
    }
}

/// The single row that says which social file this is.
struct SocialInfo: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "socialInfo"

    var id = 1
    var kind: LedgerKind
    var createdAt: Date
}

/// The single row for whoever is signed in on this phone.
struct SignedIn: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "signedIn"

    var id = 1
    var userID: SocialProfile.ID
    var handle: String?
    var displayName: String?
    var avatarPath: String?
    var signedInAt: Date
    var sharingSince: Date?
    var cursorAt: String?
    var cursorID: String?
    var feedSeenAt: Date?
    var failures = 0
    var retryAt: Date?
    var pulledAt: Date?
    var keepsEarlierShares = false
    var joinedAt: Date?
    var activitySeenAt: Date?
    var peopleEdition = 0
    var togetherEdition = 0
    var about = ""
    var isSuspended = false
    var pushDeviceID: String?
    var isFindable = true
    var consentVersion: Int?
    /// The profile was made in this session, so nothing was decided on another phone before it.
    var isNew = false

    /// Whether this phone has heard what the server has of the user's own
    /// visits. Until then nothing is shared: another phone may have taken it back.
    var knowsOwnVisits: Bool { pulledAt != nil || isNew }

    var profile: SocialProfile {
        SocialProfile(id: userID, handle: handle ?? "", displayName: displayName ?? "", avatarPath: avatarPath, about: about)
    }
    var session: SocialSession { SocialSession(userID: userID, handle: handle, displayName: displayName, joinedAt: joinedAt, consentVersion: consentVersion) }
    var cursor: SocialCursor? {
        cursorAt.flatMap { at in cursorID.map { SocialCursor(at: at, id: $0) } }
    }
}

/// One journal visit's standing with the server.
struct OutboxRow: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "outbox"

    var visitID: Visit.ID
    var remoteID: SharedVisit.ID
    var wanted: VisitUpload
    var sent: VisitUpload?
    var removal: Bool
    var photoName: String
    var thumbName: String
    var photoSentAt: Date?
    var thumbSentAt: Date?
    var stalePaths: [String]
    var revision: Int
    var pendingSince: Date?
    var touchedAt: Date?
    var goneAt: Date?
    var withdrawnAt: Date?
    var attempts: Int
    var nextAttemptAt: Date?
    /// The server won't take it as it is. It stays pending, and isn't sent.
    var refusedAt: Date?
    /// `SharedVisit.revision` as last read or confirmed.
    var serverRevision: Int?
    /// The user chose here to share it again, or with more people. Until the
    /// server has it, or the user chooses otherwise.
    var again = false
    /// Another phone chose who sees it, and the journal still has to be told.
    var takenAudience: SharedVisit.Audience?
    /// The server had a newer word on who sees it. It isn't sent until that was read.
    var changedAt: Date?
    /// Taken back here, and shared again on another phone since. Until the journal has that too.
    var revivedAt: Date?

    var isPending: Bool { pendingSince != nil }

    /// Whether a file that went up at `sentAt` can still be counted on. The
    /// server sweeps those that no visit names after two days.
    func isThere(_ path: String, sentAt: Date?, now: Date) -> Bool {
        guard let sentAt else { return false }
        if let sent, !sent.isDeleted, sent.photoPath == path || sent.thumbPath == path { return true }
        return now.timeIntervalSince(sentAt) < 86_400
    }

    /// The journal still says that nobody sees it, and that is the older word.
    var isRevivalUntold: Bool { revivedAt != nil && takenAudience != nil }
    var turn: OutboxTurn { OutboxTurn(visitID: visitID, revision: revision) }
}

/// One version of one visit, as a run of the outbox tries it.
struct OutboxTurn: Hashable, Sendable {
    var visitID: Visit.ID
    var revision: Int
}

/// Something the server still has to be told after the session that knew it
/// ended: take a visit back, remove files. Nothing but identifiers and paths.
struct OwedRemoval: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "owedRemoval"

    var userID: SocialProfile.ID
    var remoteID: SharedVisit.ID
    /// Whether the visit itself is to be taken back, or only files removed.
    var tombstone: Bool
    var paths: [String]
    var queuedAt: Date
}

extension OwedRemoval {
    /// Instead of a visit's identifier: the row holds profile pictures.
    static let avatars = SharedVisit.ID("avatar")
}

/// What this phone knew of one of the user's own visits on the server.
struct OwnVisitMark: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "ownVisitMark"

    var userID: SocialProfile.ID
    var remoteID: SharedVisit.ID
    var revision: Int?
    var isGone = false
    var photoMark: String?
    var seenGoneAt: Date?

    static func fetch(_ id: SharedVisit.ID, of user: SocialProfile.ID, _ db: Database) throws -> OwnVisitMark? {
        try fetchOne(db, key: ["userID": user.rawValue, "remoteID": id.rawValue])
    }
}

struct PawRow: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "pawOutbox"

    var visitID: SharedVisit.ID
    var kind: Reaction.Kind
    var isOn: Bool
    var queuedAt: Date
    var attempts: Int
    var nextAttemptAt: Date?
}

struct StoredReaction: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "reaction"

    var visitID: SharedVisit.ID
    var userID: SocialProfile.ID
    var kind: Reaction.Kind
    var createdAt: Date
}

/// One change to a plan, note, reply or the favourites, on its way up.
struct TogetherRow: Codable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "togetherOutbox"

    var number: Int64?
    var change: TogetherChange
    var queuedAt: Date
    var touchedAt: Date?
    /// A reply the server won't take. It shows as not sent, and isn't sent.
    var refusedAt: Date?

    mutating func didInsert(_ inserted: InsertionSuccess) { number = inserted.rowID }

    // Whole dates, as for the visits' outbox.
    static func databaseJSONEncoder(for column: String) -> JSONEncoder { JSONEncoder() }
    static func databaseJSONDecoder(for column: String) -> JSONDecoder { JSONDecoder() }
}

/// Something the user took back of a plan, a note or a reply, which the server
/// still has to be told after the session that knew it ended.
struct OwedChange: Codable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "owedChange"

    var number: Int64?
    var userID: SocialProfile.ID
    var change: TogetherChange
    var queuedAt: Date

    mutating func didInsert(_ inserted: InsertionSuccess) { number = inserted.rowID }
}

/// The single row with what the user wants to hear of.
struct NoticeRow: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "noticeChoice"

    var id = 1
    var choices: PushChoices
    var waiting: Bool
}

struct ReplySeen: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "replySeen"

    var visitID: SharedVisit.ID
    var personID: SocialProfile.ID
    var seenAt: Date
}

// The wire types use the server's key names, so their rows are written out by
// hand in the column names this file uses everywhere else.

extension SocialProfile: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "profile"

    public init(row: Row) throws {
        self.init(id: row["id"], handle: row["handle"], displayName: row["displayName"], avatarPath: row["avatarPath"], about: row["about"])
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["handle"] = handle
        container["displayName"] = displayName
        container["avatarPath"] = avatarPath
        container["about"] = about
    }
}

extension Friendship: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "friendship"

    public init(row: Row) throws {
        self.init(
            userID: row["userID"], status: Status(rawValue: row["status"]) ?? .pending, isRequestedByMe: row["requestedByMe"],
            createdAt: row["createdAt"], acceptedAt: row["acceptedAt"]
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["userID"] = userID
        container["status"] = status.rawValue
        container["requestedByMe"] = isRequestedByMe
        container["createdAt"] = createdAt
        container["acceptedAt"] = acceptedAt
    }
}

extension BlockedProfile: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "blockedProfile"

    public init(row: Row) throws {
        self.init(id: row["id"], handle: row["handle"], displayName: row["displayName"], blockedAt: row["blockedAt"])
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["handle"] = handle
        container["displayName"] = displayName
        container["blockedAt"] = blockedAt
    }
}

extension SharedPlace: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "sharedPlace"

    public init(row: Row) throws {
        self.init(
            id: row["id"],
            reference: PlaceReference(
                provider: PlaceReference.Provider(rawValue: row["provider"]) ?? .manual, providerPlaceID: row["providerPlaceID"],
                name: row["name"], coordinate: Self.coordinate(row), city: row["city"], category: row["category"]
            )
        )
    }

    fileprivate static func coordinate(_ row: Row) -> Coordinate? {
        guard let latitude: Double = row["latitude"], let longitude: Double = row["longitude"] else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["provider"] = reference.provider.rawValue
        container["providerPlaceID"] = reference.providerPlaceID
        container["name"] = reference.name
        container["latitude"] = reference.latitude
        container["longitude"] = reference.longitude
        container["city"] = reference.city
        container["category"] = reference.category
    }
}

/// Reactions live in their own table, so a visit read back from a row has none
/// until the store adds them.
extension SharedVisit: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "sharedVisit"

    public init(row: Row) throws {
        self.init(
            id: row["id"], userID: row["userID"], placeID: row["placeID"], visitedAt: row["visitedAt"], visibleAt: row["visibleAt"],
            note: row["note"], photoPath: row["photoPath"], thumbPath: row["thumbPath"], coordinate: SharedPlace.coordinate(row),
            placeLabel: row["placeLabel"], updatedAt: row["updatedAt"], isHidden: row["hidden"],
            audience: (row["audience"] as String?).flatMap(Audience.init(rawValue:)), revision: row["revision"]
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["userID"] = userID
        container["placeID"] = placeID
        container["visitedAt"] = visitedAt
        container["visibleAt"] = visibleAt
        container["note"] = note
        container["photoPath"] = photoPath
        container["thumbPath"] = thumbPath
        container["latitude"] = latitude
        container["longitude"] = longitude
        container["placeLabel"] = placeLabel
        container["updatedAt"] = updatedAt
        container["hidden"] = isHidden
        container["audience"] = audience?.rawValue
        container["revision"] = revision
    }
}
