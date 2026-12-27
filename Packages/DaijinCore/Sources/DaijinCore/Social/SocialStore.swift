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
    /// A visit may be this far ahead of the clock.
    static let clockSlack: TimeInterval = 300

    /// Who sees a visit: what the user chose, and until they choose, what the
    /// kind of place says.
    public static func audience(of visit: Visit, at place: Place?) -> Visit.Audience {
        visit.isAudienceChosen ? visit.audience : Visit.defaultAudience(at: place?.category)
    }

    /// Which friends a visit that is sent is for. What isn't plainly for all
    /// of them is for the close ones.
    public static func circle(of visit: Visit, at place: Place?) -> SharedVisit.Audience {
        audience(of: visit, at: place) == .friends ? .friends : .close
    }

    /// Whether a visit is sent to the server, for all friends or for the close ones.
    ///
    /// - Parameters:
    ///   - sharingSince: When the user signed in having said that earlier
    ///     visits stay private. Those are shared only once the user has said
    ///     since then who sees one. Changing anything else about it is no such
    ///     word. `nil` shares them all.
    ///   - isKeptFromBefore: The server already has this one from an earlier
    ///     session. It stays shared: signing in again takes nothing back.
    public static func shares(_ visit: Visit, at place: Place?, sharingSince: Date?, now: Date, isKeptFromBefore: Bool = false) -> Bool {
        guard !visit.isDeleted, let place, visit.placeID == place.id, let moment = visit.moment, !moment.isSample else { return false }
        // An Apple place is told by its identifier. One without it has only
        // Apple's own name and spot to go by, and those stay on the phone.
        guard place.origin != .apple || place.appleID?.isEmpty == false else { return false }
        guard audience(of: visit, at: place) != .onlyMe, visit.startedAt <= now + clockSlack else { return false }
        guard let sharingSince, visit.startedAt < sharingSince else { return true }
        return isKeptFromBefore || (visit.isAudienceChosen && visit.audienceChosenAt.map { $0 >= sharingSince } == true)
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
    /// erased first, but for what that person still owed the server; the same
    /// person signing in again keeps what is here.
    ///
    /// - Parameter keepsEarlierShares: Nobody was asked about earlier visits.
    ///   What the server already has of them stays shared.
    func begin(_ session: SocialSession, sharingSince: Date?, keepsEarlierShares: Bool = false, now: Date) async throws {
        try await writer.write { db in
            if var known = try SignedIn.fetchOne(db), known.userID == session.userID {
                known.handle = session.handle ?? known.handle
                known.displayName = session.displayName ?? known.displayName
                known.joinedAt = session.joinedAt ?? known.joinedAt
                known.isFindable = session.isFindable ?? known.isFindable
                try known.update(db)
                return
            }
            try Self.keepOwed(now: now, db)
            try SocialSchema.deleteSessionRecords(db)
            try SignedIn(
                userID: session.userID, handle: session.handle, displayName: session.displayName, signedInAt: now, sharingSince: sharingSince,
                keepsEarlierShares: keepsEarlierShares, joinedAt: session.joinedAt, isFindable: session.isFindable ?? true
            ).insert(db)
        }
    }

    /// The user's own answer about earlier visits, which replaces any guess.
    ///
    /// - Parameter keepsEarlierShares: What the server already has of earlier
    ///   visits stays shared, also when the others stay private.
    func setSharingSince(_ date: Date?, keepsEarlierShares: Bool = false) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE signedIn SET sharingSince = ?, keepsEarlierShares = ?", arguments: [date, keepsEarlierShares])
        }
    }

    /// Notes when the profile was made: said by the server, or just now.
    func setJoined(_ date: Date) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE signedIn SET joinedAt = ? WHERE joinedAt IS NULL", arguments: [date])
        }
    }

    func setProfile(_ profile: SocialProfile) async throws {
        try await writer.write { db in
            guard var known = try SignedIn.fetchOne(db), known.userID == profile.id else { return }
            known.handle = profile.handle
            known.displayName = profile.displayName
            known.avatarPath = profile.avatarPath
            known.about = profile.about
            try known.update(db)
            try profile.save(db)
        }
    }

    /// Removes everything kept here: the session, friends, their visits, the
    /// cursor, the outbox and what was still owed to the server. Only this
    /// file; the journal and the ledger are other files this class has no way
    /// to open.
    ///
    /// Friends' pictures are files the app keeps; `SocialSync.eraseEverything`
    /// removes those as well and is what the app should call.
    ///
    /// - Parameter keepingOwed: Leave what the server still has to be told to
    ///   remove: identifiers and paths, and nothing of what they stood for.
    public func eraseAllRecords(keepingOwed: Bool = false) async throws {
        try await writer.write { db in
            if keepingOwed {
                try SocialSchema.deleteSessionRecords(db)
                try db.execute(sql: "DELETE FROM reportedVisit")
                try db.execute(sql: "DELETE FROM mutedFriend")
                try db.execute(sql: "DELETE FROM hiddenPerson")
            } else { try SocialSchema.deleteAllRecords(db) }
        }
        // As for the ledger: shrinking the file is housekeeping.
        try? await writer.vacuum()
    }

    /// The account is gone from the server, and with it all that was owed for
    /// it. What someone else who used this phone still owes stays.
    func eraseAccount() async throws {
        try await writer.write { db in
            if let account = try SignedIn.fetchOne(db) {
                try OwedRemoval.filter(Column("userID") == account.userID).deleteAll(db)
                try OwedChange.filter(Column("userID") == account.userID).deleteAll(db)
                try db.execute(sql: "DELETE FROM mutedFriend WHERE userID = ?", arguments: [account.userID])
                try db.execute(sql: "DELETE FROM hiddenPerson WHERE userID = ?", arguments: [account.userID])
            }
            try SocialSchema.deleteSessionRecords(db)
        }
        try? await writer.vacuum()
    }

    /// Whether anything kept here still shows the picture at `path`.
    func shows(_ path: String) async throws -> Bool {
        try await writer.read { db in try Self.referencedPaths(db).contains(path) }
    }

    /// The session is over on this phone: signed out, or no longer taken by
    /// the server. Everything about friends goes. What the server still has
    /// to be told stays, as identifiers and paths, for when the same person
    /// is signed in again: a visit to take back, files to remove.
    func endSession(now: Date) async throws {
        try await writer.write { db in
            try Self.keepOwed(now: now, db)
            try SocialSchema.deleteSessionRecords(db)
        }
        try? await writer.vacuum()
    }

    /// Writes down what the outbox still owes the server and can't send now.
    private static func keepOwed(now: Date, _ db: Database) throws {
        guard let account = try SignedIn.fetchOne(db) else { return }
        for row in try TogetherRow.order(Column("number")).fetchAll(db) where row.change.isRemoval {
            var owed = OwedChange(userID: account.userID, change: row.change, queuedAt: row.queuedAt)
            try owed.insert(db)
        }
        let folder = account.userID.rawValue + "/"
        for row in try OutboxRow.fetchAll(db) where row.touchedAt != nil {
            var tombstone = false
            var paths = row.stalePaths
            if row.removal {
                tombstone = row.isPending
                if row.isPending { paths += [row.wanted.photoPath, row.wanted.thumbPath, row.sent?.photoPath ?? "", row.sent?.thumbPath ?? ""] }
            } else if row.isPending, let sent = row.sent {
                // The server has an older version than the journal, and this
                // phone can no longer put that right. It is taken back, and
                // sent again whole if it is still shared at the next sign-in.
                tombstone = true
                paths += [row.wanted.photoPath, row.wanted.thumbPath, sent.photoPath, sent.thumbPath]
            } else if row.isPending {
                // Never confirmed. Its files may be up, and the visit too if
                // only the answer was lost.
                tombstone = true
                paths += [row.wanted.photoPath, row.wanted.thumbPath]
            }
            paths = Array(Set(paths.filter { $0.hasPrefix(folder) })).sorted()
            guard tombstone || !paths.isEmpty else { continue }
            if var known = try OwedRemoval.fetchOne(db, key: ["userID": account.userID.rawValue, "remoteID": row.remoteID.rawValue]) {
                known.tombstone = known.tombstone || tombstone
                known.paths = Array(Set(known.paths).union(paths)).sorted()
                try known.update(db)
            } else {
                try OwedRemoval(userID: account.userID, remoteID: row.remoteID, tombstone: tombstone, paths: paths, queuedAt: now).insert(db)
            }
        }
    }

    /// What is owed to the server from this person's earlier sessions, oldest first.
    func owedRemovals(for userID: SocialProfile.ID) async throws -> [OwedRemoval] {
        try await writer.read { db in
            try OwedRemoval.filter(Column("userID") == userID).order(Column("queuedAt"), Column("remoteID")).fetchAll(db)
        }
    }

    /// The server did it, or has nothing of it. The copy of the visit the
    /// last read brought is no longer what the server has.
    ///
    /// - Parameter isGone: The server took the tombstone just now, so it comes
    ///   back in a read. By then the visit may be waiting here to be sent
    ///   again, and must not be taken for one deleted from another phone.
    func settle(_ owed: OwedRemoval, isGone: Bool, now: Date) async throws {
        try await writer.write { db in
            try OwedRemoval.deleteOne(db, key: ["userID": owed.userID.rawValue, "remoteID": owed.remoteID.rawValue])
            if owed.tombstone {
                try SharedVisit.filter(Column("id") == owed.remoteID && Column("userID") == owed.userID).deleteAll(db)
                if isGone, var row = try OutboxRow.filter(Column("remoteID") == owed.remoteID).fetchOne(db), !row.removal {
                    row.goneAt = now
                    try row.update(db)
                }
            }
        }
    }

    /// What this person took back of plans, notes and replies in earlier sessions, in order.
    func owedChanges(for userID: SocialProfile.ID) async throws -> [OwedChange] {
        try await writer.read { db in try OwedChange.filter(Column("userID") == userID).order(Column("number")).fetchAll(db) }
    }

    /// The server did it, has nothing of it, or never will.
    ///
    /// - Parameter isDone: It is gone there, so it goes from the last answer
    ///   too, and one asked for before this is out of date.
    func settle(_ owed: OwedChange, isDone: Bool) async throws {
        try await writer.write { db in
            try OwedChange.deleteOne(db, key: owed.number)
            guard isDone, let account = try SignedIn.fetchOne(db), account.userID == owed.userID else { return }
            if let answer = try Self.answer(db) {
                try Self.keep(answer.applying(owed.change, by: account.profile, at: owed.queuedAt, known: try Self.knownProfiles(account, db)), db)
            }
            try db.execute(sql: "UPDATE signedIn SET togetherEdition = togetherEdition + 1")
        }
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
        try await writer.write { db in try Self.queue(visit, at: place, now: now, db) }
    }

    /// The whole journal at once: every visit it has, and a tombstone for each
    /// one it no longer has. In one step, so a year of visits is one write.
    ///
    /// - Parameter held: Left as they are for now.
    /// - Returns: How many were queued.
    func queueAll(_ visits: [Visit], places: [Place.ID: Place], holding held: Set<Visit.ID>, now: Date) async throws -> Int {
        try await writer.write { db in
            var queued = 0
            for visit in visits where !held.contains(visit.id) {
                let decision = try Self.queue(visit, at: visit.placeID.flatMap { places[$0] }, now: now, db)
                if decision == .queued || decision == .removalQueued { queued += 1 }
            }
            let known = Set(visits.map(\.id))
            for id in try Visit.ID.fetchAll(db, sql: "SELECT visitID FROM outbox ORDER BY visitID") where !known.contains(id) {
                if try Self.queueRemoval(of: id, now: now, db) == .removalQueued { queued += 1 }
            }
            return queued
        }
    }

    private static func queue(_ visit: Visit, at place: Place?, now: Date, _ db: Database) throws -> ShareDecision {
        // Signed out, or no profile yet: nothing is queued and nothing forgotten.
        guard let account = try SignedIn.fetchOne(db), account.handle != nil else { return .notShared }
        let existing = try OutboxRow.fetchOne(db, key: visit.id)
        let remoteID = existing?.remoteID ?? SocialPaths.remoteID(for: visit.id)
        // The server's own copy, as the last read brought it.
        let known = try Self.ownCopy(remoteID, of: account.userID, db)
        // Also while it is on its way again: what an earlier session owed
        // took the server's copy away, and nobody asked for that.
        let isKeptFromBefore = account.keepsEarlierShares && (known != nil || existing.map { !$0.removal && ($0.sent != nil || $0.isPending) } == true)
        guard SharePolicy.shares(visit, at: place, sharingSince: account.sharingSince, now: now, isKeptFromBefore: isKeptFromBefore),
              let place, let moment = visit.moment else {
            return try Self.queueRemoval(existing, of: visit.id, remoteID: remoteID, known: known, account: account, now: now, db)
        }
        func upload(_ photoPath: String, _ thumbPath: String) -> VisitUpload {
            // At an Apple place the spot is where this user's own photo
            // was taken. The journal can't yet tell a name the user typed
            // from Apple's, so no label goes: Apple's name must not.
            // What it cost stays here also where the user wrote it into the line.
            VisitUpload(
                id: remoteID, place: PlaceReference(place), visitedAt: visit.startedAt,
                note: String(VisitPicture.withoutPrices(visit.note).prefix(VisitUpload.noteLimit)).trimmingCharacters(in: .whitespacesAndNewlines),
                photoPath: photoPath, thumbPath: thumbPath, coordinate: moment.coordinate, placeLabel: nil,
                audience: SharePolicy.circle(of: visit, at: place)
            )
        }
        func freshPaths() -> (String, String) {
            let token = SocialPaths.randomToken()
            return (
                SocialPaths.photo(user: account.userID, visit: remoteID, token: token),
                SocialPaths.thumb(user: account.userID, visit: remoteID, token: token)
            )
        }

        guard var row = try existing ?? Self.adopt(
            visit, moment: moment, place: PlaceReference(place), known: known, account: account, now: now, db
        ) else {
            let (photoPath, thumbPath) = freshPaths()
            try OutboxRow(
                visitID: visit.id, remoteID: remoteID, wanted: upload(photoPath, thumbPath), sent: nil, removal: false,
                photoName: moment.fileName, thumbName: moment.thumbName, stalePaths: [], revision: 1, pendingSince: now, attempts: 0
            ).insert(db)
            return .queued
        }

        // Deleted from another phone, and the journal hasn't been told yet
        // (`SocialSync.takeWithdrawals`). Nothing else brings it back.
        guard row.withdrawnAt == nil else { return .notShared }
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
        row.refusedAt = nil
        try row.update(db)
        return .queued
    }

    /// Visits that were taken back from another phone, until the journal says so too.
    func withdrawnVisits() async throws -> [Visit.ID] {
        try await writer.read { db in
            try Visit.ID.fetchAll(db, sql: "SELECT visitID FROM outbox WHERE withdrawnAt IS NOT NULL ORDER BY visitID")
        }
    }

    /// The journal has it as "Only me" now, so from here on it decides again.
    func withdrawalTaken(_ visitID: Visit.ID) async throws {
        try await writer.write { db in try db.execute(sql: "UPDATE outbox SET withdrawnAt = NULL WHERE visitID = ?", arguments: [visitID]) }
    }

    /// A visit the journal no longer has at all.
    func queueRemoval(of visitID: Visit.ID, now: Date) async throws -> ShareDecision {
        try await writer.write { db in try Self.queueRemoval(of: visitID, now: now, db) }
    }

    private static func queueRemoval(of visitID: Visit.ID, now: Date, _ db: Database) throws -> ShareDecision {
        guard let account = try SignedIn.fetchOne(db), account.handle != nil else { return .notShared }
        let existing = try OutboxRow.fetchOne(db, key: visitID)
        let remoteID = existing?.remoteID ?? SocialPaths.remoteID(for: visitID)
        return try queueRemoval(
            existing, of: visitID, remoteID: remoteID, known: try ownCopy(remoteID, of: account.userID, db), account: account, now: now, db
        )
    }

    /// The server's copy of one of this user's visits, if the last read had it.
    private static func ownCopy(_ remoteID: SharedVisit.ID, of me: SocialProfile.ID, _ db: Database) throws -> SharedVisit? {
        guard let known = try SharedVisit.fetchOne(db, key: remoteID), known.userID == me else { return nil }
        return known
    }

    /// The visit must not be with friends. If the server has it, or may have
    /// it, a tombstone is queued, whether or not this phone remembers sending
    /// it: the outbox is erased at sign-out, and the visit stays on the server.
    private static func queueRemoval(
        _ row: OutboxRow?, of visitID: Visit.ID, remoteID: SharedVisit.ID, known: SharedVisit?, account: SignedIn, now: Date, _ db: Database
    ) throws -> ShareDecision {
        if var row {
            if row.removal { return row.isPending ? .unchanged : .notShared }
            if row.touchedAt != nil {
                row.wanted = row.wanted.tombstone
                row.removal = true
                row.revision += 1
                row.pendingSince = now
                row.attempts = 0
                row.nextAttemptAt = nil
                row.refusedAt = nil
                try row.update(db)
                return .removalQueued
            }
            // Nothing was sent from this row. What the server may have from
            // before it is looked at next.
            try row.delete(db)
        }
        guard let known else { return .notShared }
        // Already owed from an earlier session: that tombstone goes before
        // anything else, and a second one would say nothing new.
        guard try OwedRemoval.filter(Column("userID") == account.userID && Column("remoteID") == remoteID && Column("tombstone") == true)
            .isEmpty(db) else { return .unchanged }
        let folder = account.userID.rawValue + "/"
        try OutboxRow(
            visitID: visitID, remoteID: remoteID,
            wanted: VisitUpload(
                id: remoteID, place: PlaceReference(provider: .manual, providerPlaceID: nil), visitedAt: known.visitedAt,
                photoPath: known.photoPath ?? "", thumbPath: known.thumbPath ?? "", isDeleted: true
            ),
            sent: nil, removal: true, photoName: "", thumbName: "",
            // The server's files, wherever this phone thinks its own went.
            stalePaths: [known.photoPath, known.thumbPath].compactMap(\.self).filter { $0.hasPrefix(folder) }.sorted(),
            revision: 1, pendingSince: now, touchedAt: now, attempts: 0
        ).insert(db)
        return .removalQueued
    }

    /// After signing in again, a visit the server already has is taken up
    /// where it was, so its photo isn't sent a second time under a new name.
    /// Not while a tombstone for it is still owed from an earlier session:
    /// that goes first, and the visit is then sent anew.
    private static func adopt(
        _ visit: Visit, moment: Moment, place wanted: PlaceReference, known: SharedVisit?, account: SignedIn, now: Date, _ db: Database
    ) throws -> OutboxRow? {
        guard let known, let photoPath = known.photoPath, let thumbPath = known.thumbPath,
              SocialPaths.isPhotoPath(photoPath, user: account.userID, visit: known.id, thumb: false),
              SocialPaths.isPhotoPath(thumbPath, user: account.userID, visit: known.id, thumb: true),
              let place = try SharedPlace.fetchOne(db, key: known.placeID),
              try OwedRemoval.filter(Column("userID") == account.userID && Column("remoteID") == known.id && Column("tombstone") == true)
                  .isEmpty(db) else { return nil }
        let remoteID = known.id
        let sent = VisitUpload(
            id: remoteID, place: wanted.isSameListing(as: place.reference) ? wanted : place.reference.asSent, visitedAt: known.visitedAt,
            note: known.note ?? "", photoPath: photoPath, thumbPath: thumbPath, coordinate: known.coordinate, placeLabel: known.placeLabel,
            audience: known.audience ?? .friends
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

    /// The next row with something to send or to clean up: what takes a visit
    /// back or removes files first, then the oldest. Not what the server
    /// refused: that waits for a change, or for the user.
    ///
    /// - Parameters:
    ///   - force: Also those still waiting out a failure.
    ///   - onlyRemovals: Tombstones and files to remove, nothing else.
    ///   - tried: Had their turn in this run.
    ///   - busy: On their way right now, so a newer version has to wait.
    func nextOutbox(now: Date, force: Bool, onlyRemovals: Bool, tried: Set<OutboxTurn>, busy: Set<Visit.ID>) async throws -> OutboxRow? {
        try await writer.read { db in
            // The keys alone: with a year of visits to send this is asked once for each.
            let keys = try Row.fetchCursor(db, sql: """
                SELECT visitID, revision FROM outbox
                WHERE (pendingSince IS NOT NULL OR stalePaths <> '[]') AND refusedAt IS NULL
                  AND (? OR nextAttemptAt IS NULL OR nextAttemptAt <= ?) AND (NOT ? OR removal OR pendingSince IS NULL)
                ORDER BY (removal OR pendingSince IS NULL) DESC, pendingSince, visitID
                """, arguments: [force, now, onlyRemovals])
            while let key = try keys.next() {
                let turn = OutboxTurn(visitID: key["visitID"], revision: key["revision"])
                if !tried.contains(turn), !busy.contains(turn.visitID) { return try OutboxRow.fetchOne(db, key: turn.visitID) }
            }
            return nil
        }
    }

    /// Written before the first call for a visit: from here on the server may
    /// know it, whatever happens to the answer.
    ///
    /// - Returns: `false` when the visit was taken back or changed since this
    ///   version of it was read. It must not be sent then.
    func markTouched(_ turn: OutboxTurn, now: Date) async throws -> Bool {
        try await writer.write { db in
            guard var row = try OutboxRow.fetchOne(db, key: turn.visitID), row.revision == turn.revision, !row.removal else { return false }
            if row.touchedAt == nil {
                row.touchedAt = now
                try row.update(db)
            }
            return true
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
                row.stalePaths = Array(Set(row.stalePaths).union([upload.photoPath, upload.thumbPath].filter { !$0.isEmpty })).sorted()
                row.goneAt = now
                try SharedVisit.deleteOne(db, key: upload.id)
            } else {
                row.goneAt = nil
            }
            if row.revision == revision {
                row.pendingSince = nil
                row.attempts = 0
                row.nextAttemptAt = nil
                row.refusedAt = nil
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

    /// The server wouldn't take it. Waits longer after each try. What the
    /// visit became meanwhile doesn't.
    func noteFailure(for visitID: Visit.ID, revision: Int, now: Date) async throws {
        try await writer.write { db in
            guard var row = try OutboxRow.fetchOne(db, key: visitID), row.revision == revision else { return }
            row.attempts += 1
            row.nextAttemptAt = now + SocialSync.backoff(afterFailures: row.attempts)
            try row.update(db)
        }
    }

    /// The server won't take this version, however often it is sent. It is
    /// kept, and stays where it is until the visit changes or `retry`.
    func noteRefusal(for visitID: Visit.ID, revision: Int, now: Date) async throws {
        try await writer.write { db in
            // Changed while it was on its way: the new version gets its turn.
            guard var row = try OutboxRow.fetchOne(db, key: visitID), row.revision == revision else { return }
            if row.isPending {
                row.refusedAt = now
                row.nextAttemptAt = nil
            } else {
                // The visit went through. Only its old files are still there.
                row.attempts += 1
                row.nextAttemptAt = now + SocialSync.backoff(afterFailures: row.attempts)
            }
            try row.update(db)
        }
    }

    /// The user asked for a refused visit to be sent as it is.
    func retry(_ visitID: Visit.ID) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE outbox SET refusedAt = NULL, attempts = 0, nextAttemptAt = NULL WHERE visitID = ?", arguments: [visitID])
        }
    }

    func dropOutbox(_ visitID: Visit.ID) async throws {
        _ = try await writer.write { db in try OutboxRow.deleteOne(db, key: visitID) }
    }

    // MARK: - Reactions

    /// Gives a paw or a want to a visit this phone holds, or takes it back.
    /// Shown at once, and queued for the server.
    func set(_ kind: Reaction.Kind, _ isOn: Bool, on visitID: SharedVisit.ID, now: Date) async throws {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), try SharedVisit.exists(db, key: visitID) else { throw SocialError.notFound }
            try Self.show(kind, isOn, by: account.userID, on: visitID, at: now, db)
            try PawRow(visitID: visitID, kind: kind, isOn: isOn, queuedAt: now, attempts: 0).save(db)
        }
    }

    private static func show(
        _ kind: Reaction.Kind, _ isOn: Bool, by me: SocialProfile.ID, on visitID: SharedVisit.ID, at date: Date, _ db: Database
    ) throws {
        let mine = StoredReaction.filter(Column("visitID") == visitID && Column("userID") == me && Column("kind") == kind.rawValue)
        if isOn {
            guard try mine.isEmpty(db) else { return }
            try StoredReaction(visitID: visitID, userID: me, kind: kind, createdAt: date).insert(db)
        } else {
            try mine.deleteAll(db)
        }
    }

    func duePaws(now: Date, force: Bool) async throws -> [PawRow] {
        try await writer.read { db in
            var request = PawRow.all()
            if !force { request = request.filter(Column("nextAttemptAt") == nil || Column("nextAttemptAt") <= now) }
            return try request.order(Column("queuedAt"), Column("visitID"), Column("kind")).fetchAll(db)
        }
    }

    private static func waiting(_ sent: PawRow, _ db: Database) throws -> PawRow? {
        try PawRow.filter(Column("visitID") == sent.visitID && Column("kind") == sent.kind.rawValue).fetchOne(db)
    }

    /// The server has it as `sent` said, unless it was changed again since.
    func pawSent(_ sent: PawRow) async throws {
        try await writer.write { db in
            guard let row = try Self.waiting(sent, db), row.isOn == sent.isOn else { return }
            try row.delete(db)
        }
    }

    /// The visit is gone or not this user's to see: it is taken back here too.
    func pawRefused(_ sent: PawRow) async throws {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), let row = try Self.waiting(sent, db), row.isOn == sent.isOn else { return }
            try row.delete(db)
            guard try SharedVisit.exists(db, key: sent.visitID) else { return }
            try Self.show(sent.kind, !sent.isOn, by: account.userID, on: sent.visitID, at: sent.queuedAt, db)
        }
    }

    func notePawFailure(_ sent: PawRow, now: Date) async throws {
        try await writer.write { db in
            guard var row = try Self.waiting(sent, db) else { return }
            row.attempts += 1
            row.nextAttemptAt = now + SocialSync.backoff(afterFailures: row.attempts)
            try row.update(db)
        }
    }

    /// The user reported this visit: it leaves their screens at once.
    func hideReported(_ visitID: SharedVisit.ID, now: Date) async throws {
        try await writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO reportedVisit (userID, visitID, reportedAt) SELECT userID, ?, ? FROM signedIn", arguments: [visitID, now])
        }
    }

    /// The list of what friends did was on screen. The server's clock may be
    /// ahead of this phone's, so what is in the list counts as seen whatever
    /// time it carries.
    public func markActivitySeen(now: Date = .now) async throws {
        try await writer.write { db in
            let newest = try Self.activity(limit: 1, db).first?.at
            try db.execute(sql: "UPDATE signedIn SET activitySeenAt = ?", arguments: [max(now, newest ?? now)])
        }
    }

    // MARK: - Applying what the server sent

    /// A visit that was deleted from another phone: whatever was waiting here
    /// is dropped, and the journal hears of it (`withdrawnVisits`).
    private static func withdraw(_ row: inout OutboxRow, now: Date) {
        row.removal = true
        row.wanted = row.wanted.tombstone
        row.sent = row.wanted
        row.pendingSince = nil
        row.withdrawnAt = now
    }

    /// What one page changed that the caller may want to act on.
    struct Applied: Sendable {
        var visitCount = 0
        var tombstoneCount = 0
        /// This phone's visits that were deleted from another phone.
        var withdrawn: [Visit.ID] = []
        /// Server paths of pictures nothing here shows any more: a visit that
        /// was deleted or hidden, a friend who is gone, a photo that changed.
        var unreferenced: [String] = []
    }

    /// Every picture path a friend's visit or a profile here points at.
    static func referencedPaths(_ db: Database) throws -> Set<String> {
        // People in a friend's plan are shown with their picture, friends or not.
        let inPlans = try answer(db)?.plans.flatMap(\.people).compactMap(\.profile.avatarPath) ?? []
        return Set(inPlans).union(try String.fetchAll(db, sql: """
            SELECT photoPath FROM sharedVisit WHERE photoPath IS NOT NULL
            UNION SELECT thumbPath FROM sharedVisit WHERE thumbPath IS NOT NULL
            UNION SELECT avatarPath FROM profile WHERE avatarPath IS NOT NULL
            UNION SELECT avatarPath FROM signedIn WHERE avatarPath IS NOT NULL
            """))
    }

    /// Takes in one page and moves the cursor, in one step. Pages must come
    /// in order. Nothing is written when someone else has signed in meanwhile.
    ///
    /// - A change this phone hasn't sent yet beats the server's copy of the visit.
    /// - A delete beats an edit, whichever side made it.
    /// - A visit's paws are a set, replaced by the server's.
    /// - Who is a friend and which place is which are the server's to say.
    ///
    /// - Parameter edition: `SignedIn.peopleEdition` from before the page was
    ///   asked for. When this phone accepted, removed or blocked someone since,
    ///   the page may still have the old list of friends.
    /// - Returns: `nil` when the page is too old to be taken; nothing was
    ///   written, and it has to be asked for again.
    func apply(_ page: SocialChanges, for userID: SocialProfile.ID, edition: Int? = nil, now: Date) async throws -> Applied? {
        try await writer.write { db in
            var applied = Applied()
            guard var account = try SignedIn.fetchOne(db), account.userID == userID else { return applied }
            if let edition, account.peopleEdition != edition { return nil }
            let me = account.userID
            let shownBefore = try Self.referencedPaths(db)

            for profile in page.profiles {
                try profile.save(db)
                if profile.id == me {
                    account.handle = profile.handle
                    account.displayName = profile.displayName
                    account.avatarPath = profile.avatarPath
                    account.about = profile.about
                }
            }
            for place in page.places { try place.save(db) }

            for var visit in page.visits {
                applied.visitCount += 1
                if visit.userID == me, let row = try OutboxRow.filter(Column("remoteID") == visit.id).fetchOne(db), row.isPending {
                    if row.removal {
                        // Deleted here and not yet sent: the server's copy doesn't come back,
                        // and whatever files it points at go with the tombstone.
                        var row = row
                        let theirs = [visit.photoPath, visit.thumbPath].compactMap(\.self).filter { $0.hasPrefix(me.rawValue + "/") }
                        if !Set(theirs).isSubset(of: row.stalePaths) {
                            row.stalePaths = Array(Set(row.stalePaths).union(theirs)).sorted()
                            try row.update(db)
                        }
                        try SharedVisit.deleteOne(db, key: visit.id)
                        continue
                    }
                    // Edited here and not yet sent: keep what this phone says.
                    visit.visitedAt = row.wanted.visitedAt
                    visit.note = row.wanted.note.isEmpty ? nil : row.wanted.note
                    visit.photoPath = row.wanted.photoPath
                    visit.thumbPath = row.wanted.thumbPath
                    visit.audience = row.wanted.audience
                }
                try visit.save(db)
                try StoredReaction.filter(Column("visitID") == visit.id).deleteAll(db)
                for reaction in visit.reactions {
                    try StoredReaction(visitID: visit.id, userID: reaction.userID, kind: reaction.kind, createdAt: reaction.createdAt).save(db)
                }
                for waiting in try PawRow.filter(Column("visitID") == visit.id).fetchAll(db) {
                    try Self.show(waiting.kind, waiting.isOn, by: me, on: visit.id, at: waiting.queuedAt, db)
                }
            }

            for tombstone in page.tombstones {
                applied.tombstoneCount += 1
                try SharedVisit.deleteOne(db, key: tombstone.id)
                try PawRow.filter(Column("visitID") == tombstone.id).deleteAll(db)
                guard var row = try OutboxRow.filter(Column("remoteID") == tombstone.id).fetchOne(db) else { continue }
                if row.goneAt != nil {
                    // This phone's own delete, coming back once.
                    row.goneAt = nil
                } else if !row.removal {
                    Self.withdraw(&row, now: now)
                    applied.withdrawn.append(row.visitID)
                }
                try row.update(db)
            }

            try Friendship.deleteAll(db)
            for friendship in page.friendships { try friendship.save(db) }
            try Self.keepClose(page.closeFriends, db)
            if account.isSuspended, !page.isSuspended {
                // What was refused meanwhile may have been refused for that alone.
                try db.execute(sql: "UPDATE outbox SET refusedAt = NULL, attempts = 0, nextAttemptAt = NULL WHERE refusedAt IS NOT NULL OR attempts > 0")
            }
            account.isSuspended = page.isSuspended
            try Self.dropStrangers(me: me, db)

            if let next = page.nextCursor {
                account.cursorAt = next.at
                account.cursorID = next.id
            }
            try account.update(db)
            applied.unreferenced = shownBefore.subtracting(try Self.referencedPaths(db)).sorted()
            return applied
        }
    }

    /// A read ran to its end.
    ///
    /// - Parameter seen: After a read from the very start, every visit it
    ///   brought. Whatever else is kept is something the server no longer has
    ///   (it forgets a deleted visit after thirty days) and is dropped. One of
    ///   the user's own among them was deleted from another phone.
    func finishPull(for userID: SocialProfile.ID, keepingOnly seen: Set<SharedVisit.ID>?, now: Date) async throws -> Applied {
        try await writer.write { db in
            var applied = Applied()
            guard var account = try SignedIn.fetchOne(db), account.userID == userID else { return applied }
            let shownBefore = try Self.referencedPaths(db)
            if let seen {
                for id in try SharedVisit.ID.fetchAll(db, sql: "SELECT id FROM sharedVisit") where !seen.contains(id) {
                    try SharedVisit.deleteOne(db, key: id)
                    // As in `apply`, the delete beats an edit that waits here.
                    guard var row = try OutboxRow.filter(Column("remoteID") == id).fetchOne(db), row.sent != nil, !row.removal, row.goneAt == nil
                    else { continue }
                    Self.withdraw(&row, now: now)
                    try row.update(db)
                    applied.withdrawn.append(row.visitID)
                }
                try Self.dropStrangers(me: userID, db)
            }
            account.pulledAt = now
            // The server answered, so nothing has to wait out a failure any more.
            account.failures = 0
            account.retryAt = nil
            try account.update(db)
            applied.unreferenced = shownBefore.subtracting(try Self.referencedPaths(db)).sorted()
            return applied
        }
    }

    /// Whether the server had one of the user's own visits that isn't among these.
    func hasOwn(besides seen: Set<SharedVisit.ID>) async throws -> Bool {
        try await writer.read { db in
            try SharedVisit.ID.fetchAll(db, sql: "SELECT id FROM sharedVisit WHERE userID = (SELECT userID FROM signedIn)").contains { !seen.contains($0) }
        }
    }

    /// The server just said who the two are to each other. A page asked for
    /// before that can't take it back (`apply`), and the screens don't wait
    /// for the next read. Someone this phone has no card of yet comes with that.
    func note(_ status: Friendship.Status, with id: SocialProfile.ID, now: Date) async throws {
        try await writer.write { db in
            guard try SignedIn.fetchCount(db) > 0 else { return }
            if var known = try Friendship.fetchOne(db, key: id), status == .accepted, known.status != .accepted {
                known.status = .accepted
                known.acceptedAt = now
                try known.update(db)
            }
            try Self.peopleChanged(db)
        }
    }

    /// Whatever was asked of the server before this is out of date.
    static func peopleChanged(_ db: Database) throws {
        try db.execute(sql: "UPDATE signedIn SET peopleEdition = peopleEdition + 1, togetherEdition = togetherEdition + 1")
    }

    /// Forgets one person at once, as after removing or blocking them. The
    /// next read confirms it.
    ///
    /// - Parameter isBlocked: They are also out of plans other friends made.
    /// - Returns: Server paths of their pictures, which nothing here shows now.
    @discardableResult
    func forget(_ id: SocialProfile.ID, isBlocked: Bool = false) async throws -> [String] {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), id != account.userID else { return [] }
            try Self.peopleChanged(db)
            let shownBefore = try Self.referencedPaths(db)
            if isBlocked, var answer = try Self.answer(db) {
                for index in answer.plans.indices where answer.plans[index].people.contains(where: { $0.id == id }) {
                    answer.plans[index].people.removeAll { $0.id == id }
                    // Someone else's plan goes on, with that person in it.
                    if answer.plans[index].ownerID != account.userID, answer.plans[index].ownerID != id { answer.plansWithBlocked.insert(answer.plans[index].id) }
                }
                try Self.keep(answer, db)
            }
            if isBlocked { try Self.unhide(id, db) }
            try Friendship.deleteOne(db, key: id)
            try StoredReaction.filter(Column("userID") == id).deleteAll(db)
            try Self.dropStrangers(me: account.userID, db)
            return shownBefore.subtracting(try Self.referencedPaths(db)).sorted()
        }
    }

    /// When a friendship ends, that person's visits go, then the places and
    /// people nothing here shows any more. Someone who only gave a paw to a
    /// friend's visit is an identifier, as the server sends them: no profile
    /// of theirs is kept.
    private static func dropStrangers(me: SocialProfile.ID, _ db: Database) throws {
        try db.execute(sql: """
            DELETE FROM sharedVisit
            WHERE userID <> ? AND userID NOT IN (SELECT userID FROM friendship WHERE status = 'accepted')
            """, arguments: [me])
        try dropOldMutes(me: me, db)
        try db.execute(sql: "DELETE FROM closeFriend WHERE friendID NOT IN (SELECT userID FROM friendship WHERE status = 'accepted')")
        try db.execute(sql: "DELETE FROM pawOutbox WHERE visitID NOT IN (SELECT id FROM sharedVisit)")
        try db.execute(sql: "DELETE FROM sharedPlace WHERE id NOT IN (SELECT placeID FROM sharedVisit)")
        try db.execute(sql: """
            DELETE FROM profile
            WHERE id <> ?
              AND id NOT IN (SELECT userID FROM friendship)
              AND id NOT IN (SELECT userID FROM sharedVisit)
            """, arguments: [me])
        try dropTogetherWithStrangers(db)
    }

    func replaceBlocked(_ blocked: [BlockedProfile]) async throws {
        try await writer.write { db in
            try BlockedProfile.deleteAll(db)
            for profile in blocked { try profile.save(db) }
        }
    }

    /// The user has looked at the feed as far as visits that became visible at
    /// `now`. Never goes back.
    public func markFeedSeen(now: Date = .now) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE signedIn SET feedSeenAt = max(coalesce(feedSeenAt, ''), ?)", arguments: [now])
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
        refusedAt = nil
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
