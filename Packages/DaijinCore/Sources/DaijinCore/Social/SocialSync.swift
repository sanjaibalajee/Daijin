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
        /// Changes to plans, notes, replies or favourites the server refused.
        /// They won't be tried again, and no longer show: the user should hear of it.
        public var dropped: [TogetherChange] = []
        /// Replies the server refused. They show as not sent (`ReplyThread.Line.isNotSent`).
        public var refusedReplies: [ReplyDraft] = []
        /// The same for lines on plans (`PlanItem.Line.isNotSent`).
        public var refusedLines: [PlanLineDraft] = []
        /// Paws and wants for a visit that is gone. They no longer show.
        public var refusedReactions: [ReactionChange] = []
        /// Visits that were taken back, or are for close friends now, by another
        /// phone's word this one hadn't read. It has asked since, and
        /// `takeWithdrawals` tells the journal.
        public var changedElsewhere = 0
        /// Why the run stopped early: `.offline` or `.signedOut`.
        public var stoppedBy: SocialError?
        /// After `.offline`: not before this, unless forced.
        public var retryAt: Date?
        /// Nothing was tried: an earlier failure is being waited out until
        /// `retryAt`. That says nothing about the connection there is now.
        public var isResting = false

        /// The server was asked just now, and couldn't be reached.
        public var isOffline: Bool { stoppedBy == .offline && !isResting }
    }

    /// What one read from the server brought.
    public struct PullOutcome: Hashable, Sendable {
        public var pageCount = 0
        public var visitCount = 0
        public var tombstoneCount = 0
        /// The user's own visits that were taken back from another phone. They
        /// are no longer shared, and `takeWithdrawals` tells the journal.
        public var withdrawn: [Visit.ID] = []
    }

    /// Thirty seconds after the first failure, doubling up to an hour.
    public static func backoff(afterFailures count: Int) -> TimeInterval {
        min(30 * pow(2, Double(max(count, 1) - 1)), 3600)
    }

    /// The server tells friends of a deleted visit for thirty days, and only
    /// its owner after that. A phone that last read to the end longer ago than
    /// this reads everything again, and drops what the server no longer has.
    public static let fullReadAfter: TimeInterval = 25 * 86_400

    /// The server leaves what changed in the last two seconds out of what it
    /// answers. After this long a read has it.
    private static let settling: Duration = .milliseconds(2_500)

    let store: SocialStore
    let backend: any SocialBackend
    private let photos: any SocialPhotoProviding
    let cache: (any SocialPhotoCaching)?
    private let pageSize: Int
    /// Changes whenever someone signs in or out, so a run that was waiting on
    /// the network meanwhile writes nothing for the wrong person.
    private(set) var epoch = 0
    /// Pictures of people a search found. They aren't friends, so no row names
    /// them, and they are kept until the session ends.
    private var strangersPictures: Set<String> = []
    private var isPushing = false
    /// Something was to be sent while a run was under way: it goes round once more at its end.
    private var pushesAgain = false
    private var isPulling = false
    /// Profile pictures being changed right now: which one is in use is open until that is done.
    private var avatarsUnderWay = 0
    /// How often that was begun, so that a read from before says nothing of it.
    private var avatarChanges = 0
    /// Who is a friend changed while a read was running: it reads once more at its end.
    private var pullsAgain = false
    /// Pictures on their way, so that nobody asks for one a second time.
    private var fetching: [URL: Task<Void, any Error>] = [:]
    /// Changes to plans, notes, replies and favourites go up one after another.
    var lane: Task<Void, Never>?
    /// Changes whose sender waits for the answer, and what the server said to those it refused.
    var awaited: Set<Int64> = []
    /// The session whose first read is done and for which the journal was
    /// looked through after it. Only then is it known what is still to be taken back.
    private var lookedThrough: Int?
    var refusals: [Int64: SocialError] = [:]

    /// - Parameters:
    ///   - cache: Where the app keeps friends' pictures it has fetched. It is
    ///     told what to remove whenever a visit, a friend or the session goes.
    ///     Without one nothing is fetched through `photo(at:)`.
    ///   - pageSize: Visits and tombstones per read, 1 to 500.
    public init(
        store: SocialStore, backend: any SocialBackend, photos: any SocialPhotoProviding, cache: (any SocialPhotoCaching)? = nil,
        pageSize: Int = 200
    ) {
        self.store = store
        self.backend = backend
        self.photos = photos
        self.cache = cache
        self.pageSize = pageSize
    }

    // MARK: - Session

    /// At launch: brings what this phone remembers in line with the session
    /// that is really there. A session that ended, or someone else's, leaves
    /// nothing of the old one behind but what the server still has to be
    /// told: a visit to take back is not forgotten because a session lapsed.
    @discardableResult
    public func restore(now: Date = .now) async throws -> SocialSession? {
        let live = try await backend.session()
        let known = try await store.session()
        guard let live else {
            if known != nil { try await endSession(now: now) }
            return nil
        }
        if known?.userID != live.userID {
            epoch += 1
            // Nothing says what the user chose. Earlier visits stay private,
            // except those the server already has: nobody took them back.
            try await store.begin(live, sharingSince: now, keepsEarlierShares: true, now: now)
            await cache?.removeAllCached()
        } else {
            // Switched, or agreed to, on another phone.
            if let isFindable = live.isFindable { try await store.setFindable(isFindable) }
            if let version = live.consentVersion { try await store.setConsentVersion(version) }
        }
        return try await store.session()
    }

    /// Signs in with what Sign in with Apple returned.
    ///
    /// - Parameter sharingEarlierVisits: The user's answer to whether visits
    ///   from before now go to friends as well. If not, only visits from now
    ///   on are queued, and earlier ones one by one when the user says so.
    ///   What friends see from an earlier session stays with them either way.
    @discardableResult
    public func signIn(with credential: AppleCredential, sharingEarlierVisits: Bool, now: Date = .now) async throws -> SocialSession {
        let session = try await backend.signIn(with: credential)
        epoch += 1
        if try await store.session()?.userID != session.userID { await cache?.removeAllCached() }
        try await store.begin(session, sharingSince: sharingEarlierVisits ? nil : now, now: now)
        try await store.setSharingSince(sharingEarlierVisits ? nil : now, keepsEarlierShares: !sharingEarlierVisits)
        return session
    }

    /// Changes the answer given at sign-in.
    ///
    /// - Parameter keepingShared: With "no": whether earlier visits the server
    ///   already has stay with friends. At a new sign-in they do; switched off
    ///   later, they are taken back.
    public func setSharesEarlierVisits(_ shares: Bool, keepingShared: Bool = false, now: Date = .now) async throws {
        try await store.setSharingSince(shares ? nil : now, keepsEarlierShares: !shares && keepingShared)
    }

    /// Makes the profile, or changes its handle, name and line.
    @discardableResult
    public func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile {
        let isNew = try await store.session()?.hasProfile != true
        let profile = try await backend.saveProfile(draft)
        try await store.setProfile(profile)
        if isNew, let made = draft.consentAt {
            try await store.setJoined(made)
            // What the user has just agreed to is the list as this version of Daijin has it.
            if Agreement.version > 1 { try? await agree() }
        }
        return profile
    }

    /// The user said yes to what is uploaded as it is now. Ask when
    /// `MyProfile.needsAgreement`.
    public func agree() async throws {
        let started = epoch
        try await backend.agree(Agreement.version)
        guard epoch == started else { throw SocialError.signedOut }
        try await store.setConsentVersion(Agreement.version)
    }

    /// Everything the server holds about the user, as a JSON file's contents.
    /// It is theirs to keep: Daijin writes it nowhere by itself.
    public func exportMe() async throws -> Data { try await backend.exportMe() }

    public func handleStatus(_ handle: String) async throws -> HandleStatus {
        try await backend.handleStatus(handle)
    }

    /// Gives the profile a picture, or takes it away. The new one is up
    /// before the profile points at it, and the old file goes last. Whatever
    /// is cut short, the file that isn't used is removed: now, or after the
    /// next read, which says which one it is.
    ///
    /// - Parameter file: A JPEG of at most 1 MB.
    @discardableResult
    public func setAvatar(from file: URL?) async throws -> SocialProfile {
        guard let me = try await store.signedIn() else { throw SocialError.signedOut }
        let started = epoch
        avatarsUnderWay += 1
        avatarChanges += 1
        defer { avatarsUnderWay -= 1 }
        var path: String?
        let profile: SocialProfile
        do {
            if let file {
                let new = SocialPaths.avatar(user: me.userID, token: SocialPaths.randomToken())
                path = new
                try await store.oweAvatar(new, now: .now)
                try await backend.uploadPhoto(from: file, to: new)
            }
            profile = try await backend.setAvatar(path)
        } catch {
            // Without an answer the profile may point at it: a read has to say.
            if let path, let error = error as? SocialError, error != .offline, error != .signedOut, epoch == started { try? await removeAvatars([path]) }
            throw error
        }
        guard epoch == started else { throw SocialError.signedOut }
        try await store.setProfile(profile)
        if let path { try await store.settleAvatars([path]) }
        if let old = me.avatarPath, old != path, !SocialPaths.isSample(old) {
            await cache?.removeCached(paths: [old])
            try await store.oweAvatar(old, now: .now)
            try? await removeAvatars([old])
        }
        return profile
    }

    private func removeAvatars(_ paths: [String]) async throws {
        let started = epoch
        try await backend.removePhotos(at: paths)
        guard epoch == started else { return }
        try await store.settleAvatars(paths)
    }

    /// Whether people who search find this user. An invitation always does.
    public func setFindable(_ isFindable: Bool) async throws {
        let started = epoch
        try await backend.setFindable(isFindable)
        guard epoch == started else { throw SocialError.signedOut }
        try await store.setFindable(isFindable)
    }

    /// Signs out and erases everything about friends from this phone, the
    /// pictures included, whether or not the server could be told. The journal
    /// and the ledger are other files and are not touched.
    ///
    /// Visits that were waiting to be taken back, or to be for close friends
    /// only, are sent first, once. What doesn't get through is kept, as
    /// identifiers only, for when the same person signs in on this phone again.
    ///
    /// - Parameter patience: How long each of the things the server is
    ///   told may take. On a bad network the phone goes on without it.
    public func signOut(now: Date = .now, patience: Duration = .seconds(5)) async throws {
        // Two don't run at once, and one under way may not have what was chosen last.
        await Self.within(patience) { await self.waitForPush() }
        await Self.within(patience) { _ = try? await self.run(now: now, force: true, onlyRemovals: true) }
        let backend = backend
        // Before the session ends: afterwards the server wouldn't take it, and
        // would go on telling this phone about somebody who has left it.
        if let device = try await store.signedIn()?.pushDeviceID {
            await Self.within(patience) { try? await backend.removePushToken(deviceID: device) }
        }
        await Self.within(patience) { try? await backend.signOut() }
        try await endSession(now: now)
    }

    private func waitForPush() async {
        while isPushing, (try? await Task.sleep(for: .milliseconds(50))) != nil {}
    }

    /// Calls `work` off when it takes longer than this.
    private static func within(_ patience: Duration, _ work: @escaping @Sendable () async -> Void) async {
        let working = Task { await work() }
        let watch = Task {
            try await Task.sleep(for: patience)
            working.cancel()
        }
        await withTaskCancellationHandler { await working.value } onCancel: { working.cancel() }
        watch.cancel()
    }

    /// Deletes the account on the server, then erases everything about friends
    /// from this phone. If the server can't be reached nothing is erased.
    ///
    /// - Returns: Whether Apple heard of it. Where it `needsUser`, Daijin is
    ///   still under Sign in with Apple in the user's settings: tell them.
    @discardableResult
    public func deleteAccount() async throws -> AppleOutcome {
        let outcome = try await backend.deleteAccount()
        epoch += 1
        try await store.eraseAccount()
        await cache?.removeAllCached()
        return outcome
    }

    /// Erases everything about friends from this phone and tells no one: the
    /// session's rows, what was still owed to the server, and every picture of
    /// a friend's. For "erase everything on this phone". It does not sign out
    /// on the server and takes nothing back there; `signOut` and
    /// `deleteAccount` do.
    ///
    /// - Parameter keepingOwed: Keep what `signOut` couldn't take back, as
    ///   identifiers only, until the same person signs in on this phone again.
    ///   Forgetting it would leave with friends what the user took back.
    public func eraseEverything(keepingOwed: Bool = false) async throws {
        epoch += 1
        try await store.eraseAllRecords(keepingOwed: keepingOwed)
        await cache?.removeAllCached()
    }

    private func endSession(now: Date) async throws {
        epoch += 1
        strangersPictures = []
        try await store.endSession(now: now)
        await cache?.removeAllCached()
    }

    /// The server has this phone's token from here on, and tells it what
    /// friends did. The account's deletion takes the token along, and so does
    /// `signOut`.
    public func registerPushToken(_ registration: PushRegistration) async throws {
        let started = epoch
        guard try await store.session()?.hasProfile == true else { throw SocialError.signedOut }
        try await backend.registerPushToken(registration)
        guard epoch == started else { throw SocialError.signedOut }
        try await store.setPushDevice(registration.deviceID)
        try? await sendNotices()
    }

    /// Notifications were switched off, or this build no longer gets any. The
    /// server is told; if it can't be reached the phone still counts as
    /// getting them, so that this is tried again.
    public func removePushToken() async throws {
        guard let device = try await store.signedIn()?.pushDeviceID else { return }
        let started = epoch
        try await backend.removePushToken(deviceID: device)
        guard epoch == started else { return }
        try await store.setPushDevice(nil)
    }

    // MARK: - What the user wants to hear of

    /// Kept at once and sent to the server; if that can't be reached, with the
    /// next run of the outbox.
    public func setPushChoices(_ choices: PushChoices) async throws {
        try await store.keep(choices, waiting: true)
        do {
            try await sendNotices()
        } catch SocialError.offline {
            // It waits.
        }
    }

    private func sendNotices() async throws {
        guard let row = try await store.noticeRow(), row.waiting else { return }
        let started = epoch
        let silent = try await store.getsPushes() ? try await store.silenced().sorted { $0.rawValue < $1.rawValue } : nil
        try await backend.savePushChoices(row.choices, silent: silent)
        // Muted or hid somebody meanwhile: that goes with the next one.
        if let silent, try await store.silenced() != Set(silent) { return }
        guard epoch == started else { return }
        try await store.noticesSent(row.choices)
    }

    // MARK: - Close friends

    /// Puts a friend on the user's list, or takes them off. Taken off, the
    /// visits that are for close friends go from their phone as deleted ones
    /// do, with what they left on them.
    public func setCloseFriend(_ id: SocialProfile.ID, _ isClose: Bool, now: Date = .now) async throws {
        let started = epoch
        try await backend.setCloseFriend(id, isClose)
        guard epoch == started else { throw SocialError.signedOut }
        try await store.noteClose(id, isClose)
        if isClose {
            // A read already running has the old list and starts over.
            if isPulling { pullsAgain = true }
        } else {
            await readAfterChange(now: now)
        }
    }

    // MARK: - From the journal

    /// Looks at one visit as the journal has it now and queues what follows:
    /// the visit, a newer version of it, a tombstone, or nothing. Call it after
    /// anything about a visit changes; calling it again changes nothing.
    ///
    /// A visit goes to friends only when someone is signed in with a profile,
    /// it has a place and a kept photo, and it isn't "Only me". Nothing
    /// from the sample journal is ever queued.
    @discardableResult
    public func note(_ visitID: Visit.ID, in journal: JournalStore, now: Date = .now) async throws -> ShareDecision {
        guard journal.kind == .personal, store.kind == .personal else { return .notShared }
        try await takeWithdrawals(in: journal, now: now)
        guard let visit = try await journal.visit(visitID) else { return try await store.queueRemoval(of: visitID, now: now) }
        let place = try await place(of: visit, in: journal)
        return try await store.queue(visit, at: place, now: now)
    }

    /// Looks at every visit in the journal, deleted ones too, and at visits
    /// the journal no longer has. Returns how many were queued. Run after
    /// signing in and at launch; it is what makes a missed `note` harmless.
    ///
    /// - Parameter held: Visits to leave as they are for now: one deleted just
    ///   now, while its Undo still shows. Taking it back would cost its paws.
    ///   Asked for once the journal has been read, so a delete made while the
    ///   network was slow is held as well.
    @discardableResult
    public func noteAll(
        in journal: JournalStore, holding held: @Sendable () async -> Set<Visit.ID> = { [] }, now: Date = .now
    ) async throws -> Int {
        try await lookThrough(journal, holding: held, now: now).queued
    }

    /// `noteAll`, and which visits the journal has now changed because
    /// another phone said so (`takeWithdrawals`). Signed in again, some are
    /// only found here.
    public func lookThrough(
        _ journal: JournalStore, holding held: @Sendable () async -> Set<Visit.ID> = { [] }, now: Date = .now
    ) async throws -> (queued: Int, changed: [Visit.ID]) {
        guard journal.kind == .personal, store.kind == .personal else { return (0, []) }
        let started = epoch
        let knowsOwnVisits = try await store.signedIn()?.knowsOwnVisits == true
        var changed = try await takeWithdrawals(in: journal, now: now)
        let (visits, places) = try await journal.writer.read { db in
            (try Visit.order(Column("startedAt"), Column("id")).fetchAll(db), try Place.fetchAll(db))
        }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let queued = try await store.queueAll(visits, places: byID, holding: await held(), now: now)
        if knowsOwnVisits, epoch == started { lookedThrough = started }
        // Signed in again, a visit may turn out to have been taken back elsewhere, or shared again.
        let found = try await takeWithdrawals(in: journal, now: now)
        for id in found where !changed.contains(id) { changed.append(id) }
        return (queued, changed)
    }

    /// Visits friends don't see because they were made before the user signed
    /// in, and would if earlier visits were shared, newest first.
    /// `shareEarlierVisits` shares them.
    public func earlierVisits(in journal: JournalStore, now: Date = .now) async throws -> [Visit] {
        guard journal.kind == store.kind else { return [] }
        let (visits, places) = try await journal.writer.read { db in
            (try Visit.order(Column("startedAt").desc, Column("id")).fetchAll(db), try Place.fetchAll(db))
        }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let shared = try await store.sharedIDs()
        return visits.filter { visit in
            SharePolicy.shares(visit, at: visit.placeID.flatMap { byID[$0] }, sharingSince: nil, now: now)
                && !shared.contains(SocialPaths.remoteID(for: visit.id))
        }
    }

    /// The user changed their mind: earlier visits go to friends as well, all
    /// but those for "Only me". Returns how many were queued; `push` sends them.
    @discardableResult
    public func shareEarlierVisits(
        in journal: JournalStore, holding held: @Sendable () async -> Set<Visit.ID> = { [] }, now: Date = .now
    ) async throws -> Int {
        guard journal.kind == .personal, store.kind == .personal else { return 0 }
        try await setSharesEarlierVisits(true, now: now)
        return try await noteAll(in: journal, holding: held, now: now)
    }

    /// Tells the journal what another phone decided. Every visit that was taken
    /// back there is set to "Only me", and one that is for close friends only
    /// or for all friends since is set to that, also when it was taken back
    /// here before. Until that has happened nothing sends such a visit again,
    /// whatever else is changed about it; afterwards the user's own switch
    /// decides, as for any visit. Call it after anything that read from the
    /// server. Returns the visits the journal has now changed.
    @discardableResult
    public func takeWithdrawals(in journal: JournalStore, now: Date = .now) async throws -> [Visit.ID] {
        guard journal.kind == .personal, store.kind == .personal else { return [] }
        var changed: [Visit.ID] = []
        for id in try await store.withdrawnVisits() {
            if let visit = try await journal.visit(id) {
                // Deleted here as well. An Undo may bring it back, and then it is still taken back.
                if visit.isDeleted { continue }
                if visit.audience != .onlyMe || !visit.isAudienceChosen {
                    try await journal.setAudience(.onlyMe, for: id, now: now)
                    changed.append(id)
                }
            }
            try await store.withdrawalTaken(id)
        }
        for (id, audience, revivedAt) in try await store.takenAudiences() {
            if let revivedAt {
                if try await takeRevived(id, audience, since: revivedAt, in: journal, now: now) { changed.append(id) }
                continue
            }
            if let visit = try await journal.visit(id) {
                if visit.isDeleted { continue }
                let theirs: Visit.Audience = audience == .close ? .closeFriends : .friends
                // Made "Only me" here in the meantime: that goes to the server.
                if visit.audience != theirs || !visit.isAudienceChosen, !(visit.isAudienceChosen && visit.audience == .onlyMe) {
                    try await journal.setAudience(theirs, for: id, now: now)
                    changed.append(id)
                }
            }
            try await store.audienceTaken(id)
        }
        return changed
    }

    /// A visit that was taken back here and that another phone shares again.
    /// What the user said here since that was read stays. Returns whether the
    /// journal has changed.
    private func takeRevived(
        _ id: Visit.ID, _ audience: SharedVisit.Audience, since date: Date, in journal: JournalStore, now: Date
    ) async throws -> Bool {
        // Deleted here, it stays with friends all the same: that was the older word.
        guard let visit = try await journal.visit(id), !visit.isDeleted || visit.isDecided(after: date) else { return false }
        guard !visit.isDecided(after: date) else {
            try await store.audienceTaken(id)
            return false
        }
        let theirs: Visit.Audience = audience == .close ? .closeFriends : .friends
        let isNews = visit.audience != theirs || !visit.isAudienceChosen
        let told = try await isNews ? journal.setAudience(theirs, for: id, now: now) : visit
        try await store.audienceTaken(id)
        // At once, so that the next change here is told from what the server has.
        _ = try await store.queue(told, at: try await place(of: told, in: journal), now: now)
        return isNews
    }

    /// The user's own visits that the server has and `journal` doesn't: shared
    /// from another phone, or from a journal since erased. `noteAll` leaves
    /// them alone; a screen can list them and let the user take one back.
    public func sharedElsewhere(than journal: JournalStore) async throws -> [SharedVisit] {
        guard journal.kind == .personal, store.kind == .personal else { return [] }
        let ids = try await journal.writer.read { db in try Visit.ID.fetchAll(db, sql: "SELECT id FROM visit") }
        return try await store.sharedElsewhere(than: ids)
    }

    /// Takes back one of the user's own visits by the server's identifier,
    /// whether or not this phone's journal has it.
    @discardableResult
    public func withdraw(_ id: SharedVisit.ID, now: Date = .now) async throws -> ShareDecision {
        try await store.queueRemoval(of: Visit.ID(id.rawValue.uppercased()), isAsked: true, now: now)
    }

    private func place(of visit: Visit, in journal: JournalStore) async throws -> Place? {
        guard let placeID = visit.placeID else { return nil }
        return try await journal.place(placeID)
    }

    // MARK: - Up

    /// Sends what is queued. What takes a visit back goes first, one after
    /// another, then the visits, oldest first and up to three at a time: for
    /// each its photo and its thumbnail, then the row. A visit queued or taken
    /// back while this runs gets its turn in it. Stops at the first sign of
    /// being offline and waits longer after each such stop.
    ///
    /// - Parameter force: The user asked, so don't wait out a failure.
    @discardableResult
    public func push(now: Date = .now, force: Bool = false) async throws -> PushOutcome {
        try await run(now: now, force: force, onlyRemovals: false)
    }

    /// - Parameter onlyRemovals: Send what takes a visit back or leaves it to
    ///   fewer friends, and remove files, nothing else.
    private func run(now: Date, force: Bool, onlyRemovals: Bool) async throws -> PushOutcome {
        var outcome = PushOutcome()
        guard !isPushing else {
            pushesAgain = pushesAgain || !onlyRemovals
            return outcome
        }
        isPushing = true
        defer { isPushing = false }

        guard let account = try await store.signedIn(), account.handle != nil else {
            outcome.stoppedBy = .signedOut
            return outcome
        }
        if !force, let retryAt = account.retryAt, now < retryAt {
            outcome.stoppedBy = .offline
            outcome.retryAt = retryAt
            outcome.isResting = true
            outcome.waiting = try await waitingCount()
            return outcome
        }
        // A stopped account may change nothing. All of it waits until a read
        // says that it is taken again.
        guard !account.isSuspended else {
            outcome.waiting = try await waitingCount()
            return outcome
        }
        let started = epoch
        do {
            try await sendOwed(of: account.userID, into: &outcome, now: now, epoch: started)
            var tried: Set<OutboxTurn> = []
            repeat {
                pushesAgain = false
                let changedBefore = outcome.changedElsewhere
                // Before the first read nothing is shared (`SignedIn.knowsOwnVisits`).
                let isHeldBack = onlyRemovals || !account.knowsOwnVisits
                try await sendVisits(trying: &tried, into: &outcome, now: now, force: force, onlyRemovals: isHeldBack, epoch: started)
                if onlyRemovals, try await sendNarrowings(into: &outcome, now: now, epoch: started) {
                    try await sendVisits(trying: &tried, into: &outcome, now: now, force: force, onlyRemovals: true, epoch: started)
                }
                if outcome.changedElsewhere > changedBefore, !onlyRemovals, epoch == started {
                    // The newer word is read, and what is left of the edit goes with it:
                    // another line on a visit that is for close friends now.
                    await readAfterChange(now: now)
                    pushesAgain = true
                }
                if !onlyRemovals {
                    try await sendReactions(into: &outcome, now: now, force: force, epoch: started)
                    do {
                        try await sendNotices()
                    } catch let error as SocialError where error != .offline && error != .signedOut {
                        // The visits don't wait for this.
                        outcome.refused += 1
                    }
                }
                let changes = try await sendChanges(onlyRemovals: onlyRemovals, epoch: started)
                outcome.confirmed += changes.sent
                outcome.refusedReplies += changes.refusedReplies
                outcome.refusedLines += changes.refusedLines
                outcome.refused += changes.refusedReplies.count + changes.refusedLines.count
                // Taking away what is gone already is no failure.
                for (change, error) in changes.refused where error != .notFound || !change.isRemoval {
                    outcome.refused += 1
                    outcome.dropped.append(change)
                }
                if let error = changes.stoppedBy { throw error }
            } while pushesAgain && !onlyRemovals && epoch == started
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

    /// The session ends, and all friends still see what is for close friends
    /// only by now. Just that is sent, on what the server has: a new picture
    /// or line could be refused, or take too long. One the server won't take is
    /// taken back instead.
    ///
    /// - Returns: Whether there is something to take back now.
    private func sendNarrowings(into outcome: inout PushOutcome, now: Date, epoch started: Int) async throws -> Bool {
        var takesBack = false
        for row in try await store.waitingNarrowings() {
            guard var upload = row.sent else { continue }
            upload.audience = .close
            do {
                let revision = try await backend.save(upload, revision: row.serverRevision, again: false)
                guard epoch == started else { throw SocialError.signedOut }
                // Whatever else was changed is still waiting. No version of a row is 0.
                try await store.acknowledge(
                    upload, for: row.visitID, revision: upload == row.wanted ? row.revision : 0, serverRevision: revision, now: now
                )
                outcome.confirmed += 1
            } catch let error as SocialError where error != .offline && error != .signedOut {
                guard epoch == started else { throw SocialError.signedOut }
                _ = try await store.queueRemoval(of: row.visitID, isAsked: true, now: now)
                takesBack = true
            }
        }
        return takesBack
    }

    /// What earlier sessions still owed goes first. Not before the journal was
    /// looked through: a visit that is still shared is put right by sending it
    /// as it is now, and then nothing is owed for it (`SocialStore.queue`).
    private func sendOwed(of me: SocialProfile.ID, into outcome: inout PushOutcome, now: Date, epoch started: Int) async throws {
        for owed in try await store.owedRemovals(for: me) where !owed.tombstone || lookedThrough == started {
            do {
                if owed.tombstone {
                    try await backend.push(.visit(VisitUpload(
                        id: owed.remoteID, place: PlaceReference(provider: .manual, providerPlaceID: nil), visitedAt: owed.queuedAt,
                        photoPath: "", thumbPath: "", isDeleted: true
                    )))
                }
                if !owed.paths.isEmpty { try await backend.removePhotos(at: owed.paths) }
                guard epoch == started else { throw SocialError.signedOut }
                try await store.settle(owed, isGone: owed.tombstone, now: now)
                outcome.confirmed += 1
            } catch SocialError.notFound {
                // Nothing of it is there.
                try await store.settle(owed, isGone: false, now: now)
            } catch let error as SocialError where error != .offline && error != .signedOut {
                // Kept, and tried again with the next run.
                outcome.refused += 1
            }
        }
        for owed in try await store.owedChanges(for: me) {
            do {
                try await backend.send(owed.change)
                guard epoch == started else { throw SocialError.signedOut }
                try await store.settle(owed, isDone: true)
                outcome.confirmed += 1
            } catch SocialError.notFound {
                try await store.settle(owed, isDone: true)
            } catch SocialError.refused {
                // The server's answer stands, and shows again.
                try await store.settle(owed, isDone: false)
                outcome.refused += 1
            } catch let error as SocialError where error != .offline && error != .signedOut {
                outcome.refused += 1
            }
        }
    }

    /// How one visit fared.
    private enum Fate: Sendable {
        case confirmed, refused
        /// Another phone decided who sees it, and this one hadn't read that.
        case changed
        /// It was taken back or changed on its way. What it is now gets its own turn.
        case outdated
        /// `.offline` or `.signedOut`: nothing more is started.
        case stopped(SocialError)
    }

    private static let visitsAtOnce = 3

    /// - Parameter tried: Each version of a visit has one turn in a run.
    private func sendVisits(
        trying tried: inout Set<OutboxTurn>, into outcome: inout PushOutcome, now: Date, force: Bool, onlyRemovals: Bool, epoch started: Int
    ) async throws {
        let before = tried
        let (fates, after) = try await withThrowingTaskGroup(
            of: (Visit.ID, Fate).self, returning: ([Fate], Set<OutboxTurn>).self
        ) { group in
            var fates: [Fate] = [], had = before
            // On their way. Never the same visit twice at once.
            var busy: Set<Visit.ID> = []
            var isStopped = false
            func note(_ fate: Fate) {
                fates.append(fate)
                if case .stopped = fate { isStopped = true }
            }
            while true {
                if !isStopped, busy.count < Self.visitsAtOnce,
                   let row = try await store.nextOutbox(now: now, force: force, onlyRemovals: onlyRemovals, tried: had, busy: busy) {
                    had.insert(row.turn)
                    if row.removal || !row.isPending {
                        note(try await turn(of: row, now: now, epoch: started))
                    } else {
                        busy.insert(row.visitID)
                        group.addTask { try await (row.visitID, self.turn(of: row, now: now, epoch: started)) }
                    }
                } else if let (id, fate) = try await group.next() {
                    busy.remove(id)
                    note(fate)
                } else {
                    return (fates, had)
                }
            }
        }
        tried = after
        var stoppedBy: SocialError?
        for fate in fates {
            switch fate {
            case .confirmed: outcome.confirmed += 1
            case .refused: outcome.refused += 1
            case .changed: outcome.changedElsewhere += 1
            case .outdated: break
            case .stopped(let error): if stoppedBy != .signedOut { stoppedBy = error }
            }
        }
        if let stoppedBy { throw stoppedBy }
    }

    private func turn(of row: OutboxRow, now: Date, epoch started: Int) async throws -> Fate {
        do {
            return try await send(row, now: now, epoch: started) ? .confirmed : .outdated
        } catch let error as SocialError {
            if error == .offline || error == .signedOut { return .stopped(error) }
            if error == .visitChanged {
                try await store.noteChanged(for: row.visitID, revision: row.revision, now: now)
                return .changed
            }
            if Self.isFinal(error, for: row) {
                try await store.noteRefusal(for: row.visitID, revision: row.revision, now: now)
            } else {
                try await store.noteFailure(for: row.visitID, revision: row.revision, now: now)
            }
            return .refused
        }
    }

    private func sendReactions(into outcome: inout PushOutcome, now: Date, force: Bool, epoch started: Int) async throws {
        for paw in try await store.duePaws(now: now, force: force) {
            let change = ReactionChange(visitID: paw.visitID, kind: paw.kind, isRemoved: !paw.isOn)
            do {
                try await backend.push(.reaction(change))
                guard epoch == started else { throw SocialError.signedOut }
                try await store.pawSent(paw)
                outcome.confirmed += 1
            } catch SocialError.notFound {
                try await store.pawRefused(paw)
                outcome.refused += 1
                // Taking one back from a visit that is gone is no failure.
                if paw.isOn { outcome.refusedReactions.append(change) }
            } catch let error as SocialError where error != .offline && error != .signedOut {
                try await store.notePawFailure(paw, now: now)
                outcome.refused += 1
            }
        }
    }

    /// How often a visit is tried whose photo can't be made ready, or whose
    /// place the server doesn't have.
    static let triesBeforeRefused = 5

    /// Whether sending the same thing again is of no use. What takes a visit
    /// back is never given up, and tomorrow has a new day's worth.
    private static func isFinal(_ error: SocialError, for row: OutboxRow) -> Bool {
        guard row.isPending, !row.removal else { return false }
        return switch error {
        case .refused: true
        case .notFound, .conflict: row.attempts + 1 >= triesBeforeRefused
        case .offline, .signedOut, .tooMany, .askedRecently, .visitChanged, .halfDeleted: false
        }
    }

    /// Sends a refused visit once more as it is, with the next run. A change
    /// to the visit does the same by itself.
    public func retry(_ visitID: Visit.ID) async throws {
        try await store.retry(visitID)
    }

    private func waitingCount() async throws -> Int {
        try await store.myProfile()?.waitingCount ?? 0
    }

    /// One visit's steps, each recorded once it has happened. `false` when it
    /// was taken back or changed meanwhile: then this version of it isn't sent.
    private func send(_ row: OutboxRow, now: Date, epoch started: Int) async throws -> Bool {
        func stillSameSession() throws {
            guard epoch == started else { throw SocialError.signedOut }
        }
        try stillSameSession()
        if row.isPending, row.removal {
            // Nothing was ever sent, so there is nothing to take back.
            guard row.touchedAt != nil else {
                try await store.dropOutbox(row.visitID)
                return true
            }
            try await backend.push(.visit(row.wanted))
            try stillSameSession()
            try await store.acknowledge(row.wanted, for: row.visitID, revision: row.revision, now: now)
        } else if row.isPending {
            guard try await store.markTouched(row.turn, now: now) else { return false }
            let hasPhoto = row.isThere(row.wanted.photoPath, sentAt: row.photoSentAt, now: now)
            let hasThumb = row.isThere(row.wanted.thumbPath, sentAt: row.thumbSentAt, now: now)
            if !hasPhoto || !hasThumb {
                let files: SocialPhotoFiles
                do {
                    files = try await photos.uploads(forPhoto: row.photoName, thumb: row.thumbName)
                } catch {
                    // The picture couldn't be made ready. Tried again later.
                    throw SocialError.notFound
                }
                // Both answers are waited for: one that is up isn't sent again because the other failed.
                async let photo = upload(hasPhoto ? nil : files.photo, to: row.wanted.photoPath, for: row.visitID, now: now, epoch: started)
                async let thumb = upload(hasThumb ? nil : files.thumb, to: row.wanted.thumbPath, for: row.visitID, now: now, epoch: started)
                let (photoError, thumbError) = try await (photo, thumb)
                if let error = photoError ?? thumbError { throw error }
            }
            // That took a while. The row goes only if the user hasn't said otherwise since.
            guard try await store.markTouched(row.turn, now: now) else { return false }
            let serverRevision = try await backend.save(row.wanted, revision: row.serverRevision, again: row.again)
            try stillSameSession()
            try await store.acknowledge(row.wanted, for: row.visitID, revision: row.revision, serverRevision: serverRevision, now: now)
        }
        // Files of an earlier photo, or of a visit that is gone, go last: the
        // server's row never points at a file that was already removed.
        guard let current = try await store.outboxRow(row.visitID), !current.isPending, !current.stalePaths.isEmpty else { return true }
        try await backend.removePhotos(at: current.stalePaths)
        try stillSameSession()
        try await store.clearStale(current.stalePaths, for: row.visitID)
        return true
    }

    /// - Parameter file: `nil` when it is up already.
    /// - Returns: What went wrong.
    private func upload(_ file: URL?, to path: String, for visitID: Visit.ID, now: Date, epoch started: Int) async throws -> SocialError? {
        guard let file else { return nil }
        var wasThere = false
        do {
            try await backend.uploadPhoto(from: file, to: path)
        } catch SocialError.conflict {
            // Already there from an earlier try.
            wasThere = true
        } catch let error as SocialError {
            return error
        }
        guard epoch == started else { return .signedOut }
        try await store.markUploaded(path, for: visitID, wasThere: wasThere, now: now)
        return nil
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

        let started = epoch
        repeat {
            pullsAgain = false
            try await read(into: &outcome, now: now, epoch: started)
        } while pullsAgain && epoch == started
        return outcome
    }

    private func read(into outcome: inout PullOutcome, now: Date, epoch started: Int) async throws {
        guard let account = try await store.signedIn() else { throw SocialError.signedOut }
        guard epoch == started else { return }
        // Away for longer than the server remembers a deleted visit: the
        // tombstones in between are gone, so everything is read again.
        let isFullRead = account.pulledAt.map { now.timeIntervalSince($0) > Self.fullReadAfter } ?? false
        var seen: Set<SharedVisit.ID> = []
        var cursor = isFullRead ? nil : account.cursor
        var edition = account.peopleEdition
        let avatarsBefore = avatarChanges
        var hasWaited = false
        while true {
            let page = try await backend.changes(after: cursor, limit: pageSize)
            guard epoch == started else { return }
            guard let applied = try await store.apply(page, for: account.userID, edition: edition, now: now) else {
                // The user accepted, removed or blocked someone while this page
                // was on its way. The server is asked for the same page again.
                guard let current = try await store.signedIn(), epoch == started else { return }
                edition = current.peopleEdition
                continue
            }
            await cache?.removeCached(paths: applied.unreferenced)
            if isFullRead { seen.formUnion(page.visits.map(\.id)) }
            outcome.pageCount += 1
            outcome.visitCount += applied.visitCount
            outcome.tombstoneCount += applied.tombstoneCount
            outcome.withdrawn += applied.withdrawn
            // A server that says "more" without moving on would never end.
            if page.hasMore, let next = page.nextCursor, next != cursor {
                cursor = next
                continue
            }
            // Not deleted from another phone, perhaps, but changed a moment ago.
            guard isFullRead, !hasWaited, try await store.hasOwn(besides: seen) else { break }
            hasWaited = true
            cursor = page.nextCursor ?? cursor
            try await Task.sleep(for: Self.settling)
            guard epoch == started else { return }
        }
        guard epoch == started else { return }
        let applied = try await store.finishPull(for: account.userID, keepingOnly: isFullRead ? seen : nil, now: now)
        outcome.withdrawn += applied.withdrawn
        await cache?.removeCached(paths: applied.unreferenced)
        // The profile was just read, so a picture it doesn't point at is nobody's.
        if avatarsUnderWay == 0, avatarChanges == avatarsBefore {
            let left = try await store.owedAvatars()
            if !left.isEmpty { try? await removeAvatars(left) }
        }
        guard epoch == started else { return }
        try await readTogether()
    }

    /// The usual round: read, look at the journal, send. Being offline is not
    /// an error here; it is in the outcome.
    @discardableResult
    public func refresh(
        journal: JournalStore, holding held: @Sendable () async -> Set<Visit.ID> = { [] }, now: Date = .now, force: Bool = false
    ) async throws -> (pull: PullOutcome?, push: PushOutcome) {
        var pulled: PullOutcome?
        do {
            pulled = try await pull(now: now)
        } catch SocialError.offline {
            // The outbox still gets its turn, and its own backoff.
        }
        try await noteAll(in: journal, holding: held, now: now)
        let pushed = try await push(now: now, force: force)
        if pushed.changedElsewhere > 0 { try await takeWithdrawals(in: journal, now: now) }
        return (pulled, pushed)
    }

    /// The local file for a friend's photo, fetched the first time it is
    /// asked for. A picture that ships with the app (`SocialPaths.isSample`)
    /// is not here: the app has it.
    ///
    /// Prefer `photo(at:)`: a picture fetched into a folder the sync doesn't
    /// know stays there when the visit, the friend or the session goes.
    public func photo(at path: String, in directory: URL) async throws -> URL {
        try await fetch(path, to: SocialPhotoFolder(directory: directory).file(for: path))
    }

    /// The local file for a friend's photo, kept in the cache this sync was
    /// given, which is emptied of it when the visit is deleted or hidden, the
    /// friend is removed or blocked, and at sign-out, account deletion and
    /// erase. `.notFound` without a cache.
    public func photo(at path: String) async throws -> URL {
        guard let cache else { throw SocialError.notFound }
        return try await fetch(path, to: cache.file(for: path), onlyIfShown: true)
    }

    /// Pictures a screen is about to show, all at once: a server that signs a
    /// link for each can then sign them in one go. `photo(at:)` fetches them.
    public func preparePhotos(at paths: [String]) async {
        guard let cache else { return }
        let missing = Set(paths).filter { path in
            !SocialPaths.isSample(path) && !Self.isThere(cache.file(for: path))
        }
        if missing.count > 1 { await backend.preparePhotos(at: missing.sorted()) }
    }

    private static func isThere(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }

    private func fetch(_ path: String, to file: URL, onlyIfShown: Bool = false) async throws -> URL {
        // One on its way is there before it is known whether it may stay.
        if fetching[file] == nil, Self.isThere(file) { return file }
        guard !SocialPaths.isSample(path) else { throw SocialError.notFound }
        let running = fetching[file] ?? Task { try await self.bring(path, to: file, onlyIfShown: onlyIfShown) }
        fetching[file] = running
        defer { if fetching[file] == running { fetching[file] = nil } }
        try await running.value
        return file
    }

    private func bring(_ path: String, to file: URL, onlyIfShown: Bool) async throws {
        let started = epoch
        try await backend.fetchPhoto(at: path, to: file)
        // Signed out while it was on its way: it isn't kept.
        guard epoch == started else {
            try? FileManager.default.removeItem(at: file)
            throw SocialError.signedOut
        }
        // Nor is it when the visit was taken back meanwhile, or the friend is gone.
        if onlyIfShown, !strangersPictures.contains(path), try await !store.shows(path) {
            try? FileManager.default.removeItem(at: file)
            throw SocialError.notFound
        }
    }

    // MARK: - People

    /// People whose handle starts this way. It takes three letters.
    public func findProfiles(handlePrefix: String) async throws -> [SocialProfile] {
        let hidden = Set(try await store.hiddenPeople().map(\.id))
        let found = try await backend.findProfiles(handlePrefix: handlePrefix).filter { !hidden.contains($0.id) }
        strangersPictures.formUnion(found.compactMap(\.avatarPath))
        return found
    }

    /// Who an invitation is from. They may not want to be found by searching,
    /// but they gave this one away themselves.
    public func invitedProfile(handle: String) async throws -> SocialProfile? {
        let found = try await backend.invitedProfile(handle: handle)
        if let path = found?.avatarPath { strangersPictures.insert(path) }
        return found
    }

    /// Asks someone to be a friend, or accepts if they had asked already.
    @discardableResult
    public func requestFriend(_ id: SocialProfile.ID, now: Date = .now) async throws -> Friendship.Status {
        let status = try await backend.requestFriend(id)
        try await store.note(status, with: id, now: now)
        await readAfterChange(now: now)
        return status
    }

    /// Accepts a request. The friend's visible visits arrive with the next read.
    public func acceptFriend(_ id: SocialProfile.ID, now: Date = .now) async throws {
        try await backend.acceptFriend(id)
        try await store.note(.accepted, with: id, now: now)
        await readAfterChange(now: now)
    }

    /// Unfriends, declines, or takes a request back. What this phone held of
    /// them is dropped at once.
    public func removeFriend(_ id: SocialProfile.ID, now: Date = .now) async throws {
        try await backend.removeFriend(id)
        await cache?.removeCached(paths: try await store.forget(id))
        await readAfterChange(now: now)
    }

    /// Blocks someone: the friendship ends and neither sees the other again.
    public func block(_ id: SocialProfile.ID, now: Date = .now) async throws {
        try await backend.block(id)
        let theirs = strangersPictures.filter { $0.hasPrefix(id.rawValue + "/") }
        strangersPictures.subtract(theirs)
        await cache?.removeCached(paths: try await store.forget(id, isBlocked: true) + theirs)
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

    /// Tells the moderator. A reported visit, note or reply is gone from this
    /// phone at once, and so is everything of a reported person, until
    /// `SocialStore.show`.
    ///
    /// - Parameter person: Whom a report of a profile is about, for someone
    ///   this phone has no card of: the "Hidden" list says who it is.
    public func report(_ report: SocialReport, of person: SocialProfile? = nil, now: Date = .now) async throws {
        try await backend.report(report)
        switch report.targetType {
        case .visit: try await store.hideReported(.init(report.targetID), now: now)
        case .note, .reply, .planLine: try await store.hideReported(line: report.targetID)
        case .profile:
            let id = SocialProfile.ID(report.targetID)
            try await store.hide(id, as: person?.id == id ? person : nil, now: now)
            try? await sendNotices()
        }
    }

    /// Gives a paw to a friend's visit, or takes it back. It shows at once
    /// and is sent with the next run of the outbox.
    public func setPaw(_ isOn: Bool, on visitID: SharedVisit.ID, now: Date = .now) async throws {
        try await store.set(.paw, isOn, on: visitID, now: now)
    }

    /// Says "I want to go there too", or takes it back, as a paw is given.
    public func setWant(_ isOn: Bool, on visitID: SharedVisit.ID, now: Date = .now) async throws {
        try await store.set(.want, isOn, on: visitID, now: now)
    }

    /// The server did what was asked; who is a friend now is its to say. If
    /// this read fails, the next one brings the same news. A read already
    /// running may be past the friends, so it goes round once more.
    private func readAfterChange(now: Date) async {
        if isPulling { return pullsAgain = true }
        _ = try? await pull(now: now)
    }
}
