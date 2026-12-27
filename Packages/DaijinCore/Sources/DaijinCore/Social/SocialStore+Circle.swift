import Foundation
import GRDB

// The user's own list of close friends, and what they want to be told about.

extension SocialStore {
    // MARK: - Close friends

    /// Everyone on the user's list. Nobody on it knows, and this phone never
    /// learns whose lists the user is on.
    public func closeFriends() async throws -> Set<SocialProfile.ID> {
        try await writer.read { db in try SocialProfile.ID.fetchSet(db, sql: "SELECT friendID FROM closeFriend") }
    }

    static func keepClose(_ ids: [SocialProfile.ID], _ db: Database) throws {
        try db.execute(sql: "DELETE FROM closeFriend")
        for id in ids { try db.execute(sql: "INSERT OR IGNORE INTO closeFriend (friendID) VALUES (?)", arguments: [id]) }
    }

    /// The server has just taken it. A page asked for before that is out of date.
    func noteClose(_ id: SocialProfile.ID, _ isClose: Bool) async throws {
        try await writer.write { db in
            guard try SignedIn.fetchCount(db) > 0 else { return }
            try db.execute(sql: isClose ? "INSERT OR IGNORE INTO closeFriend (friendID) VALUES (?)" : "DELETE FROM closeFriend WHERE friendID = ?", arguments: [id])
            try Self.peopleChanged(db)
        }
    }

    // MARK: - Notices

    /// What the server was last told, or is about to be. `nil` before the first time.
    public func pushChoices() async throws -> PushChoices? {
        try await writer.read { db in try NoticeRow.fetchOne(db)?.choices }
    }

    /// - Parameter waiting: The server still has to be told.
    func keep(_ choices: PushChoices, waiting: Bool) async throws {
        try await writer.write { db in
            guard try SignedIn.fetchCount(db) > 0 else { throw SocialError.signedOut }
            try NoticeRow(choices: choices, waiting: waiting).save(db)
        }
    }

    func noticeRow() async throws -> NoticeRow? {
        try await writer.read { db in try NoticeRow.fetchOne(db) }
    }

    /// The server has `choices`, unless they were changed again since.
    func noticesSent(_ choices: PushChoices) async throws {
        try await writer.write { db in
            guard var row = try NoticeRow.fetchOne(db), row.choices == choices else { return }
            row.waiting = false
            try row.update(db)
        }
    }

    /// Who is muted or hidden has changed. Where the server sends the notices, it has to
    /// know whose to leave out.
    static func mutesChanged(_ db: Database) throws {
        guard try SignedIn.fetchOne(db)?.pushDeviceID != nil else { return }
        var row = try NoticeRow.fetchOne(db) ?? NoticeRow(choices: PushChoices(), waiting: true)
        row.waiting = true
        try row.save(db)
    }

    // MARK: - Pushes

    /// Whether the server tells this phone what friends did. While it does,
    /// the phone makes no notices of its own, or each would come twice.
    public func getsPushes() async throws -> Bool {
        try await writer.read { db in try SignedIn.fetchOne(db)?.pushDeviceID != nil }
    }

    /// The server has this phone's token, or no longer has it.
    func setPushDevice(_ deviceID: String?) async throws {
        try await writer.write { db in
            guard var account = try SignedIn.fetchOne(db) else { return }
            let isNew = account.pushDeviceID == nil && deviceID != nil
            account.pushDeviceID = deviceID
            try account.update(db)
            // From here on the server decides what is told, so it hears who is
            // muted or hidden. Nothing to say if nobody is and the choices are its own.
            let isMuting = try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM mutedFriend WHERE userID = ?) OR EXISTS (SELECT 1 FROM hiddenPerson WHERE userID = ?)",
                arguments: [account.userID, account.userID]
            ) ?? false
            if isNew, isMuting { try Self.mutesChanged(db) }
        }
    }
}
