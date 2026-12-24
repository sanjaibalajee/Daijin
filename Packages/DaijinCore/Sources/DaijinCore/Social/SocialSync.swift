import Foundation
import GRDB

/// Moves things between this phone and the server: the session, what the
/// journal owes friends, and what friends have shared.
///
/// The phone is local-first. Nothing here waits for the network before the
/// journal changes, and every step is written down after it happened, so a run
/// cut short anywhere is simply run again: a photo already up is not sent
/// twice, a visit sent twice is one visit, and a tombstone sent twice is one
/// delete. Nothing here reads or writes an amount, and nothing is logged.
public actor SocialSync {
    /// What one run of the outbox did.
    public struct PushOutcome: Hashable, Sendable {
        /// Visits and paws the server confirmed.
        public var confirmed = 0
        /// Changes the server wouldn't take. Each waits longer before its next try.
        public var refused = 0
        /// Still queued when the run ended.
        public var waiting = 0
        /// Why the run stopped early: `.offline` or `.signedOut`.
        public var stoppedBy: SocialError?
        /// After `.offline`: not before this, unless forced.
        public var retryAt: Date?
    }

    /// What one read from the server brought.
    public struct PullOutcome: Hashable, Sendable {
        public var pageCount = 0
        public var visitCount = 0
        public var tombstoneCount = 0
        /// The user's own visits that were deleted from another phone. They
        /// are no longer shared; the app may set them to "Only me".
        public var withdrawn: [Visit.ID] = []
    }

    /// Thirty seconds after the first failure, doubling up to an hour.
    public static func backoff(afterFailures count: Int) -> TimeInterval {
        min(30 * pow(2, Double(max(count, 1) - 1)), 3600)
    }

    private let store: SocialStore
    private let backend: any SocialBackend
    private let photos: any SocialPhotoProviding
    private let pageSize: Int
    /// Changes whenever someone signs in or out, so a run that was waiting on
    /// the network meanwhile writes nothing for the wrong person.
    private var epoch = 0
    private var isPushing = false
    private var isPulling = false

    /// - Parameter pageSize: Visits and tombstones per read, 1 to 500.
    public init(store: SocialStore, backend: any SocialBackend, photos: any SocialPhotoProviding, pageSize: Int = 200) {
        self.store = store
        self.backend = backend
        self.photos = photos
        self.pageSize = pageSize
    }

    // MARK: - Session

    /// At launch: brings what this phone remembers in line with the session
    /// that is really there. A session that ended, or someone else's, leaves
    /// nothing of the old one behind.
    @discardableResult
    public func restore(now: Date = .now) async throws -> SocialSession? {
        let live = try await backend.session()
        let known = try await store.session()
        guard let live else {
            if known != nil { try await erase() }
            return nil
        }
        if known?.userID != live.userID {
            epoch += 1
            // Nothing says what the user chose, so earlier visits stay private.
            try await store.begin(live, sharingSince: now, now: now)
        }
        return try await store.session()
    }

    /// Signs in with what Sign in with Apple returned.
    ///
    /// - Parameter sharingEarlierVisits: The user's answer to whether visits
    ///   from before now go to friends as well. If not, only visits from now
    ///   on are queued, and earlier ones one by one when the user says so.
    @discardableResult
    public func signIn(with credential: AppleCredential, sharingEarlierVisits: Bool, now: Date = .now) async throws -> SocialSession {
        let session = try await backend.signIn(with: credential)
        epoch += 1
        try await store.begin(session, sharingSince: sharingEarlierVisits ? nil : now, now: now)
        try await store.setSharingSince(sharingEarlierVisits ? nil : now)
        return session
    }

    /// Changes the answer given at sign-in.
    public func setSharesEarlierVisits(_ shares: Bool, now: Date = .now) async throws {
        try await store.setSharingSince(shares ? nil : now)
    }

    /// Makes the profile, or changes its handle and name.
    @discardableResult
    public func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile {
        let profile = try await backend.saveProfile(draft)
        try await store.setProfile(profile)
        return profile
    }

    /// Signs out and erases everything about friends from this phone, whether
    /// or not the server could be told. The journal and the ledger are other
    /// files and are not touched.
    public func signOut() async throws {
        try? await backend.signOut()
        try await erase()
    }

    /// Deletes the account on the server, then erases everything about friends
    /// from this phone. If the server can't be reached nothing is erased.
    public func deleteAccount() async throws {
        try await backend.deleteAccount()
        try await erase()
    }

    private func erase() async throws {
        epoch += 1
        try await store.eraseAllRecords()
    }

    public func registerPushToken(_ registration: PushRegistration) async throws {
        try await backend.registerPushToken(registration)
    }

    // MARK: - From the journal

    /// Looks at one visit as the journal has it now and queues what follows:
    /// the visit, a newer version of it, a tombstone, or nothing. Call it after
    /// anything about a visit changes; calling it again changes nothing.
    ///
    /// A visit goes to friends only when someone is signed in with a profile,
    /// it has a place and a kept photo, and its audience is friends. Nothing
    /// from the sample journal is ever queued.
    @discardableResult
    public func note(_ visitID: Visit.ID, in journal: JournalStore, now: Date = .now) async throws -> ShareDecision {
        guard journal.kind == .personal, store.kind == .personal else { return .notShared }
        guard let visit = try await journal.visit(visitID) else { return try await store.queueRemoval(of: visitID, now: now) }
        let place = try await place(of: visit, in: journal)
        return try await store.queue(visit, at: place, now: now)
    }

    /// Looks at every visit in the journal, deleted ones too, and at visits
    /// the journal no longer has. Returns how many were queued. Run after
    /// signing in and at launch; it is what makes a missed `note` harmless.
    @discardableResult
    public func noteAll(in journal: JournalStore, now: Date = .now) async throws -> Int {
        guard journal.kind == .personal, store.kind == .personal else { return 0 }
        let visits = try await journal.writer.read { db in try Visit.order(Column("startedAt"), Column("id")).fetchAll(db) }
        var queued = 0
        for visit in visits {
            let decision = try await store.queue(visit, at: try await place(of: visit, in: journal), now: now)
            if decision == .queued || decision == .removalQueued { queued += 1 }
        }
        let known = Set(visits.map(\.id))
        for row in try await store.outbox() where !known.contains(row.visitID) {
            if try await store.queueRemoval(of: row.visitID, now: now) == .removalQueued { queued += 1 }
        }
        return queued
    }

    private func place(of visit: Visit, in journal: JournalStore) async throws -> Place? {
        guard let placeID = visit.placeID else { return nil }
        return try await journal.place(placeID)
    }

    // MARK: - Up

    /// Sends what is queued, oldest first: for each visit its photo, its
    /// thumbnail, then the row. Stops at the first sign of being offline and
    /// waits longer after each such stop.
    ///
    /// - Parameter force: The user asked, so don't wait out a failure.
    @discardableResult
    public func push(now: Date = .now, force: Bool = false) async throws -> PushOutcome {
        var outcome = PushOutcome()
        guard !isPushing else { return outcome }
        isPushing = true
        defer { isPushing = false }

        guard let account = try await store.signedIn(), account.handle != nil else {
            outcome.stoppedBy = .signedOut
            return outcome
        }
        if !force, let retryAt = account.retryAt, now < retryAt {
            outcome.stoppedBy = .offline
            outcome.retryAt = retryAt
            outcome.waiting = try await waitingCount()
            return outcome
        }
        let started = epoch
        do {
            for row in try await store.dueOutbox(now: now, force: force) {
                do {
                    try await send(row, now: now, epoch: started)
                    outcome.confirmed += 1
                } catch let error as SocialError where error != .offline && error != .signedOut {
                    try await store.noteFailure(for: row.visitID, now: now)
                    outcome.refused += 1
                }
            }
            for paw in try await store.duePaws(now: now, force: force) {
                do {
                    try await backend.push(.reaction(ReactionChange(visitID: paw.visitID, isRemoved: !paw.isOn)))
                    guard epoch == started else { throw SocialError.signedOut }
                    try await store.pawSent(paw)
                    outcome.confirmed += 1
                } catch SocialError.notFound {
                    try await store.pawRefused(paw)
                    outcome.refused += 1
                } catch let error as SocialError where error == .refused || error == .conflict {
                    try await store.notePawFailure(paw, now: now)
                    outcome.refused += 1
                }
            }
            if epoch == started { try await store.noteOnline() }
        } catch SocialError.offline {
            outcome.stoppedBy = .offline
            if epoch == started { outcome.retryAt = try await store.noteOffline(now: now) }
        } catch SocialError.signedOut {
            outcome.stoppedBy = .signedOut
        }
        outcome.waiting = try await waitingCount()
        return outcome
    }

    private func waitingCount() async throws -> Int {
        try await store.myProfile()?.waitingCount ?? 0
    }

    /// One visit's steps, each recorded once it has happened.
    private func send(_ row: OutboxRow, now: Date, epoch started: Int) async throws {
        func stillSameSession() throws {
            guard epoch == started else { throw SocialError.signedOut }
        }
        if row.isPending, row.removal {
            // Nothing was ever sent, so there is nothing to take back.
            guard row.touchedAt != nil else { return try await store.dropOutbox(row.visitID) }
            try await backend.push(.visit(row.wanted))
            try stillSameSession()
            try await store.acknowledge(row.wanted, for: row.visitID, revision: row.revision, now: now)
        } else if row.isPending {
            try await store.markTouched(row.visitID, now: now)
            if row.photoSentAt == nil || row.thumbSentAt == nil {
                let files: SocialPhotoFiles
                do {
                    files = try await photos.uploads(forPhoto: row.photoName, thumb: row.thumbName)
                } catch {
                    // The picture couldn't be made ready. Tried again later.
                    throw SocialError.notFound
                }
                if row.photoSentAt == nil { try await upload(files.photo, to: row.wanted.photoPath, for: row.visitID, now: now, epoch: started) }
                if row.thumbSentAt == nil { try await upload(files.thumb, to: row.wanted.thumbPath, for: row.visitID, now: now, epoch: started) }
            }
            try await backend.push(.visit(row.wanted))
            try stillSameSession()
            try await store.acknowledge(row.wanted, for: row.visitID, revision: row.revision, now: now)
        }
        // Files of an earlier photo, or of a visit that is gone, go last: the
        // server's row never points at a file that was already removed.
        guard let current = try await store.outboxRow(row.visitID), !current.isPending, !current.stalePaths.isEmpty else { return }
        try await backend.removePhotos(at: current.stalePaths)
        try stillSameSession()
        try await store.clearStale(current.stalePaths, for: row.visitID)
    }

    private func upload(_ file: URL, to path: String, for visitID: Visit.ID, now: Date, epoch started: Int) async throws {
        do {
            try await backend.uploadPhoto(from: file, to: path)
        } catch SocialError.conflict {
            // Already there from a try whose answer never arrived.
        }
        guard epoch == started else { throw SocialError.signedOut }
        try await store.markUploaded(path, for: visitID, now: now)
    }

    // MARK: - Down

    /// Reads everything that changed since last time, page by page, and takes
    /// each page in before asking for the next. Throws `SocialError`.
    @discardableResult
    public func pull(now: Date = .now) async throws -> PullOutcome {
        var outcome = PullOutcome()
        guard !isPulling else { return outcome }
        isPulling = true
        defer { isPulling = false }

        guard let account = try await store.signedIn() else { throw SocialError.signedOut }
        let started = epoch
        var cursor = account.cursor
        while true {
            let page = try await backend.changes(after: cursor, limit: pageSize)
            guard epoch == started else { break }
            let applied = try await store.apply(page, for: account.userID, now: now)
            outcome.pageCount += 1
            outcome.visitCount += applied.visitCount
            outcome.tombstoneCount += applied.tombstoneCount
            outcome.withdrawn += applied.withdrawn
            // A server that says "more" without moving on would never end.
            guard page.hasMore, let next = page.nextCursor, next != cursor else { break }
            cursor = next
        }
        return outcome
    }

    /// The usual round: read, look at the journal, send. Being offline is not
    /// an error here; it is in the outcome.
    @discardableResult
    public func refresh(journal: JournalStore, now: Date = .now, force: Bool = false) async throws -> (pull: PullOutcome?, push: PushOutcome) {
        var pulled: PullOutcome?
        do {
            pulled = try await pull(now: now)
        } catch SocialError.offline {
            // The outbox still gets its turn, and its own backoff.
        }
        try await noteAll(in: journal, now: now)
        return (pulled, try await push(now: now, force: force))
    }

    /// The local file for a friend's photo, fetched the first time it is
    /// asked for. A picture that ships with the app (`SocialPaths.isSample`)
    /// is not here: the app has it.
    public func photo(at path: String, in directory: URL) async throws -> URL {
        let file = directory.appending(path: path.replacing("/", with: "_"))
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { return file }
        guard !SocialPaths.isSample(path) else { throw SocialError.notFound }
        try await backend.fetchPhoto(at: path, to: file)
        return file
    }

    // MARK: - People

    public func findProfiles(handlePrefix: String) async throws -> [SocialProfile] {
        try await backend.findProfiles(handlePrefix: handlePrefix)
    }

    /// Asks someone to be a friend, or accepts if they had asked already.
    @discardableResult
    public func requestFriend(_ id: SocialProfile.ID, now: Date = .now) async throws -> Friendship.Status {
        let status = try await backend.requestFriend(id)
        await readAfterChange(now: now)
        return status
    }

    /// Accepts a request. The friend's visible visits arrive with the next read.
    public func acceptFriend(_ id: SocialProfile.ID, now: Date = .now) async throws {
        try await backend.acceptFriend(id)
        await readAfterChange(now: now)
    }

    /// Unfriends, declines, or takes a request back. What this phone held of
    /// them is dropped at once.
    public func removeFriend(_ id: SocialProfile.ID, now: Date = .now) async throws {
        try await backend.removeFriend(id)
        try await store.forget(id)
        await readAfterChange(now: now)
    }

    /// Blocks someone: the friendship ends and neither sees the other again.
    public func block(_ id: SocialProfile.ID, now: Date = .now) async throws {
        try await backend.block(id)
        try await store.forget(id)
        if let blocked = try? await backend.blockedProfiles() { try await store.replaceBlocked(blocked) }
        await readAfterChange(now: now)
    }

    public func unblock(_ id: SocialProfile.ID, now: Date = .now) async throws {
        try await backend.unblock(id)
        try await store.replaceBlocked(try await backend.blockedProfiles())
    }

    /// Fetches the "Blocked" list and keeps it for `SocialStore.blocked()`.
    @discardableResult
    public func refreshBlocked() async throws -> [BlockedProfile] {
        let blocked = try await backend.blockedProfiles()
        try await store.replaceBlocked(blocked)
        return blocked
    }

    public func report(_ report: SocialReport) async throws {
        try await backend.report(report)
    }

    /// Gives a paw to a friend's visit, or takes it back. It shows at once
    /// and is sent with the next run of the outbox.
    public func setPaw(_ isOn: Bool, on visitID: SharedVisit.ID, now: Date = .now) async throws {
        try await store.setPaw(isOn, on: visitID, now: now)
    }

    /// The server did what was asked; who is a friend now is its to say. If
    /// this read fails, the next one brings the same news.
    private func readAfterChange(now: Date) async {
        _ = try? await pull(now: now)
    }
}
