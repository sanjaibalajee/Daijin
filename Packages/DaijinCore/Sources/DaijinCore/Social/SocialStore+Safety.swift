import Foundation
import GRDB

/// Somebody the user reported, of whom nothing shows any more.
public struct HiddenPerson: Identifiable, Hashable, Codable, Sendable {
    public var id: SocialProfile.ID
    /// As they were called when they were reported.
    public var handle: String
    public var displayName: String
    public var hiddenAt: Date
}

extension HiddenPerson: FetchableRecord {
    enum CodingKeys: String, CodingKey {
        case id = "personID"
        case handle, displayName, hiddenAt
    }
}

// Reporting a person takes them off this user's screens at once, whether the
// moderator has looked or not. They aren't told, and stay a friend if they
// were one: only the user's own word brings them back, or blocks them.

extension SocialStore {
    /// Nothing of this person shows from now on, on this phone.
    ///
    /// - Parameter person: What they are called, for someone this phone has no card of.
    func hide(_ id: SocialProfile.ID, as person: SocialProfile?, now: Date) async throws {
        try await writer.write { db in
            guard let me = try SignedIn.fetchOne(db)?.userID, me != id else { return }
            let known = try SocialProfile.fetchOne(db, key: id) ?? person
            try db.execute(
                sql: "INSERT OR IGNORE INTO hiddenPerson (userID, personID, handle, displayName, hiddenAt) VALUES (?, ?, ?, ?, ?)",
                arguments: [me, id, known?.handle ?? "", known?.displayName ?? "", now]
            )
            try Self.mutesChanged(db)
        }
    }

    /// The user wants to see them again. Everything that is still on this phone is back at once.
    public func show(_ id: SocialProfile.ID) async throws {
        try await writer.write { db in try Self.unhide(id, db) }
    }

    /// Everyone hidden, the last one first.
    public func hiddenPeople() async throws -> [HiddenPerson] {
        try await writer.read { db in
            try HiddenPerson.fetchAll(db, sql: """
                SELECT personID, handle, displayName, hiddenAt FROM hiddenPerson
                WHERE userID = (SELECT userID FROM signedIn) ORDER BY hiddenAt DESC, personID
                """)
        }
    }

    /// Whose doings the server is not to tell this phone of.
    func silenced() async throws -> Set<SocialProfile.ID> {
        let hidden = try await writer.read { db in try Self.hiddenIDs(db) }
        return try await muted().union(hidden)
    }

    static func hiddenIDs(_ db: Database) throws -> Set<SocialProfile.ID> {
        try SocialProfile.ID.fetchSet(db, sql: "SELECT personID FROM hiddenPerson WHERE userID = (SELECT userID FROM signedIn)")
    }

    static func unhide(_ id: SocialProfile.ID, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM hiddenPerson WHERE personID = ? AND userID = (SELECT userID FROM signedIn)", arguments: [id])
        if db.changesCount > 0 { try mutesChanged(db) }
    }

    /// Friends whose plans, notes, replies and wishes may show.
    static func shownFriendIDs(_ db: Database) throws -> Set<SocialProfile.ID> {
        try friendIDs(db).subtracting(try hiddenIDs(db))
    }

    // MARK: - Found by search

    func setFindable(_ isFindable: Bool) async throws {
        try await writer.write { db in try db.execute(sql: "UPDATE signedIn SET isFindable = ?", arguments: [isFindable]) }
    }
}
