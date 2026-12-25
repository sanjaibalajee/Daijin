import Foundation
import GRDB

/// What looking at one journal visit led to.
public enum ShareDecision: Hashable, Sendable {
    /// It will be sent, or sent again because it changed.
    case queued
    /// It was shared and no longer should be: a tombstone will be sent.
    case removalQueued
    /// The server already has it this way, or is about to.
    case unchanged
    /// It stays on this phone.
    case notShared
}

/// Which visits leave the phone. One function, so the outbox, the screens and
/// the tests can't disagree.
public enum SharePolicy {
    /// As on the server: a visit may be this far ahead of the clock.
    static let clockSlack: TimeInterval = 300

    /// Who sees a visit: what the user chose, and until they choose, what the
    /// kind of place says.
    public static func audience(of visit: Visit, at place: Place?) -> Visit.Audience {
        visit.isAudienceChosen ? visit.audience : Visit.defaultAudience(at: place?.category)
    }

    /// Whether a visit is sent to friends.
    ///
    /// - Parameters:
    ///   - sharingSince: When the user signed in having said that earlier
    ///     visits stay private. Those are shared only once the user picks
    ///     "Friends" on one and has touched it since. `nil` shares them all.
    public static func shares(_ visit: Visit, at place: Place?, sharingSince: Date?, now: Date) -> Bool {
        guard !visit.isDeleted, let place, visit.placeID == place.id, let moment = visit.moment, !moment.isSample else { return false }
        guard audience(of: visit, at: place) == .friends, visit.startedAt <= now + clockSlack else { return false }
        guard let sharingSince, visit.startedAt < sharingSince else { return true }
        return visit.isAudienceChosen && visit.updatedAt >= sharingSince
    }
}

/// Everything about friends that this phone keeps, in one SQLite file of its
/// own: who is signed in, friends and requests, friends' visits with their
/// places and paws, how far the phone has read, and what it still has to send.
///
/// It knows nothing of the journal's file or the ledger's, so erasing it at
/// sign-out can't reach either. Like the journal it never holds an amount.
public final class SocialStore: Sendable {
    public let kind: LedgerKind
    let writer: any DatabaseWriter

    /// Opens or creates the file at `url`. Refuses a file of another kind.
    public convenience init(url: URL, kind: LedgerKind, now: Date = .now) throws {
        try self.init(
            writer: DatabaseQueue(path: url.path(percentEncoded: false), configuration: Self.configuration),
            kind: kind,
            now: now
        )
    }

    /// A store that lives in memory, for tests and previews.
    public static func inMemory(kind: LedgerKind = .personal, now: Date = .now) throws -> SocialStore {
        try SocialStore(writer: DatabaseQueue(configuration: configuration), kind: kind, now: now)
    }

    private init(writer: any DatabaseWriter, kind: LedgerKind, now: Date) throws {
        self.writer = writer
        self.kind = kind
        try SocialSchema.migrator.migrate(writer)
        try writer.write { db in
            if let info = try SocialInfo.fetchOne(db) {
                guard info.kind == kind else { throw JournalError.wrongJournalKind }
            } else {
                try SocialInfo(kind: kind, createdAt: now).insert(db)
            }
        }
    }

    /// As for the ledger: no statement arguments in errors, and deleted rows
    /// are overwritten.
    private static var configuration: Configuration {
        var configuration = Configuration()
        configuration.label = "Daijin.Social"
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        return configuration
    }

    // MARK: - Session

    /// Who is signed in, as last heard. Read without the network.
    public func session() async throws -> SocialSession? {
        try await writer.read { db in try SignedIn.fetchOne(db)?.session }
    }

    func signedIn() async throws -> SignedIn? {
        try await writer.read { db in try SignedIn.fetchOne(db) }
    }

    /// Starts keeping things for `session`. Anything kept for someone else is
    /// erased first; the same person signing in again keeps what is here.
    func begin(_ session: SocialSession, sharingSince: Date?, now: Date) async throws {
        try await writer.write { db in
            if var known = try SignedIn.fetchOne(db), known.userID == session.userID {
                known.handle = session.handle ?? known.handle
                known.displayName = session.displayName ?? known.displayName
                try known.update(db)
                return
            }
            try SocialSchema.deleteAllRecords(db)
            try SignedIn(
                userID: session.userID, handle: session.handle, displayName: session.displayName, signedInAt: now, sharingSince: sharingSince
            ).insert(db)
        }
    }

    func setSharingSince(_ date: Date?) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE signedIn SET sharingSince = ?", arguments: [date])
        }
    }

    func setProfile(_ profile: SocialProfile) async throws {
        try await writer.write { db in
            guard var known = try SignedIn.fetchOne(db), known.userID == profile.id else { return }
            known.handle = profile.handle
            known.displayName = profile.displayName
            known.avatarPath = profile.avatarPath
            try known.update(db)
            try profile.save(db)
        }
    }

    /// Removes everything kept here: the session, friends, their visits, the
    /// cursor and the outbox. Only this file; the journal and the ledger are
    /// other files this class has no way to open.
    public func eraseAllRecords() async throws {
        try await writer.write { db in try SocialSchema.deleteAllRecords(db) }
        // As for the ledger: shrinking the file is housekeeping.
        try? await writer.vacuum()
    }

    // MARK: - Reaching the server

    /// The server couldn't be reached. Returns when to try again.
    func noteOffline(now: Date) async throws -> Date? {
        try await writer.write { db -> Date? in
            guard var known = try SignedIn.fetchOne(db) else { return nil }
            known.failures += 1
            known.retryAt = now + SocialSync.backoff(afterFailures: known.failures)
            try known.update(db)
            return known.retryAt
        }
    }

    func noteOnline() async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE signedIn SET failures = 0, retryAt = NULL WHERE failures <> 0 OR retryAt IS NOT NULL")
        }
    }

    // MARK: - Outbox

    /// Decides what one journal visit owes the server and writes that down.
    /// Doing it again with nothing changed changes nothing.
    func queue(_ visit: Visit, at place: Place?, now: Date) async throws -> ShareDecision {
        try await writer.write { db in
            // Signed out, or no profile yet: nothing is queued and nothing forgotten.
            guard let account = try SignedIn.fetchOne(db), account.handle != nil else { return .notShared }
            let existing = try OutboxRow.fetchOne(db, key: visit.id)
            guard SharePolicy.shares(visit, at: place, sharingSince: account.sharingSince, now: now), let place, let moment = visit.moment else {
                return try Self.queueRemoval(existing, now: now, db)
            }
            let remoteID = existing?.remoteID ?? SocialPaths.remoteID(for: visit.id)
            func upload(_ photoPath: String, _ thumbPath: String) -> VisitUpload {
                VisitUpload(
                    id: remoteID, place: PlaceReference(place), visitedAt: visit.startedAt,
                    note: String(visit.note.prefix(VisitUpload.noteLimit)).trimmingCharacters(in: .whitespacesAndNewlines),
                    photoPath: photoPath, thumbPath: thumbPath
                )
            }
            func freshPaths() -> (String, String) {
                let token = SocialPaths.randomToken()
                return (
                    SocialPaths.photo(user: account.userID, visit: remoteID, token: token),
                    SocialPaths.thumb(user: account.userID, visit: remoteID, token: token)
                )
            }

            guard var row = try existing ?? Self.adopt(visit, moment: moment, remoteID: remoteID, account: account, now: now, db) else {
                let (photoPath, thumbPath) = freshPaths()
                try OutboxRow(
                    visitID: visit.id, remoteID: remoteID, wanted: upload(photoPath, thumbPath), sent: nil, removal: false,
                    photoName: moment.fileName, thumbName: moment.thumbName, stalePaths: [], revision: 1, pendingSince: now, attempts: 0
                ).insert(db)
                return .queued
            }

            if let withdrawnAt = row.withdrawnAt {
                // Deleted from another phone. Only a change made since brings it back.
                guard visit.updatedAt > withdrawnAt else { return .notShared }
                row.withdrawnAt = nil
            }
            // Another photo, or coming back after a tombstone: new files under new names.
            let needsNewFiles = row.removal || row.photoName != moment.fileName || row.thumbName != moment.thumbName
            if needsNewFiles {
                if row.touchedAt != nil {
                    row.stalePaths = Array(Set(row.stalePaths).union([row.wanted.photoPath, row.wanted.thumbPath])).sorted()
                }
                let (photoPath, thumbPath) = freshPaths()
                row.wanted.photoPath = photoPath
                row.wanted.thumbPath = thumbPath
                row.photoName = moment.fileName
                row.thumbName = moment.thumbName
                row.photoSentAt = nil
                row.thumbSentAt = nil
            }
            let wanted = upload(row.wanted.photoPath, row.wanted.thumbPath)
            if !needsNewFiles, row.wanted == wanted, row.isPending || row.sent == wanted { return .unchanged }
            row.wanted = wanted
            row.removal = false
            row.revision += 1
            row.pendingSince = row.pendingSince ?? now
            row.attempts = 0
            row.nextAttemptAt = nil
            try row.update(db)
            return .queued
        }
    }

    /// A visit the journal no longer has at all.
    func queueRemoval(of visitID: Visit.ID, now: Date) async throws -> ShareDecision {
        try await writer.write { db in try Self.queueRemoval(try OutboxRow.fetchOne(db, key: visitID), now: now, db) }
    }

    private static func queueRemoval(_ row: OutboxRow?, now: Date, _ db: Database) throws -> ShareDecision {
        guard var row else { return .notShared }
        if row.removal { return row.isPending ? .unchanged : .notShared }
        // The server never heard of it, so there is nothing to take back.
        guard row.touchedAt != nil else {
            try row.delete(db)
            return .notShared
        }
        row.wanted = row.wanted.tombstone
        row.removal = true
        row.revision += 1
        row.pendingSince = now
        row.attempts = 0
        row.nextAttemptAt = nil
        try row.update(db)
        return .removalQueued
    }

    /// After signing in again, a visit the server already has is taken up
    /// where it was, so its photo isn't sent a second time under a new name.
    private static func adopt(
        _ visit: Visit, moment: Moment, remoteID: SharedVisit.ID, account: SignedIn, now: Date, _ db: Database
    ) throws -> OutboxRow? {
        guard let known = try SharedVisit.fetchOne(db, key: remoteID), known.userID == account.userID,
              let photoPath = known.photoPath, let thumbPath = known.thumbPath,
              SocialPaths.isPhotoPath(photoPath, user: account.userID, visit: remoteID, thumb: false),
              SocialPaths.isPhotoPath(thumbPath, user: account.userID, visit: remoteID, thumb: true),
              let place = try SharedPlace.fetchOne(db, key: known.placeID) else { return nil }
        let sent = VisitUpload(
            id: remoteID, place: place.reference, visitedAt: known.visitedAt, note: known.note ?? "", photoPath: photoPath, thumbPath: thumbPath
        )
        let row = OutboxRow(
            visitID: visit.id, remoteID: remoteID, wanted: sent, sent: sent, removal: false, photoName: moment.fileName,
            thumbName: moment.thumbName, photoSentAt: now, thumbSentAt: now, stalePaths: [], revision: 1, pendingSince: nil, touchedAt: now,
            attempts: 0
        )
        try row.insert(db)
        return row
    }

    func outboxRow(_ visitID: Visit.ID) async throws -> OutboxRow? {
        try await writer.read { db in try OutboxRow.fetchOne(db, key: visitID) }
    }

    func outbox() async throws -> [OutboxRow] {
        try await writer.read { db in try OutboxRow.order(Column("visitID")).fetchAll(db) }
    }

    /// Rows with something to send or to clean up, oldest first.
    /// - Parameter force: Also those still waiting out a failure.
    func dueOutbox(now: Date, force: Bool) async throws -> [OutboxRow] {
        try await writer.read { db in
            var request = OutboxRow.filter(Column("pendingSince") != nil || Column("stalePaths") != "[]")
            if !force { request = request.filter(Column("nextAttemptAt") == nil || Column("nextAttemptAt") <= now) }
            return try request.order(Column("pendingSince"), Column("visitID")).fetchAll(db)
        }
    }

    /// Written before the first call for a visit: from here on the server may
    /// know it, whatever happens to the answer.
    func markTouched(_ visitID: Visit.ID, now: Date) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE outbox SET touchedAt = ? WHERE visitID = ? AND touchedAt IS NULL", arguments: [now, visitID])
        }
    }

    /// One of the two files is up, if it is still the file this visit wants.
    func markUploaded(_ path: String, for visitID: Visit.ID, now: Date) async throws {
        try await writer.write { db in
            guard var row = try OutboxRow.fetchOne(db, key: visitID) else { return }
            if row.wanted.photoPath == path { row.photoSentAt = row.photoSentAt ?? now }
            if row.wanted.thumbPath == path { row.thumbSentAt = row.thumbSentAt ?? now }
            try row.update(db)
        }
    }

    /// The server confirmed `upload`. The row stops waiting unless the visit
    /// changed again while this was on its way.
    func acknowledge(_ upload: VisitUpload, for visitID: Visit.ID, revision: Int, now: Date) async throws {
        try await writer.write { db in
            guard var row = try OutboxRow.fetchOne(db, key: visitID) else { return }
            row.sent = upload
            if upload.isDeleted {
                // The files go next, and this phone's own tombstone will come back in a read.
                row.stalePaths = Array(Set(row.stalePaths).union([upload.photoPath, upload.thumbPath])).sorted()
                row.goneAt = now
            } else {
                row.goneAt = nil
            }
            if row.revision == revision {
                row.pendingSince = nil
                row.attempts = 0
                row.nextAttemptAt = nil
            }
            try row.update(db)
        }
    }

    func clearStale(_ paths: [String], for visitID: Visit.ID) async throws {
        try await writer.write { db in
            guard var row = try OutboxRow.fetchOne(db, key: visitID) else { return }
            row.stalePaths.removeAll { paths.contains($0) }
            if row.removal { (row.photoSentAt, row.thumbSentAt) = (nil, nil) }
            try row.update(db)
        }
    }

    /// The server wouldn't take it. Waits longer after each try.
    func noteFailure(for visitID: Visit.ID, now: Date) async throws {
        try await writer.write { db in
            guard var row = try OutboxRow.fetchOne(db, key: visitID) else { return }
            row.attempts += 1
            row.nextAttemptAt = now + SocialSync.backoff(afterFailures: row.attempts)
            try row.update(db)
        }
    }

    func dropOutbox(_ visitID: Visit.ID) async throws {
        _ = try await writer.write { db in try OutboxRow.deleteOne(db, key: visitID) }
    }

    // MARK: - Paws

    /// Gives a paw to a visit this phone holds, or takes it back. Shown at
    /// once, and queued for the server.
    func setPaw(_ isOn: Bool, on visitID: SharedVisit.ID, now: Date) async throws {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), try SharedVisit.exists(db, key: visitID) else { throw SocialError.notFound }
            try Self.showPaw(isOn, by: account.userID, on: visitID, at: now, db)
            try PawRow(visitID: visitID, isOn: isOn, queuedAt: now, attempts: 0).save(db)
        }
    }

    private static func showPaw(_ isOn: Bool, by me: SocialProfile.ID, on visitID: SharedVisit.ID, at date: Date, _ db: Database) throws {
        if isOn {
            guard try StoredReaction.filter(Column("visitID") == visitID && Column("userID") == me).isEmpty(db) else { return }
            try StoredReaction(visitID: visitID, userID: me, kind: .paw, createdAt: date).insert(db)
        } else {
            try StoredReaction.filter(Column("visitID") == visitID && Column("userID") == me).deleteAll(db)
        }
    }

    func duePaws(now: Date, force: Bool) async throws -> [PawRow] {
        try await writer.read { db in
            var request = PawRow.all()
            if !force { request = request.filter(Column("nextAttemptAt") == nil || Column("nextAttemptAt") <= now) }
            return try request.order(Column("queuedAt"), Column("visitID")).fetchAll(db)
        }
    }

    /// The server has the paw as `sent` said, unless it was changed again since.
    func pawSent(_ sent: PawRow) async throws {
        try await writer.write { db in
            guard let row = try PawRow.fetchOne(db, key: sent.visitID), row.isOn == sent.isOn else { return }
            try row.delete(db)
        }
    }

    /// The visit is gone or not this user's to see: the paw is taken back here too.
    func pawRefused(_ sent: PawRow) async throws {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), let row = try PawRow.fetchOne(db, key: sent.visitID), row.isOn == sent.isOn else { return }
            try row.delete(db)
            try Self.showPaw(!sent.isOn, by: account.userID, on: sent.visitID, at: sent.queuedAt, db)
        }
    }

    func notePawFailure(_ sent: PawRow, now: Date) async throws {
        try await writer.write { db in
            guard var row = try PawRow.fetchOne(db, key: sent.visitID) else { return }
            row.attempts += 1
            row.nextAttemptAt = now + SocialSync.backoff(afterFailures: row.attempts)
            try row.update(db)
        }
    }

    // MARK: - Applying what the server sent

    /// What one page changed that the caller may want to act on.
    struct Applied: Sendable {
        var visitCount = 0
        var tombstoneCount = 0
        /// This phone's visits that were deleted from another phone.
        var withdrawn: [Visit.ID] = []
    }

    /// Takes in one page and moves the cursor, in one step. Pages must come
    /// in order. Nothing is written when someone else has signed in meanwhile.
    ///
    /// - A change this phone hasn't sent yet beats the server's copy of the visit.
    /// - A delete beats an edit, whichever side made it.
    /// - A visit's paws are a set, replaced by the server's.
    /// - Who is a friend and which place is which are the server's to say.
    func apply(_ page: SocialChanges, for userID: SocialProfile.ID, now: Date) async throws -> Applied {
        try await writer.write { db in
            var applied = Applied()
            guard var account = try SignedIn.fetchOne(db), account.userID == userID else { return applied }
            let me = account.userID

            for profile in page.profiles {
                try profile.save(db)
                if profile.id == me {
                    account.handle = profile.handle
                    account.displayName = profile.displayName
                    account.avatarPath = profile.avatarPath
                }
            }
            for place in page.places { try place.save(db) }

            for var visit in page.visits {
                applied.visitCount += 1
                if visit.userID == me, let row = try OutboxRow.filter(Column("remoteID") == visit.id).fetchOne(db), row.isPending {
                    if row.removal {
                        // Deleted here and not yet sent: the server's copy doesn't come back.
                        try SharedVisit.deleteOne(db, key: visit.id)
                        continue
                    }
                    // Edited here and not yet sent: keep what this phone says.
                    visit.visitedAt = row.wanted.visitedAt
                    visit.note = row.wanted.note.isEmpty ? nil : row.wanted.note
                    visit.photoPath = row.wanted.photoPath
                    visit.thumbPath = row.wanted.thumbPath
                }
                try visit.save(db)
                try StoredReaction.filter(Column("visitID") == visit.id).deleteAll(db)
                for reaction in visit.reactions {
                    try StoredReaction(visitID: visit.id, userID: reaction.userID, kind: reaction.kind, createdAt: reaction.createdAt).save(db)
                }
                if let paw = try PawRow.fetchOne(db, key: visit.id) {
                    try Self.showPaw(paw.isOn, by: me, on: visit.id, at: paw.queuedAt, db)
                }
            }

            for tombstone in page.tombstones {
                applied.tombstoneCount += 1
                try SharedVisit.deleteOne(db, key: tombstone.id)
                try PawRow.deleteOne(db, key: tombstone.id)
                guard var row = try OutboxRow.filter(Column("remoteID") == tombstone.id).fetchOne(db) else { continue }
                if row.goneAt != nil {
                    // This phone's own delete, coming back once.
                    row.goneAt = nil
                } else if !row.removal {
                    // Deleted from another phone. Whatever was waiting here is dropped.
                    row.removal = true
                    row.wanted = row.wanted.tombstone
                    row.sent = row.wanted
                    row.pendingSince = nil
                    row.withdrawnAt = now
                    applied.withdrawn.append(row.visitID)
                }
                try row.update(db)
            }

            try Friendship.deleteAll(db)
            for friendship in page.friendships { try friendship.save(db) }
            try Self.dropStrangers(me: me, db)

            if let next = page.nextCursor {
                account.cursorAt = next.at
                account.cursorID = next.id
            }
            try account.update(db)
            return applied
        }
    }

    /// Forgets one person at once, as after removing or blocking them. The
    /// next read confirms it.
    func forget(_ id: SocialProfile.ID) async throws {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), id != account.userID else { return }
            try Friendship.deleteOne(db, key: id)
            try StoredReaction.filter(Column("userID") == id).deleteAll(db)
            try Self.dropStrangers(me: account.userID, db)
        }
    }

    /// When a friendship ends, that person's visits go, then the places and
    /// people nothing here shows any more.
    private static func dropStrangers(me: SocialProfile.ID, _ db: Database) throws {
        try db.execute(sql: """
            DELETE FROM sharedVisit
            WHERE userID <> ? AND userID NOT IN (SELECT userID FROM friendship WHERE status = 'accepted')
            """, arguments: [me])
        try db.execute(sql: "DELETE FROM pawOutbox WHERE visitID NOT IN (SELECT id FROM sharedVisit)")
        try db.execute(sql: "DELETE FROM sharedPlace WHERE id NOT IN (SELECT placeID FROM sharedVisit)")
        try db.execute(sql: """
            DELETE FROM profile
            WHERE id <> ?
              AND id NOT IN (SELECT userID FROM friendship)
              AND id NOT IN (SELECT userID FROM sharedVisit)
              AND id NOT IN (SELECT userID FROM reaction)
            """, arguments: [me])
    }

    func replaceBlocked(_ blocked: [BlockedProfile]) async throws {
        try await writer.write { db in
            try BlockedProfile.deleteAll(db)
            for profile in blocked { try profile.save(db) }
        }
    }

    /// The user has looked at the feed.
    public func markFeedSeen(now: Date = .now) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE signedIn SET feedSeenAt = ?", arguments: [now])
        }
    }
}

extension OutboxRow {
    init(
        visitID: Visit.ID, remoteID: SharedVisit.ID, wanted: VisitUpload, sent: VisitUpload?, removal: Bool, photoName: String,
        thumbName: String, photoSentAt: Date? = nil, thumbSentAt: Date? = nil, stalePaths: [String], revision: Int, pendingSince: Date?,
        touchedAt: Date? = nil, attempts: Int
    ) {
        self.visitID = visitID
        self.remoteID = remoteID
        self.wanted = wanted
        self.sent = sent
        self.removal = removal
        self.photoName = photoName
        self.thumbName = thumbName
        self.photoSentAt = photoSentAt
        self.thumbSentAt = thumbSentAt
        self.stalePaths = stalePaths
        self.revision = revision
        self.pendingSince = pendingSince
        self.touchedAt = touchedAt
        goneAt = nil
        withdrawnAt = nil
        self.attempts = attempts
        nextAttemptAt = nil
    }

    // The payloads are kept as JSON. Dates in them go in whole, so a payload
    // read back equals the one that was written.
    static func databaseJSONEncoder(for column: String) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    static func databaseJSONDecoder(for column: String) -> JSONDecoder {
        JSONDecoder()
    }
}
